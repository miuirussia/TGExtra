import Foundation

func testNotificationImport() {
    flags()
    TLParser.clearMessageData()
    _ = TLParser.clearMessageLog()
    let captured: [String: Any] = ["settings": ["TGExtraAntiRevoke": true, "TGExtraAntiEdit": true], "epoch": "test"]
    let original = serialized(message(992201, text: "original received in extension"))
    let packet: [String: Any] = ["snapshot": captured, "account": testAccount, "packet": original,
        "function": NSNumber(value: 0), "request": Data(), "postboxDeletions": true]
    check(TLParser.importNotificationEntry(packet), "Original must commit even when current switches are off")
    check(MessageHistoryArchive.shared.snapshots(account: testAccount, id: 992201, peer: 42).count == 1,
          "Acknowledgement includes the extension's message snapshot")
    check(MessageHistoryArchive.shared.revision(for: MessageKey(account: testAccount, peer: 42, id: 992201)) != nil,
          "Acknowledgement flushes the five-second original-revision cache")
    let event: [String: Any] = ["account": testAccount, "peer": NSNumber(value: 42), "namespace": 0,
        "id": 992202, "text": "captured before APNs deletion", "date": Date().timeIntervalSince1970]
    let deletion: [String: Any] = ["snapshot": captured, "deletions": [event]]
    MessageHistoryArchive.shared.setReadOnly(true)
    check(!TLParser.importNotificationEntry(deletion), "A failed SQLite commit must retain the handoff")
    MessageHistoryArchive.shared.setReadOnly(false)
    check(TLParser.importNotificationEntry(deletion), "Retry commits the retained deletion")
    check(TLParser.importNotificationEntry(deletion), "Repeat after COMMIT-before-unlink is harmless")
    let entries = TLParser.messageLogEntries().filter { ($0["id"] as? NSNumber)?.int32Value == 992202 }
    check(entries.count == 1 && entries[0]["text"] as? String == "captured before APNs deletion",
          "Exactly one durable event retains the original extension text")
    check(TLParser.isDeleted(992202, peer: 42, account: testAccount), "Exact deletion marker is durable")
    let wireDelete = serialized(Api.Update.updateDeleteChannelMessages(.init(channelId: 77, messages: [992203], pts: 1, ptsCount: 1)))
    check(TLParser.importNotificationEntry(["snapshot": captured, "account": testAccount, "packet": wireDelete]),
          "A wire deletion can be imported before its exact Postbox capture")
    let wireEvent = TLParser.messageLogEntries().first { ($0["id"] as? NSNumber)?.int32Value == 992203 }!
    check(wireEvent["text"] as? String == "", "No TGExtra snapshot means the wire event initially has no text")
    let exact: [String: Any] = ["account": testAccount, "peer": Int64(-1_000_000_000_077), "namespace": 0,
        "id": 992203, "text": "native Postbox original", "date": (wireEvent["date"] as! Double) + 10]
    let exactEntry: [String: Any] = ["snapshot": captured, "deletions": [exact]]
    MessageHistoryArchive.shared.setReadOnly(true)
    check(!TLParser.importNotificationEntry(exactEntry), "Failed enrichment cannot acknowledge the captured handoff")
    MessageHistoryArchive.shared.setReadOnly(false)
    check(TLParser.importNotificationEntry(exactEntry) && TLParser.importNotificationEntry(exactEntry),
          "Retry and COMMIT-before-unlink replay succeed without duplicating the event")
    let enriched = TLParser.messageLogEntries().filter { ($0["id"] as? NSNumber)?.int32Value == 992203 }
    check(enriched.count == 1 && enriched[0]["text"] as? String == "native Postbox original" &&
          enriched[0]["date"] as? Double == wireEvent["date"] as? Double,
          "Exact capture fills the wire event's text while preserving its original observation time")
    testCapturedDeletionArchive()
    testCapturedBannerKinds(captured)
    testNoticeOnlyImport(captured)
    let mixed = Api.Updates.updates(.init(updates: [
        .updateNewMessage(.init(message: message(992203), pts: 4, ptsCount: 1)),
        .updateDeleteMessages(.init(messages: [992203], pts: 5, ptsCount: 1))], users: [], chats: [], date: 1, seq: 1))
    var mixedEntry = packet; mixedEntry["packet"] = serialized(mixed)
    check(TLParser.importNotificationEntry(mixedEntry), "Mixed notification packet imports its message history")
    check(!TLParser.isDeleted(992203, peer: 42, account: testAccount),
          "Raw import cannot invent a deletion outside the exact Postbox decision")
    var invalid = packet
    invalid["packet"] = Data([0, 0, 0, 0])
    check(!TLParser.importNotificationEntry(invalid), "Unknown TL cannot be acknowledged")
    invalid = packet; invalid["account"] = "account-x"
    check(!TLParser.importNotificationEntry(invalid), "Unbound input cannot borrow an account")
    TLParser.clearMessageData()
    _ = TLParser.clearMessageLog()
    flags()
    print("PASS durable extension import: snapshots/original revisions, SQLite failure/retry, exact APNs text/marker, replay deduplication and malformed inputs")
}

