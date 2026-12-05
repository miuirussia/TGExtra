import Foundation

// No Telegram modules or guessed object offsets. The native adapter supplies
// Message/Peer objects obtained using the exported, reviewed Postbox methods.
@objc(TGExtraNotificationPostbox)
final class NotificationPostbox: NSObject {
    private static func field(_ name: String, _ wrapped: Any) -> Any? {
        var value = wrapped
        while Mirror(reflecting: value).displayStyle == .optional {
            guard let inner = Mirror(reflecting: value).children.first else { return nil }
            value = inner.value
        }
        var mirror: Mirror? = Mirror(reflecting: value)
        while let current = mirror {
            if let value = current.children.first(where: { $0.label == name })?.value { return value }
            mirror = current.superclassMirror
        }
        return nil
    }

    private static func account(_ transaction: AnyObject) -> String? {
        guard let postbox = field("postbox", transaction), let path = field("basePath", postbox) as? String else { return nil }
        for component in (path as NSString).pathComponents.reversed() where component.hasPrefix("account-") {
            let id = component.dropFirst(8)
            return !id.isEmpty && id.count <= 20 && id.utf8.allSatisfy({ (48...57).contains($0) }) ? component : nil
        }
        return nil
    }

    private static func kind(_ namespace: UInt32, peer: Any) -> String? {
        if namespace == 0 { return "Private" }
        if namespace == 1 { return "Groups" }
        guard namespace == 2, let info = field("info", peer),
              let name = Mirror(reflecting: info).children.first?.label else { return nil }
        return name == "broadcast" ? "Channels" : name == "group" ? "Groups" : nil
    }

    private static func noticesEnabled(_ settings: [String: Any], scope: String?, namespace: UInt32) -> Bool {
        guard (settings["TGExtraDeletionBanner"] as? NSNumber)?.boolValue == true else { return false }
        let scopes = scope.map { [$0] } ?? (namespace == 2 ? ["Groups", "Channels"] : ["Private", "Groups"])
        return scopes.allSatisfy { (settings["TGExtraDeletionBanner" + $0] as? NSNumber)?.boolValue ?? true }
    }

    // Bound bytes rather than graphemes (one grapheme can contain arbitrarily
    // many scalars), without splitting a UTF-8 scalar or adding replacement text.
    private static func boundedText(_ text: String, bytes limit: Int) -> String {
        let bytes = text.utf8
        var end = bytes.index(bytes.startIndex, offsetBy: limit, limitedBy: bytes.endIndex) ?? bytes.endIndex
        while end != bytes.endIndex && end > bytes.startIndex && bytes[end] & 0xc0 == 0x80 {
            end = bytes.index(before: end)
        }
        return String(decoding: bytes[..<end], as: UTF8.self)
    }

    @objc(filterTransaction:ids:)
    static func filterNative(_ transaction: AnyObject, ids: UnsafeRawPointer) -> UnsafeMutableRawPointer? {
        filterNative(transaction, ids: ids, incoming: false)
    }

    @objc(transactionForReplay:)
    static func transactionForReplay(_ replay: AnyObject) -> AnyObject? {
        field("transaction", replay).map { $0 as AnyObject }
    }

    @objc(filterIncomingTransaction:ids:)
    static func filterIncoming(_ transaction: AnyObject, ids: UnsafeRawPointer) -> UnsafeMutableRawPointer? {
        filterNative(transaction, ids: ids, incoming: true)
    }

    @objc(protectIncomingRange:namespace:peer:maximum:)
    static func protectIncomingRange(_ transaction: AnyObject, namespace: UInt32, peer raw: Int64, maximum: Int32) -> Bool {
        guard namespace == 2, raw > 0, raw < 1_000_000_000_000, maximum > 0, let account = account(transaction) else { return false }
        typealias Snapshot = @convention(c) () -> NSDictionary?
        typealias Peer = @convention(c) (UnsafeRawPointer, UInt32, Int64) -> UnsafeMutableRawPointer?
        typealias Capture = @convention(c) (NSDictionary, NSDictionary) -> Bool
        let process = UnsafeMutableRawPointer(bitPattern: -2)
        guard let snapshotFn = dlsym(process, "TGExtraIncomingSnapshot"),
              let peerFn = dlsym(process, "TGExtraIncomingCopyPeer"),
              let captureFn = dlsym(process, "TGExtraCaptureIncomingRange"),
              let snapshot = unsafeBitCast(snapshotFn, to: Snapshot.self)(),
              let settings = snapshot["settings"] as? [String: Any],
              let pointer = unsafeBitCast(peerFn, to: Peer.self)(UnsafeRawPointer(Unmanaged.passUnretained(transaction).toOpaque()), namespace, raw) else { return false }
        let chat = Unmanaged<AnyObject>.fromOpaque(pointer).takeRetainedValue()
        let peer = -(1_000_000_000_000 + raw)
        guard let scope = kind(namespace, peer: chat) else { return false }
        let capturedKind = scope == "Groups" ? "group" : "channel"
        let protected = (settings["TGExtraAntiRevoke"] as? NSNumber)?.boolValue == true &&
            ((settings["TGExtraAntiRevoke" + scope] as? NSNumber)?.boolValue ?? true) &&
            !(settings["TGExtraAntiRevokeExcludedPeers"] as? [NSNumber] ?? []).contains(NSNumber(value: peer))
        if protected {
            return unsafeBitCast(captureFn, to: Capture.self)(["account": account, "peer": peer, "maximum": maximum, "chat": capturedKind] as NSDictionary, snapshot)
        }
        if noticesEnabled(settings, scope: scope, namespace: namespace), let noticeFn = dlsym(process, "TGExtraCaptureIncomingNotices") {
            typealias Notice = @convention(c) (NSArray, NSDictionary) -> Bool
            _ = unsafeBitCast(noticeFn, to: Notice.self)([["account": account, "peer": peer, "id": maximum,
                "namespace": 0, "chat": capturedKind, "text": "", "date": Date().timeIntervalSince1970]] as NSArray, snapshot)
        }
        return false
    }

