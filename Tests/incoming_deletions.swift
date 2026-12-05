import Foundation
import tgapiC
import TestSupport

private struct PeerId: Hashable { let namespace: UInt32; let id: Int64 }
private struct MessageId: Hashable { let peerId: PeerId; let namespace: Int32; let id: Int32 }
private final class Postbox { let basePath: String; init(_ account: String) { basePath = "/group/telegram-data/" + account + "/postbox" } }
private final class Transaction: NSObject {
    let postbox: Postbox
    var messages = [MessageId: AnyObject]()
    var resolved = [MessageId]()
    init(_ account: String) { postbox = Postbox(account) }
}
private final class Replay: NSObject { let transaction: Transaction; init(_ transaction: Transaction) { self.transaction = transaction } }
private enum Info { case broadcast(Int), group(Int) }
private final class Peer: NSObject { let info: Info; init(_ group: Bool) { info = group ? .group(0) : .broadcast(0) } }
private final class StoredMessage: NSObject { let text: String; let attributes: [Any] = []; init(_ text: String) { self.text = text } }

@_silgen_name("TGETestRunReplay") private func runReplay(_ replay: UnsafeRawPointer, _ ids: UnsafeRawPointer, _ global: Bool)
@_silgen_name("TGETestManualDelete") private func manualDelete(_ replay: UnsafeRawPointer, _ ids: UnsafeRawPointer)
@_silgen_name("TGExtraSetIncomingAvailableForTesting") private func nativeAvailable(_ value: Bool)
@_silgen_name("TGETestRunRange") private func runRange(_ replay: UnsafeRawPointer, _ ns: UInt32, _ peer: Int64, _ message: UInt64)

@_cdecl("TGETestCopyMessage")
public func copyIncomingMessage(_ tx: UnsafeRawPointer, _ ns: UInt32, _ peer: Int64, _ messageNS: Int32, _ id: Int32) -> UnsafeMutableRawPointer? {
    let transaction = Unmanaged<Transaction>.fromOpaque(tx).takeUnretainedValue()
    let key = MessageId(peerId: PeerId(namespace: ns, id: peer), namespace: messageNS, id: id)
    return transaction.messages[key].map { Unmanaged.passRetained($0).toOpaque() }
}
@_cdecl("TGETestCopyPeer")
public func copyIncomingPeer(_ tx: UnsafeRawPointer, _ ns: UInt32, _ peer: Int64) -> UnsafeMutableRawPointer? {
    guard ns == 2, peer == 44 || peer == 45 else { return nil }
    return Unmanaged.passRetained(Peer(peer == 44)).toOpaque()
}
@_cdecl("TGETestResolveGlobal")
public func resolveIncomingGlobals(_ tx: UnsafeRawPointer, _ ids: UnsafeRawPointer) -> UnsafeMutableRawPointer {
    let transaction = Unmanaged<Transaction>.fromOpaque(tx).takeUnretainedValue()
    let storage = unsafeBitCast(transaction.resolved, to: UnsafeMutableRawPointer.self)
    typealias Retain = @convention(c) (UnsafeMutableRawPointer) -> UnsafeMutableRawPointer
    return unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "swift_retain"), to: Retain.self)(storage)
}
private var observed = [Int32]()
private var observedReplay: UnsafeRawPointer?
private var rangeCalls = 0
@_cdecl("TGETestDidRange")
public func didRange(_ replay: UnsafeRawPointer, _ ns: UInt32, _ peer: Int64, _ message: UInt64) {
    precondition(ns == 2 && peer == 45 && message == UInt64(600) << 32, "Preserve the packed range MessageId and swiftself")
    rangeCalls += 1
}
@_cdecl("TGETestDidReplay")
public func didReplay(_ replay: UnsafeRawPointer, _ ids: UnsafeRawPointer, _ global: Bool) {
    observedReplay = replay
    if global { observed = unsafeBitCast(ids, to: [Int32].self).map { $0 } }
    else { observed = unsafeBitCast(ids, to: [MessageId].self).map { $0.id } }
}