private func testNoticeOnlyImport(_ snapshot: [String: Any]) {
    let names = ["TGExtraDeletionBanner", "TGExtraDeletionBannerPrivate", "TGExtraDeletionBannerGroups", "TGExtraDeletionBannerChannels"]
    let saved = names.map { defaults.object(forKey: $0) }
    defer {
        for (name, value) in zip(names, saved) {
            if let value = value { defaults.set(value, forKey: name) } else { defaults.removeObject(forKey: name) }
        }
    }
    RunLoop.current.run(until: Date().addingTimeInterval(0.03))
    defaults.set(true, forKey: names[0]); defaults.set(true, forKey: names[1])
    defaults.set(false, forKey: names[2]); defaults.set(true, forKey: names[3])
    var notices = [[String: Any]](), refreshes = [[String: Any]]()
    let noticeObserver = NotificationCenter.default.addObserver(forName: NSNotification.Name("TGExtraDeletionBanner"), object: nil, queue: nil) {
        notices.append($0.userInfo as! [String: Any])
    }
    let refreshObserver = NotificationCenter.default.addObserver(forName: NSNotification.Name("TGExtraMessageDeletedRealtime"), object: nil, queue: nil) {
        refreshes.append($0.userInfo as! [String: Any])
    }
    defer { NotificationCenter.default.removeObserver(noticeObserver); NotificationCenter.default.removeObserver(refreshObserver) }
    func notice(_ account: String, _ id: Int, peer: Int64 = 42, text: String = "", kind: String? = nil, date: Double = 123456) -> [String: Any] {
        var event: [String: Any] = ["account": account, "peer": peer, "id": id, "namespace": 0, "text": text, "date": date]
        event["chat"] = kind
        return ["snapshot": snapshot, "deletions": [event], "noticeOnly": true]
    }
    let first = notice(testAccount, 993301, peer: 0)
    check(TLParser.importNotificationEntry(first), "A sparse notice has a durable cloud identity without a retention marker")
    let rich = notice(testAccount, 993301, text: "rich native text", kind: "private", date: 123500)
    check(TLParser.importNotificationEntry(rich) && TLParser.importNotificationEntry(rich), "Sparse-before-rich and replay reuse the same event identity")
    check(TLParser.importNotificationEntry(notice("account-882200", 993301, text: "other account", kind: "private")), "Same message ID in another account is independent")
    check(TLParser.importNotificationEntry(notice(testAccount, 993302, peer: -1_000_000_099_101, kind: "channel")), "Exact cold channel type is retained")
    check(TLParser.importNotificationEntry(notice(testAccount, 993303, peer: -1_000_000_099_102, kind: "group")), "Filtered notices still have no retention effects")
    RunLoop.current.run(until: Date().addingTimeInterval(0.03))
    check(notices.count == 3 && notices.last?["chat"] as? String == "channel" && refreshes.isEmpty,
          "Unknown sparse types obey all possible filters; richer metadata emits once when allowed; exact channel notices remain navigable")
    let rows = TLParser.messageLogEntries().filter { ($0["id"] as? Int) == 993301 }
    check(rows.count == 2 && rows.first { $0["account"] as? String == testAccount }?["text"] as? String == "rich native text" &&
          rows.first { $0["account"] as? String == testAccount }?["date"] as? Double == 123456,
          "Notice enrichment preserves first observation chronology and account separation")
    check(!TLParser.isDeleted(993301, peer: 42, account: testAccount) &&
          MessageHistoryArchive.shared.snapshots(account: testAccount, id: 993301, peer: 42).isEmpty,
          "Notice-only imports never create retention markers or snapshots")
    MessageHistoryArchive.shared.setReadOnly(true)
    check(!TLParser.importNotificationEntry(notice(testAccount, 993304, kind: "private")), "Notice storage failure is reported without a false receipt")
    RunLoop.current.run(until: Date().addingTimeInterval(0.03)); let prior = notices.count
    MessageHistoryArchive.shared.setReadOnly(false)
    check(TLParser.importNotificationEntry(notice(testAccount, 993304, kind: "private")), "Notice retries after storage recovery")
    RunLoop.current.run(until: Date().addingTimeInterval(0.03))
    check(notices.count == prior + 1 && refreshes.isEmpty, "Only the successful retry emits a notice, never a protected badge refresh")

    // Cache a real original before disabling protection. A notice cannot pin it
    // or make a later getMessages validation restore a legitimately deleted row.
    flags("TGExtraAntiRevoke")
    _ = TLParser.stripAntiSelfDestruct(serialized(message(993305)), account: testAccount)
    flags()
    check(TLParser.importNotificationEntry(notice(testAccount, 993305, kind: "private")), "Observe a cached, unprotected message")
    let key = MessageKey(account: testAccount, peer: 42, id: 993305)
    check(TLParser.snapshotOrder.keys.contains(key), "Notice-only capture must not pin the cached original")
    let oldAccount = TLParser.processingHistoryAccount, oldIds = TLParser.requestedMessageIds, oldPeer = TLParser.requestedMessagePeer
    TLParser.processingHistoryAccount = testAccount; TLParser.requestedMessageIds = [993305]; TLParser.requestedMessagePeer = 42
    let restored = TLParser.restoreValidatedMessages([])
    TLParser.processingHistoryAccount = oldAccount; TLParser.requestedMessageIds = oldIds; TLParser.requestedMessagePeer = oldPeer
    check(restored.0.isEmpty && !restored.1 && !TLParser.isDeleted(993305, peer: 42, account: testAccount), "Banner-only observation cannot restore deleted messages")

    let wire = serialized(Api.Update.updateDeleteChannelMessages(.init(channelId: 99103, messages: [993306], pts: 1, ptsCount: 1)))
    PeerInfoStore.rememberChatKind("channel", peer: -1_000_000_099_103, account: testAccount)
    _ = TLParser.stripAntiSelfDestruct(wire, account: testAccount)
    check(!TLParser.isDeleted(993306, peer: -1_000_000_099_103, account: testAccount) &&
          TLParser.messageLogEntries().contains { ($0["id"] as? Int) == 993306 }, "Wire fallback observes unprotected deletion without suppressing it")
    print("PASS notice-only archive: sparse/rich replay dedup, account/kind filters, durable retries, no markers/pins/restoration and wire fallback")
}