    private static func filterNative(_ transaction: AnyObject, ids: UnsafeRawPointer, incoming: Bool) -> UnsafeMutableRawPointer? {
        typealias Message = @convention(c) (UnsafeRawPointer, UInt32, Int64, Int32, Int32) -> UnsafeMutableRawPointer?
        typealias Peer = @convention(c) (UnsafeRawPointer, UInt32, Int64) -> UnsafeMutableRawPointer?
        let process = UnsafeMutableRawPointer(bitPattern: -2)
        guard let messageFn = dlsym(process, incoming ? "TGExtraIncomingCopyMessage" : "TGExtraNotificationCopyMessage"),
              let peerFn = dlsym(process, incoming ? "TGExtraIncomingCopyPeer" : "TGExtraNotificationCopyPeer") else { return nil }
        return withExtendedLifetime(transaction) {
            let tx = UnsafeRawPointer(Unmanaged.passUnretained(transaction).toOpaque())
            return filter(transaction, ids: ids, incoming: incoming) { index in
                let item = ids.advanced(by: 32 + index * 24)
                let ns = item.load(as: UInt32.self), raw = item.load(fromByteOffset: 8, as: Int64.self)
                let messageNS = item.load(fromByteOffset: 16, as: Int32.self), id = item.load(fromByteOffset: 20, as: Int32.self)
                guard ns <= 2, raw > 0, messageNS == 0, id > 0 else { return (NSNull(), NSNull()) }
                let message = unsafeBitCast(messageFn, to: Message.self)(tx, ns, raw, messageNS, id).map {
                    Unmanaged<AnyObject>.fromOpaque($0).takeRetainedValue()
                }
                let peer = unsafeBitCast(peerFn, to: Peer.self)(tx, ns, raw).map {
                    Unmanaged<AnyObject>.fromOpaque($0).takeRetainedValue()
                }
                return (message ?? NSNull(), peer ?? NSNull())
            }
        }
    }

