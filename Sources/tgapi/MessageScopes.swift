import Foundation
import tgapiC

extension TLParser {
    static var incomingDeletionEpoch = UUID().uuidString // processingLock

    static var usesNativeIncomingDeletions: Bool {
        typealias Available = @convention(c) () -> Bool
        guard let function = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "TGExtraIncomingDeletionAvailable") else { return false }
        return unsafeBitCast(function, to: Available.self)()
    }

    @objc(incomingDeletionSnapshot) static func incomingDeletionSnapshot() -> [String: Any] {
        processingLock.lock()
        defer { processingLock.unlock() }
        let defaults = UserDefaults.standard
        objc_sync_enter(defaults)
        defer { objc_sync_exit(defaults) }
        var settings = [String: Any]()
        for key in ["TGExtraAntiRevoke", "TGExtraAntiAutoDelete", "TGExtraAntiSelfDestruct", "TGExtraDeletionBanner"] { settings[key] = defaults.bool(forKey: key) }
        for key in ["TGExtraAntiRevokePrivate", "TGExtraAntiRevokeGroups", "TGExtraAntiRevokeChannels",
                    "TGExtraDeletionBannerPrivate", "TGExtraDeletionBannerGroups", "TGExtraDeletionBannerChannels"] {
            settings[key] = defaults.object(forKey: key) ?? true
        }
        settings["TGExtraAntiRevokeExcludedPeers"] = defaults.array(forKey: "TGExtraAntiRevokeExcludedPeers") ?? []
        return ["epoch": incomingDeletionEpoch, "settings": settings]
    }

    @objc(captureIncomingDeletions:snapshot:)
    static func captureIncomingDeletions(_ events: [[String: Any]], snapshot: [String: Any]) -> Bool {
        processingLock.lock()
        defer { processingLock.unlock() }
        guard snapshot["epoch"] as? String == incomingDeletionEpoch else { return false }
        guard importNotificationEntry(["snapshot": snapshot, "deletions": events]) else { return false }
        for event in events {
            if let kind = event["chat"] as? String, let peer = event["peer"] as? Int64, let account = event["account"] as? String {
                PeerInfoStore.rememberChatKind(kind, peer: peer, account: account)
            }
        }
        return true
    }

    @objc(captureIncomingNotices:snapshot:)
    static func captureIncomingNotices(_ events: [[String: Any]], snapshot: [String: Any]) -> Bool {
        processingLock.lock()
        defer { processingLock.unlock() }
        guard snapshot["epoch"] as? String == incomingDeletionEpoch else { return false }
        return importNotificationEntry(["snapshot": snapshot, "deletions": events, "noticeOnly": true])
    }

    @objc(captureIncomingRange:snapshot:)
    static func captureIncomingRange(_ event: [String: Any], snapshot: [String: Any]) -> Bool {
        processingLock.lock()
        defer { processingLock.unlock() }
        guard snapshot["epoch"] as? String == incomingDeletionEpoch,
              let account = event["account"] as? String, TGExtraHistoryAccountForPath("/" + account) == account,
              let peer = event["peer"] as? Int64, peer < -1_000_000_000_000, peer > -2_000_000_000_000,
              let maximum = event["maximum"] as? Int32, maximum > 0, prepareMessageArchive() else { return false }
        if let kind = event["chat"] as? String { PeerInfoStore.rememberChatKind(kind, peer: peer, account: account) }
        loadSnapshots()
        let range = MessageKey(account: account, peer: peer, id: 0)
        let previous = messageMarkers[range, default: 0]
        var affected = Set(snapshots.keys.filter {
            $0.account == account && $0.peer == peer && $0.namespace == 0 && $0.id > previous && $0.id <= maximum
        })
        MessageHistoryArchive.shared.visitSnapshotKeys { key, _ in
            if key.account == account && key.peer == peer && key.namespace == 0 && key.id > previous && key.id <= maximum { affected.insert(key) }
        }
        var markers = [range: max(previous, Int(maximum))]
        let rows = affected.map { key -> (String, [String: Any]) in
            markers[key] = messageMarkers[key, default: 0] | deletedMarker
            var value = deletionEvent(id: key.id, peer: peer, account: account, namespace: 0)
            value["chat"] = event["chat"]
            value["retained"] = true
            value["bannerObserved"] = shouldShowDeletionBanner(peer: peer, account: account, capturedKind: event["chat"] as? String)
            return ("deleted:\(key.storageKey)", value)
        }
        flushMessageData()
        guard let fresh = MessageHistoryArchive.shared.captureDeletions(rows, markers: markers) else { return false }
        messageMarkers.merge(markers) { _, latest in latest }
        pinChannelSnapshots(account: account, peer: peer, through: maximum)
        let banners = rows.compactMap { fresh.contains($0.0) ? $0.1 : nil }
        notifyEventLogChanged()
        deliverDeletionCapture(refreshes: [["maxId": maximum, "account": account, "peer": peer, "namespace": 0]], banners: banners)
        return true
    }

    @objc(incomingTimerBits:peer:id:)
    static func incomingTimerBits(_ account: String, peer: Int64, id: Int32) -> Int32 {
        processingLock.lock()
        defer { processingLock.unlock() }
        let bits = markerBits(id: id, peer: peer, account: account, namespace: 0)
        return (bits & autoDeleteMarker != 0 ? 1 : 0) | (bits & disappearingMarker != 0 ? 2 : 0)
    }
    @objc(isAccountServicePayload:) static func isAccountServicePayload(_ payload: NSData) -> Bool {
        guard let method = requestMethod(payload) else { return false }
        return method == .accountUpdateStatus || method == .updatesGetDifference
    }

    static func scopeEnabled(_ prefix: String, kind: String) -> Bool {
        let suffix = ["private": "Private", "group": "Groups", "channel": "Channels"][kind] ?? "Private"
        return (UserDefaults.standard.object(forKey: prefix + suffix) as? NSNumber)?.boolValue ?? true
    }

    // Called with processingLock held. Cloud deletion updates omit the peer, so
    // resolve it only from this account's snapshots; unknown peers stay unknown.
    static func deletionPeer(id: Int32, peer: Int64, account: String?, namespace: Int32) -> Int64? {
        if peer != cloudScope { return peer }
        guard let account = account else { return nil }
        loadSnapshots()
        var peers = Set(snapshots.keys.filter {
            $0.account == account && $0.id == id && $0.namespace == namespace &&
                (namespace != 0 || $0.peer > -1_000_000_000_000)
        }.map(\.peer))
        if namespace == 0 {
            peers.formUnion(MessageHistoryArchive.shared.snapshots(account: account, id: id, peer: nil).map { $0.key.peer })
        }
        return peers.count == 1 ? peers.first : nil
    }

    static func possibleChatKinds(peer: Int64?, account: String?) -> [String] {
        guard let peer = peer, peer != 0 else { return ["private", "group"] }
        if peer > 0 || peer <= -2_000_000_000_000 { return ["private"] }
        if peer > -1_000_000_000_000 { return ["group"] }
        if let kind = PeerInfoStore.chatKind(peer: peer, account: account) { return [kind] }
        return ["group", "channel"]
    }

    static func keepsDeletedMessage(id: Int32, peer: Int64, account: String?, namespace: Int32) -> Bool {
        guard packetSettings.keepDeletedMessages else { return false }
        let resolved = deletionPeer(id: id, peer: peer, account: account, namespace: namespace)
        let exclusions = UserDefaults.standard.array(forKey: "TGExtraAntiRevokeExcludedPeers") as? [NSNumber] ?? []
        if let resolved = resolved, exclusions.contains(NSNumber(value: resolved)) { return false }
        // A missing classification cannot opt a disabled kind into protection.
        if resolved == nil && !exclusions.isEmpty { return false }
        return possibleChatKinds(peer: resolved, account: account).allSatisfy { scopeEnabled("TGExtraAntiRevoke", kind: $0) }
    }

    static func shouldShowDeletionBanner(peer: Int64?, account: String?, capturedKind: String? = nil) -> Bool {
        let kinds = capturedKind.flatMap { ["private", "group", "channel"].contains($0) ? [$0] : nil }
            ?? possibleChatKinds(peer: peer, account: account)
        return UserDefaults.standard.bool(forKey: "TGExtraDeletionBanner") &&
            kinds.allSatisfy { scopeEnabled("TGExtraDeletionBanner", kind: $0) }
    }
}