private func testCapturedBannerKinds(_ snapshot: [String: Any]) {
    let names = ["TGExtraDeletionBanner", "TGExtraDeletionBannerPrivate", "TGExtraDeletionBannerGroups", "TGExtraDeletionBannerChannels"]
    let saved = names.map { defaults.object(forKey: $0) }
    defer {
        for (name, value) in zip(names, saved) {
            if let value = value { defaults.set(value, forKey: name) } else { defaults.removeObject(forKey: name) }
        }
    }
    defaults.set(true, forKey: names[0])
    defaults.set(false, forKey: names[1])
    defaults.set(false, forKey: names[2])
    defaults.set(true, forKey: names[3])
    var notices = [[String: Any]]()
    let observer = NotificationCenter.default.addObserver(forName: NSNotification.Name("TGExtraDeletionBanner"), object: nil, queue: nil) {
        if let event = $0.userInfo as? [String: Any] { notices.append(event) }
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    for (offset, kind) in ["channel", "group"].enumerated() {
        if kind == "group" { defaults.set(true, forKey: names[2]); defaults.set(false, forKey: names[3]) }
        let account = "account-881199"
        let peer = Int64(-1_000_088_119_900 - offset)
        check(PeerInfoStore.chatKind(peer: peer, account: account) == nil, "Captured kind must work without RAM or persisted metadata")
        let event: [String: Any] = ["account": account, "peer": peer, "id": 990900 + offset,
            "namespace": 0, "chat": kind, "text": "Postbox original", "date": Date().timeIntervalSince1970]
        let entry: [String: Any] = ["snapshot": snapshot, "deletions": [event]]
        check(TLParser.importNotificationEntry(entry) && TLParser.importNotificationEntry(entry), "Capture and replay durably import")
        RunLoop.current.run(until: Date().addingTimeInterval(0.03))
        check(notices.count == offset + 1, "Exactly one notice follows the independently enabled captured kind")
        check(notices.last?["account"] as? String == account && (notices.last?["peer"] as? NSNumber)?.int64Value == peer,
              "Notice preserves the account and canonical peer used by chat navigation")
    }
}

private func testCapturedDeletionArchive() {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let path = directory.appendingPathComponent("CapturedEvents.sqlite").path
    let archive = MessageHistoryArchive(path: path)
    func event(_ account: String, _ id: Int, _ text: String, _ date: Double, peer: Int64 = 0) -> [String: Any] {
        ["kind": "deleted", "account": account, "peer": peer, "id": id, "namespace": 0, "text": text, "date": date]
    }
    let first = "deleted:account-1:0:1", other = "deleted:account-2:0:1", queued = "deleted:account-1:0:2"
    archive.saveEvent(event("account-1", 1, "", 100), identifier: first, date: 100)
    archive.saveEvent(event("account-2", 1, "", 101), identifier: other, date: 101)
    check(archive.flush(), "Seed real on-disk wire events")
    var captured = event("account-1", 1, "captured original", 200, peer: 42)
    captured["name"] = "Native name"
    captured["chat"] = "private"
    archive.setReadOnly(true)
    archive.saveEvent(captured, identifier: first, date: 200, enrichDeletion: true)
    check(!archive.flush(), "A failed SQL UPDATE keeps the enrichment pending")
    archive.setReadOnly(false)
    check(archive.flush(), "Pending enrichment retries without resubmitting the capture")
    var values = archive.eventEntries()
    check(values.count == 2 && values[0]["account"] as? String == "account-2",
          "Enrichment preserves the SQL chronology and another account's independent event")
    check(values[0]["text"] as? String == "" && values[1]["text"] as? String == "captured original" &&
          values[1]["date"] as? Double == 100 && (values[1]["peer"] as? NSNumber)?.int64Value == 42 &&
          values[1]["name"] as? String == "Native name" && values[1]["chat"] as? String == "private",
          "Only the matching account is enriched; the first time and captured peer metadata survive")
    archive.saveEvent(event("account-1", 1, "different replay", 300, peer: 42), identifier: first, date: 300, enrichDeletion: true)
    archive.saveEvent(event("account-1", 1, "", 400), identifier: first, date: 400, enrichDeletion: true)
    check(archive.flush() && archive.eventEntries()[1]["text"] as? String == "captured original",
          "Neither a conflicting replay nor an empty capture can replace committed text")
    archive.setReadOnly(true)
    archive.saveEvent(event("account-1", 2, "", 110), identifier: queued, date: 110)
    check(!archive.flush(), "An uncommitted wire event remains pending on SQL failure")
    archive.saveEvent(event("account-1", 2, "queued capture", 210, peer: 43), identifier: queued, date: 210, enrichDeletion: true)
    archive.saveEvent(event("account-1", 2, "", 310), identifier: queued, date: 310)
    check(!archive.flush(), "Pending capture and sparse replay retain retryable state")
    archive.setReadOnly(false)
    check(archive.flush(), "Retry commits the merged pending event")
    values = MessageHistoryArchive(path: path).eventEntries()
    check(values.count == 3 && values[0]["text"] as? String == "queued capture" && values[0]["date"] as? Double == 110 &&
          values[2]["text"] as? String == "captured original" && values[2]["date"] as? Double == 100,
          "Reopening SQLite preserves enriched text, first-observation ordering and replay deduplication")
}
