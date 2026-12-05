import Foundation
import tgapiC
import TestSupport

private func expect(_ value: @autoclosure () -> Bool, _ reason: String) {
    if !value() { fatalError(reason) }
}
private func record(_ type: String, _ constructor: String, _ fields: [String: Any]) -> TLRecord {
    let value = TLRecord(type: type, constructor: constructor)
    for (name, field) in fields { value[name] = field }
    value.normalizeOptionalFlags()
    return value
}
private func user(_ id: Int64, name: String = "Anna", username: String? = "anna", photo: Int64? = nil,
                  flags: Int32 = 0) -> Api.User {
    var fields: [String: Any] = ["flags": flags, "flags2": Int32(0), "id": id, "firstName": name]
    fields["username"] = username
    if let photo = photo {
        fields["photo"] = record("UserProfilePhoto", "userProfilePhoto", ["flags": Int32(0), "photoId": photo, "dcId": Int32(2)])
    }
    return Api.User(record("User", "user", fields))!
}
private func bytes(_ value: Any) -> Data {
    let buffer = Buffer()
    Api.serializeObject(value, buffer: buffer, boxed: true)
    guard let data = buffer.makeValidData() else { fatalError("Invalid fixture") }
    return data
}
private func decoded(_ data: Data) -> TLRecord {
    let reader = BufferReader(Buffer(data: data))
    guard let signature = reader.readInt32(), let value = Api.parse(reader, signature: signature),
          reader.offset == UInt(data.count), let result = Api.record(value) else { fatalError("Invalid result") }
    return result
}
private func packet(_ users: [Api.User], chats: [TLRecord] = []) -> TLRecord {
    record("messages.Messages", "messages", ["messages": [TLRecord](), "topics": [TLRecord](),
        "chats": chats, "users": users.map { $0.record }])
}
private func process(_ data: Data, account: String?, native: Bool, function: Int32 = 0) -> Data {
    if native {
        guard let output = TGExtraNativeFixtureParse(data, account, function, nil, true) else { fatalError("Native parse failed") }
        return output
    }
    return (TLParser.handleResponse(data as NSData, functionID: NSNumber(value: function), account: account) as Data?) ?? data
}
private func journalTests(_ defaults: UserDefaults, directory: URL) {
    let archive = MessageHistoryArchive(path: ":memory:")
    let url = directory.appendingPathComponent("baseline.plist")
    var journal: ProfileChangesJournal? = ProfileChangesJournal(url: url, archive: archive)
    defaults.set(true, forKey: "TGExtraProfileChangesLog")
    journal!.observe([user(41, photo: 100)], account: "account-1")
    expect(archive.eventEntries().isEmpty, "First observation must only establish a baseline")
    journal!.flushForTesting()
    journal = nil
    journal = ProfileChangesJournal(url: url, archive: archive)
    journal!.observe([user(41, name: "Ann", username: nil, photo: 101)], account: "account-1")
    let events = archive.eventEntries()
    expect(events.count == 3, "Restored baseline must log exactly three changed fields")
    for event in events {
        expect(event["kind"] as? String == "profile" && event["account"] as? String == "account-1", "Real archive event and account")
        expect((event["peer"] as? NSNumber)?.int64Value == 41 && event["id"] as? Int == 0 && event["namespace"] as? Int == 0, "Canonical event keys")
        expect(event["date"] is Double, "Observation date must be stored")
    }
    expect(events.first { $0["field"] as? String == "username" }?["text"] as? String == "", "Username removal")
    expect(events.first { $0["field"] as? String == "photo" }?["old"] as? String == "100", "Photo identity fact")
    journal!.observe([user(41, name: "Ann", username: nil, photo: 101)], account: "account-1")
    journal!.observe([user(41, name: "Other")], account: "account-2")
    for flags: Int32 in [1 << 20, 1 << 10, 1 << 13] {
        journal!.observe([user(41, name: "Ignored", flags: flags)], account: "account-1")
    }
    journal!.observe([user(41, name: "Ann", username: nil, photo: 101)], account: "account-1")
    expect(archive.eventEntries().count == 3, "Duplicates, another account, min/self/deleted must neither produce facts nor replace baseline")
    defaults.set(false, forKey: "TGExtraProfileChangesLog")
    journal!.observe([user(41, name: "Silent")], account: "account-1")
    defaults.set(true, forKey: "TGExtraProfileChangesLog")
    journal!.observe([user(41, name: "Silent")], account: "account-1")
    expect(archive.eventEntries().count == 3, "Disabled observations update baseline silently")
    DispatchQueue.concurrentPerform(iterations: 80) { _ in
        journal!.observe([user(41, name: "Concurrent")], account: "account-1")
    }
    expect(archive.eventEntries().count == 4, "Concurrent identical observations produce only one fact")
    PeerInfoStore.rememberOwnUserId(77, account: "account-1")
    journal!.observe([user(77)], account: "account-1")
    journal!.observe([user(77, name: "Own user without self flag")], account: "account-1")
    expect(archive.eventEntries().count == 4, "Known own id is skipped even without the self flag")
    func nameUpdate(_ id: Int64, name: String, username: String?) -> TLRecord {
        let names = username.map { [record("Username", "username", ["flags": Int32(1 << 1), "username": $0])] } ?? []
        return record("Update", "updateUserName", ["userId": id, "firstName": name, "lastName": "", "usernames": names])
    }
    journal!.observeNameUpdate(nameUpdate(41, name: "Concurrent", username: "live1"), account: "account-1")
    journal!.observeNameUpdate(nameUpdate(41, name: "Concurrent", username: "live2"), account: "account-1")
    journal!.observeNameUpdate(nameUpdate(41, name: "Concurrent", username: nil), account: "account-1")
    expect(archive.eventEntries().count == 7, "Every received username update, including removal and intermediate values, must be recorded")
    journal!.observeNameUpdate(nameUpdate(41, name: "Concurrent", username: nil), account: "account-1")
    journal!.observeNameUpdate(nameUpdate(77, name: "Own live update", username: "own"), account: "account-1")
    expect(archive.eventEntries().count == 7, "Duplicate and own-account updates must not add events")
    journal!.observeNameUpdate(nameUpdate(52, name: "Anna", username: "anna"), account: "account-new")
    journal!.observe([user(52, photo: 999)], account: "account-new")
    expect(archive.eventEntries().count == 7, "A name-only baseline cannot invent a photo change on its first full-user observation")
    let bounded = ProfileChangesJournal(url: directory.appendingPathComponent("bounded.plist"), limit: 3, archive: archive)
    bounded.observe((100..<110).map { user(Int64($0)) }, account: "account-1")
    expect(bounded.baselineCountForTesting == 3, "Baseline storage must be bounded")
    bounded.flushForTesting()
    expect(ProfileChangesJournal(url: directory.appendingPathComponent("bounded.plist"), limit: 3, archive: archive).baselineCountForTesting == 3, "Bound survives restore")
}
private func responseTests(_ defaults: UserDefaults) {
    for mode in 0..<4 {
        let native = mode % 2 == 1
        let account = "account-\(901 + mode)"
        defaults.set(mode >= 2, forKey: "TGExtraAntiEdit")
        let channel = record("Chat", "channelForbidden", ["flags": Int32(1 << 5), "id": Int64(70), "accessHash": Int64(0), "title": "Broadcast"])
        let group = record("Chat", "channelForbidden", ["flags": Int32(1 << 8), "id": Int64(71), "accessHash": Int64(0), "title": "Megagroup"])
        _ = process(bytes(packet([user(51)], chats: [channel, group])), account: account, native: native)
        expect(PeerInfoStore.chatKind(peer: -1_000_000_000_070, account: account) == "channel", "Early scan channel type")
        expect(PeerInfoStore.chatKind(peer: -1_000_000_000_071, account: account) == "group", "Megagroups are groups")
        expect(PeerInfoStore.chatKind(peer: 51, account: account) == "private" && PeerInfoStore.chatKind(peer: -80, account: account) == "group", "Canonical peer kinds")
        expect(PeerInfoStore.cachedChatInfo(peer: -1_000_000_000_070, account: "account-missing") == nil, "Names must not cross accounts")
        expect(PeerInfoStore.chatKind(peer: -1_000_000_000_070, account: nil) == nil, "No account cannot borrow types")
        expect(PeerInfoStore.cachedChatInfo(peer: 51, account: account)?["name"] == "Anna", "Scoped user names")
        let prior = MessageHistoryArchive.shared.eventEntries().count
        _ = process(bytes(packet([user(51, name: "Changed")])), account: account, native: native)
        expect(MessageHistoryArchive.shared.eventEntries().count == prior + 1, "Both response paths must emit real profile events")
        let liveUsername = record("Username", "username", ["flags": Int32(1 << 1), "username": "live"])
        let nameUpdate = record("Update", "updateUserName", ["userId": Int64(51), "firstName": "Changed",
            "lastName": "", "usernames": [liveUsername]])
        _ = process(bytes(nameUpdate), account: account, native: native)
        expect(MessageHistoryArchive.shared.eventEntries().count == prior + 2, "Live username updates reach both scanner and native paths")
        let protectedChannel = record("Chat", "channel", ["flags": Int32((1 << 5) | (1 << 27)), "flags2": Int32(0),
            "id": Int64(70), "title": "Broadcast", "date": Int32(0),
            "photo": record("ChatPhoto", "chatPhotoEmpty", [:])])
        var fields: [String: Any] = ["flags": Int32(1), "expires": Int32(999),
            "peer": record("Peer", "peerChannel", ["channelId": Int64(70)]), "psaType": "test", "psaMessage": "PSA",
            "pendingSuggestions": ["AUTOARCHIVE_POPULAR"], "chats": [protectedChannel], "users": [user(51, name: "Changed").record]]
        fields["dismissedSuggestions"] = ["DISMISSED"]
        let promo = record("help.PromoData", "promoData", fields)
        expect(promo.descriptor != nil, "PromoData exists in official schema fixture")
        let original = bytes(promo)
        defaults.set(false, forKey: "TGExtraHideProxyPromo")
        expect(process(original, account: account, native: native) == original, "Disabled promo switch preserves original bytes")
        defaults.set(true, forKey: "TGExtraHideProxyPromo")
        let output = process(original, account: account, native: native)
        let patched = decoded(output)
        expect(patched.constructorName == "promoData" && (patched["flags"] as? Int32 ?? 1) & 1 == 0, "Strip proxy without replacing suggestions with promoDataEmpty")
        expect(patched["peer"] == nil && patched["psaType"] == nil && patched["psaMessage"] == nil, "Drop only promo fields")
        expect(patched["pendingSuggestions"] as? [String] == ["AUTOARCHIVE_POPULAR"], "Pending suggestions survive")
        if patched.descriptor?.fieldIndices["dismissedSuggestions"] != nil {
            expect(patched["dismissedSuggestions"] as? [String] == ["DISMISSED"], "Dismissed suggestions survive")
        }
        expect((patched["chats"] as? [TLRecord])?.count == 1 && (patched["users"] as? [TLRecord])?.count == 1, "Promo metadata survives")
        expect(((patched["chats"] as? [TLRecord])?.first?["flags"] as? Int32 ?? 0) & (1 << 27) != 0,
               "Promo hiding alone must not change peer forwarding protection")
        expect(process(output, account: account, native: native) == output, "Promo rewrite is idempotent")
        let changedKind = record("Chat", "channelForbidden", ["flags": Int32(1 << 8), "id": Int64(70), "accessHash": Int64(0), "title": "Other account group"])
        _ = process(bytes(packet([], chats: [changedKind])), account: "account-999", native: native)
        expect(PeerInfoStore.chatKind(peer: -1_000_000_000_070, account: account) == "channel" &&
               PeerInfoStore.chatKind(peer: -1_000_000_000_070, account: "account-999") == "group", "Same peer types remain isolated by account")
        let vector = Buffer()
        vector.appendInt32(481674261)
        vector.appendInt32(1)
        user(51, name: "Vector", photo: 123).serialize(vector, true)
        let vectorPrior = MessageHistoryArchive.shared.eventEntries().count
        _ = process(vector.makeData(), account: account, native: native, function: 227648840)
        expect(MessageHistoryArchive.shared.eventEntries().count == vectorPrior + 2, "User vectors journal name/photo facts in both paths")
        let nilPrior = MessageHistoryArchive.shared.eventEntries().count
        _ = process(bytes(packet([user(51, name: "Unscoped")])), account: nil, native: native)
        expect(MessageHistoryArchive.shared.eventEntries().count == nilPrior, "Unscoped responses cannot journal")
    }
}

