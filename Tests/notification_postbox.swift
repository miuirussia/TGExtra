import Foundation

private struct PeerId { let namespace: UInt32; let id: Int64 }
private struct MessageId { let peerId: PeerId; let namespace: Int32; let id: Int32 }
private class Postbox { let basePath: String; init(_ account: String) { basePath = "/group/telegram-data/" + account + "/postbox" } }
private class Transaction: NSObject { let postbox: Postbox; init(_ account: String) { postbox = Postbox(account) } }
private enum Info { case broadcast(Int), group(Int) }
private class Peer: NSObject { let info: Info; init(_ group: Bool) { info = group ? .group(0) : .broadcast(0) } }
private class Message: NSObject { let text: String; let attributes: [Any]; init(_ text: String, _ attributes: [Any] = []) { self.text = text; self.attributes = attributes } }
private class AutoremoveTimeoutMessageAttribute {}
private class AutoclearTimeoutMessageAttribute {}

@_silgen_name("TGExtraSetSharedContainerForTesting") private func container(_ value: NSURL)
@_silgen_name("TGExtraPublishExtensionSettings") private func publish(_ value: NSDictionary, _ error: UnsafeMutableRawPointer?) -> Bool
@_silgen_name("TGExtraDrainExtensionPackets") private func drain(_ consume: @convention(block) (NSDictionary) -> Bool)
@_silgen_name("TGExtraEnqueueExtensionPacket") private func enqueue(_ packet: NSData, _ account: NSString, _ function: Int32, _ request: NSData?, _ snapshot: NSDictionary) -> Bool
@_silgen_name("TGExtraExtensionSnapshot") private func currentSnapshot() -> NSDictionary
@_silgen_name("TGExtraFailDeletionWriteForTesting") private func failWrite(_ index: Int)

private var nativeMessages: [AnyObject] = []
private var nativePeers: [AnyObject] = []
private var bulkMessages = [Int32: AnyObject]()
@_cdecl("TGExtraNotificationCopyMessage")
public func copyMessage(_ tx: UnsafeRawPointer, _ ns: UInt32, _ peer: Int64, _ namespace: Int32, _ id: Int32) -> UnsafeMutableRawPointer? {
    if let value = bulkMessages[id] { return Unmanaged.passRetained(value).toOpaque() }
    guard (100..<104).contains(id) else { return nil }
    return Unmanaged.passRetained(nativeMessages[Int(id - 100)]).toOpaque()
}
@_cdecl("TGExtraNotificationCopyPeer")
public func copyPeer(_ tx: UnsafeRawPointer, _ ns: UInt32, _ peer: Int64) -> UnsafeMutableRawPointer? {
    guard (42..<46).contains(peer) else { return nil }
    return Unmanaged.passRetained(nativePeers[Int(peer - 42)]).toOpaque()
}

