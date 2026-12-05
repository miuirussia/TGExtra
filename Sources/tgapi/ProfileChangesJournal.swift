import Foundation

// Baselines are independent of the event archive: clearing the journal must not
// turn the next full profile into an invented change, or require a DB migration.
final class ProfileChangesJournal {
    static let shared = ProfileChangesJournal()
    private struct Baseline: Codable {
        let name: String
        let username: String
        let photo: String?
        let seen: TimeInterval
    }
    private let queue = DispatchQueue(label: "TGExtra.ProfileChanges")
    private let url: URL
    private let limit: Int
    private let archive: MessageHistoryArchive
    private var profiles: [String: [String: Baseline]]
    private var writeScheduled = false

    private static var defaultURL: URL {
#if TGEXTRA_TESTING
        return URL(fileURLWithPath: ProcessInfo.processInfo.environment["TGEXTRA_TEST_PROFILE_PATH"]
            ?? NSTemporaryDirectory() + "TGExtraProfileBaselines-\(ProcessInfo.processInfo.processIdentifier).plist")
#else
        return URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/TGExtra/ProfileBaselines.plist")
#endif
    }

    init(url: URL = ProfileChangesJournal.defaultURL,
         limit: Int = 4000, archive: MessageHistoryArchive = .shared) {
        self.url = url
        self.limit = limit
        self.archive = archive
        profiles = (try? Data(contentsOf: url)).flatMap {
            try? PropertyListDecoder().decode([String: [String: Baseline]].self, from: $0)
        } ?? [:]
    }

    func observe(_ users: [Api.User], account: String) {
        let enabled = UserDefaults.standard.bool(forKey: "TGExtraProfileChangesLog")
        let own = PeerInfoStore.ownUserId(for: account)?.int64Value
        queue.sync {
            var dirty = false
            var logged = false
            for case let .user(user) in users {
                // min users omit fields; self/deleted users are not profile facts.
                guard user.id > 0, user.id != own,
                      user.flags & ((1 << 20) | (1 << 10) | (1 << 13)) == 0 else { continue }
                let photo: String
                if let value = user.photo, value.constructorName == "userProfilePhoto",
                   let id = value["photoId"] as? Int64 { photo = String(id) }
                else if user.photo == nil || user.photo?.constructorName == "userProfilePhotoEmpty" { photo = "" }
                else { continue } // Unknown photo layouts cannot prove a removal.
                let username = user.username ?? user.usernames?.compactMap { value -> String? in
                    guard case let .username(data) = value, data.flags & (1 << 1) != 0 else { return nil }
                    return data.username
                }.first ?? ""
                let now = Date().timeIntervalSince1970
                let next = Baseline(name: String([user.firstName, user.lastName].compactMap { $0 }
                    .filter { !$0.isEmpty }.joined(separator: " ").prefix(1024)),
                    username: String(username.prefix(256)), photo: photo, seen: now)
                let key = String(user.id)
                if let old = profiles[account]?[key] {
                    let changes: [(String, String?, String?)] = [("name", old.name, next.name), ("username", old.username, next.username),
                                   ("photo", old.photo, next.photo)]
                    if enabled {
                        for (field, before, after) in changes where before != after {
                            guard let before = before, let after = after else { continue }
                            let event: [String: Any] = ["kind": "profile", "field": field, "old": before,
                                "text": after, "date": now, "account": account, "peer": user.id,
                                "id": 0, "namespace": 0, "name": next.name]
                            archive.saveEvent(event, identifier: "profile:" + UUID().uuidString, date: now)
                            logged = true
                        }
                    }
                    if old.name == next.name && old.username == next.username && old.photo == next.photo,
                       now - old.seen < 3600 { continue }
                }
                profiles[account, default: [:]][key] = next
                dirty = true
            }
            guard dirty else { return }
            trim()
            if !writeScheduled {
                writeScheduled = true
                queue.asyncAfter(deadline: .now() + 0.25) { self.persist() }
            }
            if logged { TLParser.notifyEventLogChanged() }
        }
    }

    // updateUserName carries a full name and username vector, but no photo.
    // Observe it in wire order so consecutive updates are not collapsed into a
    // later full-user fetch. An unknown photo cannot prove an avatar change.
    func observeNameUpdate(_ update: TLRecord, account: String) {
        guard update.typeName == "Update", update.constructorName == "updateUserName",
              let id = update["userId"] as? Int64, id > 0,
              id != PeerInfoStore.ownUserId(for: account)?.int64Value,
              let first = update["firstName"] as? String, let last = update["lastName"] as? String,
              let usernames = update["usernames"] as? [TLRecord] else { return }
        let name = String([first, last].filter { !$0.isEmpty }.joined(separator: " ").prefix(1024))
        let username = String((usernames.first {
            ($0["flags"] as? Int32 ?? 0) & (1 << 1) != 0
        }?["username"] as? String ?? "").prefix(256))
        let enabled = UserDefaults.standard.bool(forKey: "TGExtraProfileChangesLog")
        queue.sync {
            let key = String(id)
            let old = profiles[account]?[key]
            let now = Date().timeIntervalSince1970
            var logged = false
            if enabled, let old = old {
                for (field, before, after) in [("name", old.name, name), ("username", old.username, username)] where before != after {
                    let event: [String: Any] = ["kind": "profile", "field": field, "old": before, "text": after,
                        "date": now, "account": account, "peer": id, "id": 0, "namespace": 0, "name": name]
                    archive.saveEvent(event, identifier: "profile:" + UUID().uuidString, date: now)
                    logged = true
                }
            }
            if old?.name == name && old?.username == username { return }
            profiles[account, default: [:]][key] = Baseline(name: name, username: username, photo: old?.photo, seen: now)
            trim()
            if !writeScheduled {
                writeScheduled = true
                queue.asyncAfter(deadline: .now() + 0.25) { self.persist() }
            }
            if logged { TLParser.notifyEventLogChanged() }
        }
    }

    private func trim() {
        let all = profiles.flatMap { account, values in values.map { (account, $0.key, $0.value.seen) } }
        guard all.count > limit else { return }
        for (account, peer, _) in all.sorted(by: { $0.2 < $1.2 }).prefix(max(0, all.count - limit)) {
            profiles[account]?.removeValue(forKey: peer)
            if profiles[account]?.isEmpty == true { profiles.removeValue(forKey: account) }
        }
    }

    private func persist() {
        writeScheduled = false
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            try encoder.encode(profiles).write(to: url, options: .atomic)
        } catch { NSLog("[TGExtra] Profile baseline: %@", error.localizedDescription) }
    }

#if TGEXTRA_TESTING
    func flushForTesting() { queue.sync { persist() } }
    var baselineCountForTesting: Int { queue.sync { profiles.values.reduce(0) { $0 + $1.count } } }
#endif
}