private func historicalImportTests(_ defaults: UserDefaults) {
    defaults.set(true, forKey: "TGExtraProfileChangesLog")
    let account = "account-8101", other = "account-8102"
    PeerInfoStore.rememberOwnUserId(9000, account: account)
    let a = user(61, name: "Historical A", username: "old_a", photo: 810)
    let b = user(61, name: "Current B", username: "current_b", photo: 811)
    let c = user(61, name: "Other account C", username: "other_c", photo: 812)
    let chat = record("Chat", "channelForbidden", ["flags": Int32(1 << 5), "id": Int64(90), "accessHash": Int64(1), "title": "Current chat"])
    let oldChat = record("Chat", "channelForbidden", ["flags": Int32(1 << 5), "id": Int64(90), "accessHash": Int64(1), "title": "Historical chat"])
    _ = process(bytes(packet([a])), account: account, native: false)
    _ = process(bytes(packet([b], chats: [chat])), account: account, native: false)
    _ = process(bytes(packet([c])), account: other, native: false)
    let currentInfo = PeerInfoStore.cachedChatInfo(peer: 61, account: account)
    let otherInfo = PeerInfoStore.cachedChatInfo(peer: 61, account: other)
    let globalInfo = PeerInfoStore.cachedPeerInfo(forId: 61)
    let currentChat = PeerInfoStore.cachedChatInfo(peer: -1_000_000_000_090, account: account)
    let before = MessageHistoryArchive.shared.eventEntries().filter { $0["kind"] as? String == "profile" }.count
    let update = record("Update", "updateUserName", ["userId": Int64(61), "firstName": "Historical A",
        "lastName": "", "usernames": [record("Username", "username", ["flags": Int32(2), "username": "old_a"])]])
    let vector = Buffer(); vector.appendInt32(481674261); vector.appendInt32(1); a.serialize(vector, true)
    let peer = record("Peer", "peerUser", ["userId": Int64(61)])
    let original = record("Message", "message", ["flags": Int32(1 << 8), "flags2": Int32(0), "id": Int32(88101),
        "peerId": peer, "fromId": peer, "date": Int32(1234), "message": "NSE original"])
    let edited = record("Message", "message", ["flags": Int32((1 << 8) | (1 << 15)), "flags2": Int32(0), "id": Int32(88101),
        "peerId": peer, "fromId": peer, "date": Int32(1234), "editDate": Int32(1235), "message": "NSE edited"])
    let originalPacket = packet([a]); originalPacket["messages"] = [original]
    let editedPacket = packet([a]); editedPacket["messages"] = [edited]
    for modern in [false, true] {
        for data in [bytes(packet([a], chats: [oldChat])), bytes(update), vector.makeData(), bytes(originalPacket), bytes(editedPacket)] {
            var entry: [String: Any] = ["snapshot": ["settings": ["TGExtraAntiRevoke": true, "TGExtraAntiEdit": true]],
                "packet": data, "account": account]
            if modern { entry["postboxDeletions"] = true }
            expect(TLParser.importNotificationEntry(entry), "Legacy and current raw handoffs receive durable receipts")
            expect(!TLParser.processingHistoricalImport, "Historical guard is restored on successful import")
            expect(MessageHistoryArchive.shared.eventEntries().filter { $0["kind"] as? String == "profile" }.count == before,
                   "Historical users and updateUserName cannot fabricate profile changes")
            expect(PeerInfoStore.cachedChatInfo(peer: 61, account: account) == currentInfo &&
                   PeerInfoStore.cachedChatInfo(peer: 61, account: other) == otherInfo &&
                   PeerInfoStore.cachedPeerInfo(forId: 61) == globalInfo &&
                   PeerInfoStore.cachedChatInfo(peer: -1_000_000_000_090, account: account) == currentChat,
                   "Historical packets cannot overwrite scoped, shared or chat names")
        }
    }
    expect(TLParser.editHistory(forId: 88101, peer: 61, account: account) == ["NSE original", "NSE edited"], "Guard preserves message/edit-history replay")
    expect(MessageHistoryArchive.shared.snapshots(account: account, id: 88101, peer: 61).count == 1, "Message snapshot still has a durable receipt")
    expect(!TLParser.importNotificationEntry(["snapshot": ["settings": [:]], "packet": Data([0, 0, 0, 0]), "account": account]), "Reject malformed import")
    expect(!TLParser.processingHistoricalImport, "Historical guard is restored on parse failure")
    let failedPacket = packet([a])
    let fresh = record("Message", "message", original.fields); fresh["id"] = Int32(88102)
    failedPacket["messages"] = [fresh]
    let retryEntry: [String: Any] = ["snapshot": ["settings": ["TGExtraAntiRevoke": true, "TGExtraAntiEdit": true]],
        "packet": bytes(failedPacket), "account": account]
    MessageHistoryArchive.shared.setReadOnly(true)
    expect(!TLParser.importNotificationEntry(retryEntry), "Failed durable receipt remains retryable")
    expect(!TLParser.processingHistoricalImport, "Historical guard is restored on durable-receipt failure")
    MessageHistoryArchive.shared.setReadOnly(false)
    expect(TLParser.importNotificationEntry(retryEntry), "Retry remains historical")
    TLParser.processingHistoricalImport = true
    expect(!TLParser.importNotificationEntry(["snapshot": ["settings": [:]], "packet": Data([0, 0, 0, 0]), "account": account]), "Nested malformed replay fails")
    expect(TLParser.processingHistoricalImport, "Nested replay restores its caller's guard")
    TLParser.processingHistoricalImport = false
    _ = process(bytes(packet([b])), account: account, native: true)
    _ = process(bytes(packet([c])), account: other, native: true)
    expect(MessageHistoryArchive.shared.eventEntries().filter { $0["kind"] as? String == "profile" }.count == before,
           "Current name/username/photo baselines survive replay, without a duplicate A-to-B change")
    print("PASS historical NSE users/name updates/vectors: legacy and modern handoffs, current baselines, caches/accounts, no phantom changes and durable message/edit import")
}