private typealias Release = @convention(c) (UnsafeRawPointer) -> Void
@main struct Tests {
 static func main() {
    let root = URL(fileURLWithPath: CommandLine.arguments[1]); container(root as NSURL)
    let ns: [UInt32] = [0, 1, 2, 2]
    let ids = ns.enumerated().map { MessageId(peerId: PeerId(namespace: $0.element, id: Int64(42 + $0.offset)), namespace: 0, id: Int32(100 + $0.offset)) }
    let messages = ids.map { Message("message \($0.id)") }
    let peers: [Any] = [NSNull(), NSNull(), Peer(true), Peer(false)]
    nativeMessages = messages
    nativePeers = peers.map { $0 as AnyObject }
    let tx = Transaction("account-1")
    assert(MemoryLayout<MessageId>.stride == 24)
    let pointer = unsafeBitCast(ids, to: UnsafeRawPointer.self)
    let release = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "swift_release"), to: Release.self)
    func filter() -> [MessageId]? {
        guard let output = NotificationPostbox.filterNative(tx, ids: pointer) else { return nil }
        // Metadata is the original Array<MessageId> storage, not a lookalike array.
        let values = unsafeBitCast(output, to: [MessageId].self)
        let copy = values.map { $0 }
        release(output)
        return copy
    }
    var settings: [String: Any] = ["TGExtraAntiRevoke": true, "TGExtraAntiRevokePrivate": false,
        "TGExtraAntiRevokeGroups": true, "TGExtraAntiRevokeChannels": false]
    assert(publish(settings as NSDictionary, nil))
    assert(filter()?.map { $0.id } == [100, 103], "Only basic group and megagroup are protected")
    var events = [[String: Any]]()
    drain { record in events += record["deletions"] as! [[String: Any]]; return true }
    assert(events.map { $0["peer"] as! Int64 } == [-43, -1_000_000_000_044])
    assert(events.allSatisfy { $0["account"] as? String == "account-1" && ($0["text"] as! String).hasPrefix("message") })
    settings["TGExtraAntiRevokeExcludedPeers"] = [-43, -1_000_000_000_044]
    assert(publish(settings as NSDictionary, nil))
    assert(filter() == nil, "Exact private/basic-group/channel exclusions pass through")
    settings["TGExtraAntiRevokePrivate"] = true
    assert(publish(settings as NSDictionary, nil)); assert(filter()?.map { $0.id } == [101,102,103])
    drain { _ in true }
    let unbound = Transaction("unknown")
    assert(NotificationPostbox.filterNative(unbound, ids: pointer) == nil)
    settings = ["TGExtraAntiRevoke": true]
    assert(publish(settings as NSDictionary, nil))
    for _ in 0..<200 { assert(enqueue(Data([1, 0, 0, 0]) as NSData, "account-1", 0, nil, currentSnapshot())) }
    assert(filter()?.count == 0, "200 ordinary history packets cannot disable native Postbox protection")
    var deletionCaptures = 0
    drain { record in if record["deletions"] != nil { deletionCaptures += 1 }; return true }
    assert(deletionCaptures == 1, "Keep the exact protected native event despite history pressure")
    for _ in 0..<128 { assert(filter()?.count == 0) }
    assert(filter() == nil, "Full handoff queue cannot silently suppress a deletion")
    drain { _ in true }
    settings = ["TGExtraAntiAutoDelete": true]
    assert(publish(settings as NSDictionary, nil))
    let timers: [Any] = [Message("timer", [AutoremoveTimeoutMessageAttribute()]), messages[1], messages[2], messages[3]]
    nativeMessages = timers.map { $0 as AnyObject }
    guard let output = NotificationPostbox.filterNative(tx, ids: pointer) else { fatalError("Independent timer protection") }
    assert(output.load(fromByteOffset: 16, as: Int.self) == 3); release(output)
    drain { _ in true }
    nativeMessages = messages
    typealias Snapshot = @convention(c) () -> NSDictionary?
    typealias Remember = @convention(c) (NSArray, NSString, NSDictionary) -> Bool
    let process = UnsafeMutableRawPointer(bitPattern: -2)
    let snapshot = unsafeBitCast(dlsym(process, "TGExtraExtensionSnapshot"), to: Snapshot.self)()!
    let remember = unsafeBitCast(dlsym(process, "TGExtraRememberExtensionTimers"), to: Remember.self)
    assert(remember([["peer": 42, "id": 100, "flags": 1]] as NSArray, "account-1", snapshot))
    assert(filter()?.map { $0.id } == [101, 102, 103], "A stripped TL timer remains protected at Postbox deletion")
    assert(NotificationPostbox.filterNative(Transaction("account-2"), ids: pointer) == nil,
           "Timer facts must never cross accounts")
    drain { _ in true }
    settings = ["TGExtraDeletionBanner": true]
    assert(publish(settings as NSDictionary, nil))
    assert(filter() == nil, "Notice-only capture must preserve every original ID")
    var noticeCaptures = 0
    drain { record in
        assert(record["noticeOnly"] as? Bool == true)
        let captured = record["deletions"] as! [[String: Any]]
        assert(captured.map { $0["chat"] as! String } == ["private", "group", "group", "channel"])
        noticeCaptures += 1
        return true
    }
    assert(noticeCaptures == 1, "Banner master alone observes exact transaction chat kinds")
    for _ in 0..<200 { assert(filter() == nil) }
    settings = ["TGExtraDeletionBanner": true, "TGExtraAntiRevoke": true,
        "TGExtraAntiRevokePrivate": false, "TGExtraAntiRevokeChannels": false]
    assert(publish(settings as NSDictionary, nil))
    assert(filter()?.map { $0.id } == [100,103], "A saturated notice lane cannot consume protected deletion capacity")
    noticeCaptures = 0; deletionCaptures = 0
    drain { record in
        if record["noticeOnly"] as? Bool == true { noticeCaptures += 1 }
        else { deletionCaptures += 1; assert((record["deletions"] as! [Any]).count == 2) }
        return true
    }
    assert(noticeCaptures == 64 && deletionCaptures == 1, "Notice capacity is bounded independently of protected captures")
    let mixed = Array(repeating: ids[0], count: 1000) + [ids[1]]
    nativeMessages[0] = Message(String(repeating: "large optional notice ", count: 10000))
    let mixedPointer = unsafeBitCast(mixed, to: UnsafeRawPointer.self)
    guard let mixedOutput = NotificationPostbox.filterNative(tx, ids: mixedPointer) else { fatalError("Mixed notice budget cannot defeat protection") }
    assert(mixedOutput.load(fromByteOffset: 16, as: Int.self) == 1000)
    release(mixedOutput)
    var protectedOriginal = ""
    drain { record in
        if record["noticeOnly"] as? Bool != true { protectedOriginal = (record["deletions"] as! [[String: Any]])[0]["text"] as! String }
        return true
    }
    assert(protectedOriginal == "message 101", "Capture the protected original even after optional text exceeds its independent budget")
    withExtendedLifetime(mixed) {}
    // A best-effort import failure must not block a later mandatory receipt.
    assert(filter()?.map { $0.id } == [100,103])
    drain { record in record["noticeOnly"] as? Bool != true }
    var remaining = 0; drain { _ in remaining += 1; return true }
    assert(remaining == 0, "Failed optional notice imports are dropped without stalling protected lanes")
    settings = ["TGExtraAntiRevoke": true]
    assert(publish(settings as NSDictionary, nil))
    for (count, length) in [(100, 2048), (100, 4096), (100, 12288), (4096, 4096)] {
        let bulk = (0..<count).map { MessageId(peerId: ids[$0 % 4].peerId, namespace: 0, id: Int32(10000 + $0)) }
        bulkMessages = Dictionary(uniqueKeysWithValues: bulk.map { id in
            let body = count == 4096 ? String(repeating: "界", count: (length - 5) / 3) : String(repeating: "x", count: length - 5)
            return (id.id, Message(String(id.id) + body) as AnyObject)
        })
        let bulkPointer = unsafeBitCast(bulk, to: UnsafeRawPointer.self)
        guard let output = NotificationPostbox.filterNative(tx, ids: bulkPointer) else { fatalError("Valid bulk must remain protected") }
        assert(output.load(fromByteOffset: 16, as: Int.self) == 0); release(output)
        var captured = [[String: Any]](), totalBytes = 0
        drain { record in
            let data = try! PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0)
            assert(data.count <= 288 * 1024, "Each envelope respects the existing reader bound")
            captured += record["deletions"] as! [[String: Any]]; totalBytes += data.count
            return true
        }
        assert(captured.count == count && Set(captured.map { $0["id"] as! Int32 }) == Set(bulk.map(\.id)))
        assert(totalBytes < 2 * 1024 * 1024, "Maximum native count stays bounded independently of source text")
        for event in captured {
            let id = event["id"] as! Int32, item = bulk[Int(id - 10000)]
            assert(event["account"] as? String == "account-1" && event["namespace"] as? Int == 0)
            assert(event["chat"] as? String == ["private", "group", "group", "channel"][Int(id - 10000) % 4])
            let peer = item.peerId.namespace == 0 ? item.peerId.id : item.peerId.namespace == 1 ? -item.peerId.id : -1_000_000_000_000 - item.peerId.id
            assert(event["peer"] as? Int64 == peer)
            let text = event["text"] as! String
            assert((bulkMessages[id] as! Message).text.hasPrefix(text) && !text.contains("\u{fffd}"), "Byte truncation preserves complete UTF-8 scalars")
            if count == 100 && length <= 4096 { assert(text == (bulkMessages[id] as! Message).text, "Typical batches retain full text") }
            else { assert(text.utf8.count <= 1024 * 1024 / count, "Large inputs use a bounded per-record text allowance") }
        }
        withExtendedLifetime(bulk) {}
    }
    let failureIds = (0..<100).map { MessageId(peerId: ids[0].peerId, namespace: 0, id: Int32(10000 + $0)) }
    bulkMessages = Dictionary(uniqueKeysWithValues: failureIds.map { ($0.id, Message(String($0.id) + String(repeating: "z", count: 4091)) as AnyObject) })
    assert(filter()?.isEmpty == true) // An unrelated existing receipt survives rollback.
    failWrite(1)
    assert(NotificationPostbox.filterNative(tx, ids: unsafeBitCast(failureIds, to: UnsafeRawPointer.self)) == nil)
    failWrite(-1)
    var receipts = 0
    drain { record in
        receipts += 1
        assert((record["deletions"] as! [[String: Any]]).allSatisfy { ($0["id"] as! Int32) < 10000 }, "Failed multi-envelope write leaves no partial retained capture")
        return true
    }
    assert(receipts == 1)
    for _ in 0..<127 { assert(filter()?.isEmpty == true) }
    assert(NotificationPostbox.filterNative(tx, ids: unsafeBitCast(failureIds, to: UnsafeRawPointer.self)) == nil,
           "Insufficient capacity rejects the whole batch before writing any envelope")
    receipts = 0
    drain { record in
        receipts += 1
        assert((record["deletions"] as! [[String: Any]]).count == 4)
        return true
    }
    assert(receipts == 127)
    let queueRoot = root.appendingPathComponent("Library/Application Support/TGExtraExtension")
    let abandoned = queueRoot.appendingPathComponent("pending-packet-abandoned")
    try! FileManager.default.createDirectory(at: abandoned, withIntermediateDirectories: false)
    let stale: [String: Any] = ["version": 1, "snapshot": currentSnapshot(), "deletions": [["account": "account-1",
        "peer": 42, "id": 99001, "namespace": 0, "text": "not committed", "date": Date().timeIntervalSince1970]]]
    try! PropertyListSerialization.data(fromPropertyList: stale, format: .binary, options: 0)
        .write(to: abandoned.appendingPathComponent("packet-incomplete-d.plist"))
    receipts = 0; drain { _ in receipts += 1; return true }
    assert(receipts == 0, "An interrupted unpublished batch is never imported as retained")
    assert(filter()?.isEmpty == true)
    assert(!FileManager.default.fileExists(atPath: abandoned.path), "Next writer cleans interrupted staging under the shared lock")
    drain { _ in true }
    guard let retryOutput = NotificationPostbox.filterNative(tx, ids: unsafeBitCast(failureIds, to: UnsafeRawPointer.self)) else { fatalError("Bulk retry after failure") }
    release(retryOutput)
    var consumed = 0, calls = 0
    drain { record in
        calls += 1
        guard calls == 1 else { return false }
        consumed += (record["deletions"] as! [Any]).count
        return true
    }
    assert(consumed > 0 && consumed < 100)
    drain { record in consumed += (record["deletions"] as! [Any]).count; return true }
    assert(consumed == 100, "A partially consumed committed batch retries every remaining identity")
    assert(!(try! FileManager.default.contentsOfDirectory(atPath: queueRoot.path)).contains { $0.hasSuffix("-batch-d") }, "Drained batch directories are reclaimed")
    print("PASS NSE bulk: 100x2048/4096, 4096 IDs/Unicode, bounded envelopes, all metadata, write rollback, capacity preflight, interrupted staging and partial-drain retry")
    withExtendedLifetime(failureIds) {}
    withExtendedLifetime(ids) {}
    print("PASS exact Postbox private/basic-group/megagroup/broadcast scopes, exclusions, account binding, native Array metadata, text capture, queue pressure and independent timers")
 }
}