    private static func filter(_ transaction: AnyObject, ids: UnsafeRawPointer, incoming: Bool,
                               values: (Int) -> (Any, Any)) -> UnsafeMutableRawPointer? {
        typealias Snapshot = @convention(c) () -> NSDictionary?
        typealias Enqueue = @convention(c) (NSArray, NSDictionary) -> Bool
        typealias Allocate = @convention(c) (UnsafeRawPointer, Int, Int) -> UnsafeMutableRawPointer
        typealias ObjectType = @convention(c) (UnsafeRawPointer) -> UnsafeRawPointer
        let process = UnsafeMutableRawPointer(bitPattern: -2)
        guard let snapshotFn = dlsym(process, incoming ? "TGExtraIncomingSnapshot" : "TGExtraExtensionSnapshot"),
              let enqueueFn = dlsym(process, incoming ? "TGExtraCaptureIncomingDeletions" : "TGExtraEnqueueExtensionDeletions"),
              let allocateFn = dlsym(process, "swift_allocObject"),
              let typeFn = dlsym(process, "swift_getObjectType"),
              let snapshot = unsafeBitCast(snapshotFn, to: Snapshot.self)(),
              let settings = snapshot["settings"] as? [String: Any],
              let account = account(transaction) else { return nil }
        guard ["TGExtraAntiRevoke", "TGExtraAntiAutoDelete", "TGExtraAntiSelfDestruct", "TGExtraDeletionBanner"].contains(where: {
            (settings[$0] as? NSNumber)?.boolValue == true
        }) else { return nil }
        let count = ids.load(fromByteOffset: 16, as: Int.self)
        guard count > 0, count <= 4096 else { return nil }
        var kept = [Int]()
        var events = [[String: Any]]()
        // Preserve normal Telegram text in typical batches. At the maximum ID
        // count retain every identity with bounded text: 1 MiB in NSE, 4 MiB in
        // the app. NSE envelopes are committed together by SharedContainer.
        let textLimit = min(16384, (incoming ? 4 * 1024 * 1024 : 1024 * 1024) / count)
        var notices = [[String: Any]]()
        var noticeBytes = 0
        let noticeFn = dlsym(process, incoming ? "TGExtraCaptureIncomingNotices" : "TGExtraEnqueueExtensionNotices")
        let exclusions = settings["TGExtraAntiRevokeExcludedPeers"] as? [NSNumber] ?? []
        let timerFn = dlsym(process, "TGExtraExtensionTimers")
        let timerSnapshot = timerFn.flatMap { unsafeBitCast($0, to: Snapshot.self)() }
        let timers = timerSnapshot?["epoch"] as? String == snapshot["epoch"] as? String ? timerSnapshot?["values"] as? [String: NSNumber] : nil
        typealias TimerBits = @convention(c) (NSString, Int64, Int32) -> Int32
        let mainTimerFn = incoming ? dlsym(process, "TGExtraIncomingTimerBits") : nil
        for index in 0..<count {
            let item = ids.advanced(by: 32 + index * 24)
            let namespace = item.load(as: UInt32.self)
            let raw = item.load(fromByteOffset: 8, as: Int64.self)
            let messageNamespace = item.load(fromByteOffset: 16, as: Int32.self)
            let id = item.load(fromByteOffset: 20, as: Int32.self)
            guard raw > 0, namespace <= 2, messageNamespace == 0, id > 0,
                  namespace != 1 || raw < 1_000_000_000_000,
                  namespace != 2 || raw <= Int64.max - 1_000_000_000_000 else { kept.append(index); continue }
            let peer = namespace == 0 ? raw : namespace == 1 ? -raw : -(1_000_000_000_000 + raw)
            let (message, chat) = values(index)
            let scope = kind(namespace, peer: chat)
            let allowed = scope.map { (settings["TGExtraAntiRevoke" + $0] as? NSNumber)?.boolValue ?? true } ??
                (namespace == 2 && ["Groups", "Channels"].allSatisfy { (settings["TGExtraAntiRevoke" + $0] as? NSNumber)?.boolValue ?? true })
            let antiRevoke = (settings["TGExtraAntiRevoke"] as? NSNumber)?.boolValue == true &&
                !exclusions.contains(NSNumber(value: peer)) && allowed
            let bits = mainTimerFn.map { Int(unsafeBitCast($0, to: TimerBits.self)(account as NSString, peer, id)) }
                ?? timers?["\(account):\(peer):\(id)"]?.intValue ?? 0
            var timed = (bits & 1 != 0 && (settings["TGExtraAntiAutoDelete"] as? NSNumber)?.boolValue == true) ||
                (bits & 2 != 0 && (settings["TGExtraAntiSelfDestruct"] as? NSNumber)?.boolValue == true)
            if let attributes = field("attributes", message) {
                for attribute in Mirror(reflecting: attributes).children {
                    let name = String(reflecting: type(of: attribute.value)).split(separator: ".").last
                    if name == "AutoremoveTimeoutMessageAttribute", (settings["TGExtraAntiAutoDelete"] as? NSNumber)?.boolValue == true { timed = true }
                    if name == "AutoclearTimeoutMessageAttribute", (settings["TGExtraAntiSelfDestruct"] as? NSNumber)?.boolValue == true { timed = true }
                }
            }
            let protected = antiRevoke || timed
            if !protected { kept.append(index) }
            guard protected || noticesEnabled(settings, scope: scope, namespace: namespace) else { continue }
            var event: [String: Any] = ["account": account, "peer": peer, "namespace": messageNamespace,
                "id": id, "text": boundedText(field("text", message) as? String ?? "", bytes: protected ? textLimit : 1024),
                "date": Date().timeIntervalSince1970]
            if let scope = scope { event["chat"] = ["Private": "private", "Groups": "group", "Channels": "channel"][scope] }
            let bytes = (event["text"] as! String).utf8.count + 256
            if protected {
                events.append(event)
            } else if notices.count < 128 && noticeBytes + bytes <= 48 * 1024 {
                noticeBytes += bytes
                notices.append(event)
            }
        }
        // Mandatory protected capture finishes first. Notice size, saturation or
        // write failure can never make a mixed batch abandon protected IDs.
        let captured = events.isEmpty || unsafeBitCast(enqueueFn, to: Enqueue.self)(events as NSArray, snapshot)
        if !notices.isEmpty, let noticeFn = noticeFn {
            _ = unsafeBitCast(noticeFn, to: Enqueue.self)(notices as NSArray, snapshot)
        }
        guard captured else { return nil }
        guard !events.isEmpty else { return nil }
        let size = 32 + kept.count * 24
        let metadata = unsafeBitCast(typeFn, to: ObjectType.self)(ids)
        let output = unsafeBitCast(allocateFn, to: Allocate.self)(metadata, size, 7)
        output.storeBytes(of: kept.count, toByteOffset: 16, as: Int.self)
        output.storeBytes(of: UInt(kept.count) << 1, toByteOffset: 24, as: UInt.self)
        for (destination, source) in kept.enumerated() {
            output.advanced(by: 32 + destination * 24).copyMemory(from: ids.advanced(by: 32 + source * 24), byteCount: 24)
        }
        return output // Owned native Array storage; the adapter releases after the host returns.
    }
}