@main
private enum ProfileFeaturesTests {
    static func main() throws {
        let defaults = TGExtraUseTestDefaults()!
        // A fresh process has no chatInfo RAM entries. Seed only the persisted
        // account-scoped kind table, as left by the preceding launch.
        let coldPeer: Int64 = -1_000_000_000_888
        defaults.set(["account-777:\(coldPeer)": "channel", "account-778:\(coldPeer)": "group"], forKey: "TGExtraChatKindsByAccount")
        expect(PeerInfoStore.cachedChatInfo(peer: coldPeer, account: "account-777") == nil, "Start with cold RAM")
        expect(PeerInfoStore.chatKind(peer: coldPeer, account: "account-777") == "channel" &&
               PeerInfoStore.chatKind(peer: coldPeer, account: "account-778") == "group", "Reload real stored classifications independently by account")
        defaults.set(true, forKey: "TGExtraAntiRevoke")
        defaults.set(true, forKey: "TGExtraAntiRevokeGroups")
        defaults.set(false, forKey: "TGExtraAntiRevokeChannels")
        expect(!TLParser.keepsDeletedMessage(id: 1, peer: coldPeer, account: "account-777", namespace: 0) &&
               TLParser.keepsDeletedMessage(id: 1, peer: coldPeer, account: "account-778", namespace: 0), "Cold wire fallback honors exact persisted types")
        for key in ["TGExtraAntiRevoke", "TGExtraAntiRevokeGroups", "TGExtraAntiRevokeChannels"] { defaults.removeObject(forKey: key) }
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TGEXTRA_TEST_FEATURE_DIR"]!)
        var notifications = 0
        let observer = NotificationCenter.default.addObserver(forName: NSNotification.Name("TGExtraMessageLogChanged"), object: nil, queue: nil) { _ in
            expect(Thread.isMainThread, "Journal notifications must run on main queue")
            notifications += 1
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        journalTests(defaults, directory: directory)
        _ = TLParser.nativeTLAvailable()
        TGExtraNativeFixtureEnable()
        expect(TLParser.nativeTLAvailable(), "Native fixture must install")
        responseTests(defaults)
        historicalImportTests(defaults)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        expect(notifications > 0, "Profile facts must notify the existing event UI")
        print("PASS profile restart/concurrency/bounds/account isolation; parsed/native metadata and promo suggestions")
    }
}