@main private enum IncomingDeletionTests {
    static func main() {
        let defaults = TGExtraUseTestDefaults()!
        defaults.set(true, forKey: "TGExtraAntiRevoke")
        defaults.set(false, forKey: "TGExtraAntiRevokePrivate")
        defaults.set(true, forKey: "TGExtraAntiRevokeGroups")
        defaults.set(false, forKey: "TGExtraAntiRevokeChannels")
        defaults.set(true, forKey: "TGExtraDeletionBanner")
        defaults.set(true, forKey: "TGExtraDeletionBannerGroups")
        defaults.set(false, forKey: "TGExtraDeletionBannerPrivate")
        defaults.set(false, forKey: "TGExtraDeletionBannerChannels")
        nativeAvailable(true)
        precondition(TLParser.usesNativeIncomingDeletions)
        let tx = Transaction("account-1"), replay = Replay(tx)
        let ids = [(UInt32(0), Int64(42)), (1, 43), (2, 44), (2, 45)].enumerated().map {
            MessageId(peerId: PeerId(namespace: $0.element.0, id: $0.element.1), namespace: 0, id: 100 + Int32($0.offset))
        }
        for id in ids { tx.messages[id] = StoredMessage("original \(id.id)") }
        precondition(MemoryLayout<MessageId>.stride == 24)
        let replayPointer = UnsafeRawPointer(Unmanaged.passUnretained(replay).toOpaque())
        let pointer = unsafeBitCast(ids, to: UnsafeRawPointer.self)
        precondition(MessageHistoryArchive.shared.snapshots(account: "account-1", id: 101, peer: -43).isEmpty,
                     "Exact filtering must not require a TGExtra snapshot")
        let wire = Api.Update.updateDeleteMessages(.init(messages: [100, 101], pts: 2, ptsCount: 2))
        let data = Buffer(); Api.serializeObject(wire, buffer: data, boxed: true)
        precondition(TLParser.stripAntiSelfDestruct(data.makeData() as NSData, account: "account-1") == nil,
                     "Installed incoming replay adapters receive the original peer-less wire IDs")
        var notices = [[String: Any]]()
        var refreshes = [[String: Any]]()
        let refreshObserver = NotificationCenter.default.addObserver(forName: NSNotification.Name("TGExtraMessageDeletedRealtime"), object: nil, queue: nil) {
            precondition(Thread.isMainThread)
            if let value = $0.userInfo as? [String: Any] { refreshes.append(value) }
        }
        defer { NotificationCenter.default.removeObserver(refreshObserver) }
        let observer = NotificationCenter.default.addObserver(forName: NSNotification.Name("TGExtraDeletionBanner"), object: nil, queue: nil) {
            if let event = $0.userInfo as? [String: Any] { notices.append(event) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        runReplay(replayPointer, pointer, false)
        precondition(observed == [100, 103] && observedReplay == replayPointer, "Only unprotected private/broadcast IDs reach the original replay, preserving swiftself")
        runReplay(replayPointer, pointer, false)
        RunLoop.current.run(until: Date().addingTimeInterval(0.03))
        precondition(notices.count == 2 && notices.allSatisfy { $0["chat"] as? String == "group" }, "Cold group-only notices deduplicate across native replay")
        precondition(refreshes.count == 4 && refreshes.allSatisfy {
            $0["account"] as? String == "account-1" && $0["namespace"] as? Int32 == 0 &&
                (($0["ids"] as? [NSNumber]) == [101] || ($0["ids"] as? [NSNumber]) == [102])
        }, "Durable native captures refresh visible badges using the existing scoped ids contract")
        let entries = TLParser.messageLogEntries()
        precondition(entries.count == 2 && entries.allSatisfy { ($0["text"] as? String)?.hasPrefix("original") == true }, "Actual Postbox text is captured with the packed MessageId getter ABI")

        defaults.set([-43, -1_000_000_000_044], forKey: "TGExtraAntiRevokeExcludedPeers")
        runReplay(replayPointer, pointer, false)
        precondition(observed == [100, 101, 102, 103], "Exact chat exceptions pass incoming deletions without cached snapshots")
        defaults.set([], forKey: "TGExtraAntiRevokeExcludedPeers")
        runRange(replayPointer, 2, 45, UInt64(600) << 32)
        precondition(rangeCalls == 1, "A disabled broadcast scope preserves incoming range pruning")
        defaults.set(true, forKey: "TGExtraAntiRevokeChannels")
        runRange(replayPointer, 2, 45, UInt64(600) << 32)
        RunLoop.current.run(until: Date().addingTimeInterval(0.03))
        precondition(refreshes.contains { $0["maxId"] as? Int32 == 600 && $0["peer"] as? Int64 == -1_000_000_000_045 },
                     "Protected range capture preserves the visible-badge maxId contract")
        precondition(rangeCalls == 1 && TLParser.isDeleted(550, peer: -1_000_000_000_045, account: "account-1"), "Exact cold broadcast scope retains a range and commits its marker")
        defaults.set([-1_000_000_000_045], forKey: "TGExtraAntiRevokeExcludedPeers")
        runRange(replayPointer, 2, 45, UInt64(600) << 32)
        precondition(rangeCalls == 2, "A specific channel exception preserves incoming range pruning")
        defaults.set([], forKey: "TGExtraAntiRevokeExcludedPeers")
        defaults.set(false, forKey: "TGExtraAntiRevokeChannels")
        defaults.set(true, forKey: "TGExtraAntiRevokePrivate")
        defaults.set(false, forKey: "TGExtraAntiRevokeGroups")
        let globals = [Int32(200), 201, 999]
        tx.resolved = [MessageId(peerId: .init(namespace: 0, id: 42), namespace: 0, id: 200),
                       MessageId(peerId: .init(namespace: 1, id: 43), namespace: 0, id: 201)]
        for id in tx.resolved { tx.messages[id] = StoredMessage("global original \(id.id)") }
        runReplay(replayPointer, unsafeBitCast(globals, to: UnsafeRawPointer.self), true)
        precondition(observed == [201, 999], "Resolve peer-less global IDs using the actual transaction; preserve unresolved IDs")
        precondition(TLParser.isDeleted(200, peer: 42, account: "account-1") && !TLParser.isDeleted(200, peer: 42, account: "account-2"), "Exact global markers stay in their account")

        defaults.set(true, forKey: "TGExtraAntiRevokeGroups")
        defaults.set(true, forKey: "TGExtraAntiRevokeChannels")
        let prior = TLParser.messageLogEntries().count
        manualDelete(replayPointer, pointer)
        precondition(observed == ids.map(\.id) && TLParser.messageLogEntries().count == prior, "Manual/shared deletions bypass incoming-only adapters")
        MessageHistoryArchive.shared.setReadOnly(true)
        RunLoop.current.run(until: Date().addingTimeInterval(0.03))
        let refreshBeforeFailure = refreshes.count, noticesBeforeFailure = notices.count
        let failure = [MessageId(peerId: .init(namespace: 0, id: 42), namespace: 0, id: 500)]
        tx.messages[failure[0]] = StoredMessage("cannot commit")
        runReplay(replayPointer, unsafeBitCast(failure, to: UnsafeRawPointer.self), false)
        precondition(observed == [500], "A failed durable capture must preserve original deletion flow")
        RunLoop.current.run(until: Date().addingTimeInterval(0.03))
        precondition(refreshes.count == refreshBeforeFailure && notices.count == noticesBeforeFailure &&
                     !TLParser.isDeleted(500, peer: 42, account: "account-1"), "Failed writes emit no successful capture and leave no retention marker")
        MessageHistoryArchive.shared.setReadOnly(false)
        runReplay(replayPointer, unsafeBitCast(failure, to: UnsafeRawPointer.self), false)
        precondition(observed.isEmpty, "Durable capture retries after SQLite recovery")
        RunLoop.current.run(until: Date().addingTimeInterval(0.03))
        precondition(refreshes.count == refreshBeforeFailure + 1, "A successful retry delivers the previously missing badge refresh")
        runReplay(replayPointer, unsafeBitCast(failure, to: UnsafeRawPointer.self), false)
        let refreshBeforeClear = refreshes.count
        let stale = TLParser.incomingDeletionSnapshot()
        precondition(TLParser.clearMessageData())
        precondition(!TLParser.captureIncomingDeletions([], snapshot: stale), "Clearing history invalidates in-flight main captures")
        RunLoop.current.run(until: Date().addingTimeInterval(0.03))
        precondition(refreshes.count == refreshBeforeClear, "Clear epoch suppresses already queued badge delivery")
        testIndependentNotices(defaults, tx: tx, replay: replayPointer)
        testNativeValidation(defaults, tx: tx, replay: replayPointer)
        testBulkDeletions(defaults, tx: tx, replay: replayPointer)
        withExtendedLifetime((ids, globals, failure, replay)) {}
        print("PASS incoming-only native replay: cold exact scopes/exceptions, peer-less global resolution, original text/packed getter ABI, durable failure/retry, banners/dedup, manual deletion, account and clear-epoch isolation")
    }
}

private func testNativeValidation(_ defaults: UserDefaults, tx: Transaction, replay: UnsafeRawPointer) {
    precondition(TLParser.clearMessageData())
    defaults.set(true, forKey: "TGExtraAntiRevoke")
    defaults.set(true, forKey: "TGExtraAntiRevokePrivate")
    defaults.set(true, forKey: "TGExtraAntiRevokeChannels")
    defaults.set(false, forKey: "TGExtraDeletionBanner")
    defaults.set([], forKey: "TGExtraAntiRevokeExcludedPeers")
    func bytes(_ value: Any) -> NSData {
        let b = Buffer(); Api.serializeObject(value, buffer: b, boxed: true); return b.makeData() as NSData
    }
    let message = TLRecord(type: "Message", constructor: "message")
    message.fields = ["flags": Int32(0), "flags2": Int32(0), "id": Int32(7001),
        "peerId": Api.Peer.peerChannel(.init(channelId: 45)).record, "date": Int32(1234), "message": "recoverable original"]
    _ = TLParser.stripAntiSelfDestruct(bytes(message), account: "account-1")
    let id = MessageId(peerId: .init(namespace: 2, id: 45), namespace: 0, id: 7001)
    tx.messages[id] = StoredMessage("recoverable original")
    let ids = [id]
    runReplay(replay, unsafeBitCast(ids, to: UnsafeRawPointer.self), false)
    precondition(observed.isEmpty && TLParser.isDeleted(7001, peer: -1_000_000_000_045, account: "account-1"))
    let request = Api.functions.channels.getMessages(channel: .inputChannel(.init(channelId: 45, accessHash: 1)),
        id: [.inputMessageID(.init(id: 7001))]).1.makeData() as NSData
    let empty = Api.messages.Messages.channelMessages(.init(flags: 0, pts: 10, count: 0, offsetIdOffset: nil,
        messages: [.messageEmpty(.init(flags: 0, id: 7001, peerId: nil))], topics: [], chats: [], users: []))
    func validate(_ account: String) -> NSData? {
        TLParser.handleResponse(bytes(empty), functionID: NSNumber(value: TLMethodID.channelsGetMessages.id!),
            account: account, requestPayload: request)
    }
    guard let output = validate("account-1") else { fatalError("Native replay must not disable validation restoration") }
    let reader = BufferReader(Buffer(data: output as Data))
    guard let signature = reader.readInt32(), let parsed = Api.parse(reader, signature: signature) as? Api.messages.Messages,
          case let .channelMessages(data) = parsed, case let .message(restored)? = data.messages.first else { fatalError("Restored channel response") }
    precondition(restored.message == "recoverable original" && data.messages.count == 1)
    precondition(validate("account-2") == nil, "Validation never borrows another account's snapshot")
    defaults.set(false, forKey: "TGExtraAntiRevokeChannels")
    precondition(validate("account-1") == nil, "Validation still honors disabled scopes")
    defaults.set(true, forKey: "TGExtraAntiRevokeChannels")
    defaults.set([-1_000_000_000_045], forKey: "TGExtraAntiRevokeExcludedPeers")
    precondition(validate("account-1") == nil, "Validation still honors chat exceptions")
    defaults.set([], forKey: "TGExtraAntiRevokeExcludedPeers")
    manualDelete(replay, unsafeBitCast(ids, to: UnsafeRawPointer.self))
    precondition(observed == [7001], "Manual deletion still passes through shared deletion entry points")
    message["id"] = Int32(7002); message["peerId"] = Api.Peer.peerUser(.init(userId: 42)).record
    _ = TLParser.stripAntiSelfDestruct(bytes(message), account: "account-1")
    let privateIds = [MessageId(peerId: .init(namespace: 0, id: 42), namespace: 0, id: 7002)]
    tx.messages[privateIds[0]] = StoredMessage("recoverable original")
    runReplay(replay, unsafeBitCast(privateIds, to: UnsafeRawPointer.self), false)
    precondition(observed.isEmpty)
    let privateRequest = Api.functions.messages.getMessages(id: [.inputMessageID(.init(id: 7002))]).1.makeData() as NSData
    let missing = Api.messages.Messages.messages(.init(messages: [], topics: [], chats: [], users: []))
    func validatePrivate() -> NSData? {
        TLParser.handleResponse(bytes(missing), functionID: NSNumber(value: TLMethodID.messagesGetMessages.id!),
            account: "account-1", requestPayload: privateRequest)
    }
    precondition(validatePrivate() != nil, "Peer-less getMessages validation restores a retained private snapshot")
    defaults.set(false, forKey: "TGExtraAntiRevokePrivate")
    precondition(validatePrivate() == nil, "Private scope still controls validation")
    defaults.set(true, forKey: "TGExtraAntiRevokePrivate")
    defaults.set([42], forKey: "TGExtraAntiRevokeExcludedPeers")
    precondition(validatePrivate() == nil, "Private chat exceptions still control validation")
    defaults.set([], forKey: "TGExtraAntiRevokeExcludedPeers")
    manualDelete(replay, unsafeBitCast(privateIds, to: UnsafeRawPointer.self))
    precondition(observed == [7002])
    withExtendedLifetime(privateIds) {}
    withExtendedLifetime(ids) {}
    print("PASS native-available validation: retained messageEmpty restoration, scopes, exceptions, accounts and manual deletion")
}

private func testBulkDeletions(_ defaults: UserDefaults, tx: Transaction, replay: UnsafeRawPointer) {
    for key in ["TGExtraAntiRevokePrivate", "TGExtraAntiRevokeGroups", "TGExtraAntiRevokeChannels"] { defaults.set(true, forKey: key) }
    for (count, length) in [(100, 2048), (100, 4096), (4096, 4096)] {
        precondition(TLParser.clearMessageData())
        let ids = (0..<count).map { MessageId(peerId: .init(namespace: 2, id: 45), namespace: 0, id: Int32(10000 + $0)) }
        tx.messages = Dictionary(uniqueKeysWithValues: ids.map { ($0, StoredMessage(String($0.id) + String(repeating: "x", count: length - 5)) as AnyObject) })
        runReplay(replay, unsafeBitCast(ids, to: UnsafeRawPointer.self), false)
        precondition(observed.isEmpty, "Main protection must retain every valid bulk ID")
        precondition(ids.allSatisfy { TLParser.isDeleted(NSNumber(value: $0.id), peer: -1_000_000_000_045, account: "account-1") }, "Every retained ID has a durable marker")
        let entries = TLParser.messageLogEntries()
        precondition(entries.count == min(count, 2000), "Preserve the existing journal retention limit")
        for event in entries {
            precondition(event["account"] as? String == "account-1" && event["peer"] as? Int64 == -1_000_000_000_045 && event["chat"] as? String == "channel")
            let id = (event["id"] as! NSNumber).int32Value
            let text = event["text"] as! String
            if count == 100 { precondition(text == (tx.messages[ids[Int(id - 10000)]] as! StoredMessage).text) }
            else { precondition(text.utf8.count <= 1024, "Main aggregate text remains bounded at maximum ID count") }
        }
        withExtendedLifetime(ids) {}
    }
    print("PASS main bulk protection: 100x2048, 100x4096 and 4096 IDs, full normal text, bounded maximum text and durable markers")
}

private func testIndependentNotices(_ defaults: UserDefaults, tx: Transaction, replay: UnsafeRawPointer) {
    for key in ["TGExtraAntiRevoke", "TGExtraAntiAutoDelete", "TGExtraAntiSelfDestruct"] { defaults.set(false, forKey: key) }
    defaults.set(true, forKey: "TGExtraDeletionBanner")
    defaults.set(true, forKey: "TGExtraDeletionBannerPrivate")
    defaults.set(true, forKey: "TGExtraDeletionBannerGroups")
    defaults.set(true, forKey: "TGExtraDeletionBannerChannels")
    var notices = [[String: Any]](), refreshes = [[String: Any]]()
    let noticeObserver = NotificationCenter.default.addObserver(forName: NSNotification.Name("TGExtraDeletionBanner"), object: nil, queue: nil) {
        notices.append($0.userInfo as! [String: Any])
    }
    let refreshObserver = NotificationCenter.default.addObserver(forName: NSNotification.Name("TGExtraMessageDeletedRealtime"), object: nil, queue: nil) {
        refreshes.append($0.userInfo as! [String: Any])
    }
    defer { NotificationCenter.default.removeObserver(noticeObserver); NotificationCenter.default.removeObserver(refreshObserver) }
    func delete(_ ids: [MessageId]) {
        runReplay(replay, unsafeBitCast(ids, to: UnsafeRawPointer.self), false)
        withExtendedLifetime(ids) {}
        RunLoop.current.run(until: Date().addingTimeInterval(0.03))
    }
    let first = MessageId(peerId: .init(namespace: 0, id: 42), namespace: 0, id: 701)
    tx.messages[first] = StoredMessage("notice-only original")
    MessageHistoryArchive.shared.setReadOnly(true)
    delete([first])
    precondition(observed == [701] && notices.isEmpty && refreshes.isEmpty, "Notice write failure cannot prevent legitimate deletion or report a successful capture")
    MessageHistoryArchive.shared.setReadOnly(false)
    delete([first]); delete([first])
    precondition(observed == [701] && notices.count == 1 && refreshes.isEmpty, "Master-off notices deduplicate while original deletion IDs pass through without badge refreshes")
    precondition(!TLParser.isDeleted(701, peer: 42, account: "account-1"), "Notices never set retention/deletion markers")
    precondition(notices[0]["account"] as? String == "account-1" && notices[0]["peer"] as? Int64 == 42 && notices[0]["chat"] as? String == "private", "Notice navigation retains exact account and peer kind")
    defaults.set(true, forKey: "TGExtraAntiRevoke")
    defaults.set(false, forKey: "TGExtraAntiRevokePrivate")
    let second = MessageId(peerId: first.peerId, namespace: 0, id: 702)
    tx.messages[second] = StoredMessage("type off")
    delete([second])
    defaults.set(true, forKey: "TGExtraAntiRevokePrivate")
    defaults.set([42], forKey: "TGExtraAntiRevokeExcludedPeers")
    let third = MessageId(peerId: first.peerId, namespace: 0, id: 703)
    tx.messages[third] = StoredMessage("excluded")
    delete([third])
    precondition(observed == [703] && notices.count == 3 && !TLParser.isDeleted(702, peer: 42, account: "account-1") &&
                 !TLParser.isDeleted(703, peer: 42, account: "account-1"), "Type-off and excluded chats still notify without retention")
    defaults.set(false, forKey: "TGExtraDeletionBannerPrivate")
    let fourth = MessageId(peerId: first.peerId, namespace: 0, id: 704)
    delete([fourth]); precondition(notices.count == 3, "Independent banner filters suppress unprotected notices")
    defaults.set(true, forKey: "TGExtraDeletionBannerPrivate")
    defaults.set([], forKey: "TGExtraAntiRevokeExcludedPeers")
    defaults.set(false, forKey: "TGExtraAntiRevokePrivate")
    defaults.set(true, forKey: "TGExtraAntiRevokeGroups")
    defaults.set(false, forKey: "TGExtraAntiRevokeChannels")
    let beforeRange = rangeCalls
    runRange(replay, 2, 45, UInt64(600) << 32)
    RunLoop.current.run(until: Date().addingTimeInterval(0.03))
    precondition(rangeCalls == beforeRange + 1 && !TLParser.isDeleted(599, peer: -1_000_000_000_045, account: "account-1") &&
                 notices.last?["chat"] as? String == "channel", "Unprotected range observation notifies but never sets range retention")
    let rangeEvent: [String: Any] = ["account": "account-2", "peer": Int64(-1_000_000_000_045), "maximum": Int32(700), "chat": "channel"]
    let rangeSnapshot = TLParser.incomingDeletionSnapshot()
    let beforeRangeFailure = refreshes.count
    MessageHistoryArchive.shared.setReadOnly(true)
    precondition(!TLParser.captureIncomingRange(rangeEvent, snapshot: rangeSnapshot), "A failed range commit cannot report successful retention")
    RunLoop.current.run(until: Date().addingTimeInterval(0.03))
    precondition(refreshes.count == beforeRangeFailure && !TLParser.isDeleted(699, peer: -1_000_000_000_045, account: "account-2"),
                 "Failed range writes emit neither successful badge refresh nor retention marker")
    MessageHistoryArchive.shared.setReadOnly(false)
    precondition(TLParser.captureIncomingRange(rangeEvent, snapshot: rangeSnapshot), "Range capture retries after recovery")
    RunLoop.current.run(until: Date().addingTimeInterval(0.03))
    precondition(refreshes.last?["maxId"] as? Int32 == 700 && refreshes.last?["account"] as? String == "account-2", "Successful range retry delivers a scoped maxId refresh")
    let mixed = (0..<200).map { MessageId(peerId: first.peerId, namespace: 0, id: 1000 + Int32($0)) } +
        [MessageId(peerId: .init(namespace: 1, id: 43), namespace: 0, id: 1300)]
    for id in mixed { tx.messages[id] = StoredMessage(String(repeating: "notice payload ", count: 10000)) }
    tx.messages[mixed.last!] = StoredMessage("mandatory protected original")
    delete(mixed)
    precondition(observed == mixed.dropLast().map(\.id) && TLParser.isDeleted(1300, peer: -43, account: "account-1"),
                 "Notice text/count budget cannot abandon a mixed batch's protected capture")
    precondition(!TLParser.isDeleted(1000, peer: 42, account: "account-1"), "Mixed notices do not borrow the protected marker")
    let beforeManual = TLParser.messageLogEntries().count
    manualDelete(replay, unsafeBitCast(mixed, to: UnsafeRawPointer.self))
    precondition(observed == mixed.map(\.id) && TLParser.messageLogEntries().count == beforeManual, "Manual deletion remains entirely outside notice capture")
    let snapshot = TLParser.incomingDeletionSnapshot()
    let beforeClear = notices.count
    precondition(TLParser.captureIncomingNotices([["account": "account-1", "peer": 42, "id": 1999,
        "namespace": 0, "chat": "private", "text": "queued notice", "date": Date().timeIntervalSince1970]], snapshot: snapshot),
        "Queue a durably observed notice before clear")
    precondition(TLParser.clearMessageData())
    precondition(!TLParser.captureIncomingNotices([["account": "account-1"]], snapshot: snapshot), "Clear epoch rejects stale notice writers")
    RunLoop.current.run(until: Date().addingTimeInterval(0.03))
    precondition(notices.count == beforeClear, "Clear epoch also suppresses a queued notice-only UI delivery")
    withExtendedLifetime(mixed) {}
    print("PASS independent notices: master/type off, exclusions, filters, navigation, replay, no retention, mixed budgets and manual deletion")
}
