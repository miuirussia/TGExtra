import Foundation
import tgapiC

private final class NotificationImportDefaults: UserDefaults {
    var values: [String: Any] = [:]
    override func bool(forKey key: String) -> Bool {
        (values[key] as? NSNumber)?.boolValue ?? UserDefaults.standard.bool(forKey: key)
    }
}

extension TLParser {
    static var processingNotificationImport = false // Access requires processingLock.
    static var processingHistoricalImport = false // Every raw queued packet, including legacy handoffs.
    // Called under the handoff lock. A successful return is a durable receipt,
    // not merely a successful decode or a submission to an asynchronous queue.
    @objc(importNotificationEntry:)
    static func importNotificationEntry(_ entry: [String: Any]) -> Bool {
        processingLock.lock()
        defer { processingLock.unlock() }
        guard let snapshot = entry["snapshot"] as? [String: Any],
              let settings = snapshot["settings"] as? [String: Any] else { return false }
        if let events = entry["deletions"] as? [[String: Any]] {
            let noticeOnly = entry["noticeOnly"] as? Bool == true
            guard !events.isEmpty, events.count <= 4096 else { return false }
            var validated = [(MessageKey, [String: Any])]()
            for event in events {
                guard let account = event["account"] as? String,
                      TGExtraHistoryAccountForPath("/" + account) == account,
                      let peer = event["peer"] as? NSNumber, (noticeOnly || peer.int64Value != 0), peer.int64Value != Int64.min,
                      let id = event["id"] as? NSNumber, id.int64Value > 0, id.int64Value <= Int32.max,
                      let namespace = event["namespace"] as? NSNumber, namespace.int32Value == 0,
                      let text = event["text"] as? String, text.utf16.count <= 32768,
                      let date = event["date"] as? Double, date.isFinite, date > 0, date * 1000 < Double(Int64.max) else { return false }
                let key = MessageKey(account: account, peer: peer.int64Value, id: id.int32Value)
                validated.append((key, event))
            }
            guard prepareMessageArchive() else { return false }
            loadMarkers()
            guard markersLoaded else { return false }
            var markers = [MessageKey: Int]()
            var rows = [(String, [String: Any])]()
            for (key, captured) in validated {
                guard let marker = markerKey(id: key.id, peer: key.peer, account: key.account, namespace: key.namespace) else { return false }
                if !noticeOnly { markers[marker] = messageMarkers[marker, default: 0] | deletedMarker }
                var event = captured
                event["kind"] = "deleted"
                event["retained"] = !noticeOnly
                event["bannerObserved"] = shouldShowDeletionBanner(peer: key.peer, account: key.account,
                    capturedKind: captured["chat"] as? String)
                rows.append(("deleted:\(marker.storageKey)", event))
            }
            flushMessageData()
            guard let fresh = MessageHistoryArchive.shared.captureDeletions(rows, markers: markers) else { return false }
            var banners = [[String: Any]]()
            var refreshes = [MessageKey: Set<Int32>]()
            var announced = Set<String>()
            for ((key, captured), (identifier, _)) in zip(validated, rows) {
                guard let marker = markerKey(id: key.id, peer: key.peer, account: key.account, namespace: key.namespace) else { continue }
                if fresh.contains(identifier), announced.insert(identifier).inserted,
                   messageMarkers[marker, default: 0] & deletedMarker == 0,
                   shouldShowDeletionBanner(peer: key.peer, account: key.account,
                                            capturedKind: captured["chat"] as? String) { banners.append(captured) }
                if !noticeOnly {
                    messageMarkers[marker] = markers[marker]
                    pinSnapshots(for: marker)
                    let scope = MessageKey(account: key.account, peer: key.peer, id: 0, namespace: key.namespace)
                    refreshes[scope, default: []].insert(key.id)
                }
            }
            notifyEventLogChanged()
            deliverDeletionCapture(refreshes: refreshes.map { scope, ids in
                ["account": scope.account, "peer": scope.peer, "namespace": scope.namespace, "ids": ids.sorted().map(NSNumber.init(value:))]
            }, banners: banners)
            return true
        }
        guard let data = entry["packet"] as? Data, data.count >= 4, data.count <= 256 * 1024,
              let account = entry["account"] as? String,
              TGExtraHistoryAccountForPath("/" + account) == account else { return false }
        let previousHistoricalImport = processingHistoricalImport
        processingHistoricalImport = true
        defer { processingHistoricalImport = previousHistoricalImport }
        // Packet writers enqueue fully unwrapped TL records. Reject unsupported
        // layouts before processing so they remain available after an upgrade.
        let reader = BufferReader(Buffer(data: data))
        guard let signature = reader.readInt32() else { return false }
        if signature == 481674261 {
            guard let _: [Api.User] = Api.parseVector(reader, elementSignature: 0, elementType: Api.User.self) else { return false }
        } else if Api.parse(reader, signature: signature) == nil { return false }
        guard reader.offset == UInt(data.count), prepareMessageArchive() else { return false }
        let previous = processingSettings
        let previousImport = processingNotificationImport
        let defaults = NotificationImportDefaults()
        defaults.values = settings
        processingSettings = MessagePatches.Settings(defaults: defaults, snapshot: true)
        processingNotificationImport = entry["postboxDeletions"] as? Bool == true
        defer { processingSettings = previous; processingNotificationImport = previousImport }
        _ = handleResponse(data as NSData, functionID: entry["function"] as? NSNumber ?? 0,
                           account: account, requestPayload: entry["request"] as? NSData)
        flushMessageData()
        return editHistoryStore.flush() && MessageHistoryArchive.shared.flush()
    }

    // processingLock guards both the receipt and delivery generation. Clearing
    // history before the main queue runs must not revive stale UI notifications.
    static func deliverDeletionCapture(refreshes: [[String: Any]], banners: [[String: Any]]) {
        let epoch = incomingDeletionEpoch
        DispatchQueue.main.async {
            processingLock.lock()
            defer { processingLock.unlock() }
            guard incomingDeletionEpoch == epoch else { return }
            for refresh in refreshes {
                NotificationCenter.default.post(name: NSNotification.Name("TGExtraMessageDeletedRealtime"), object: nil, userInfo: refresh)
            }
            for event in banners where shouldShowDeletionBanner(peer: (event["peer"] as? NSNumber)?.int64Value,
                account: event["account"] as? String, capturedKind: event["chat"] as? String) {
                NotificationCenter.default.post(name: NSNotification.Name("TGExtraDeletionBanner"), object: nil, userInfo: event)
            }
        }
    }
}
