import Foundation

@objc(TGExtraPeerInfoStore)
final class PeerInfoStore: NSObject {
    private static let ownUserIdsKey = "TGExtraOwnUserIdsByAccount"
    private static let ownIdLock = NSLock()

    static func ownUserId(for account: String) -> NSNumber? {
        ownIdLock.lock()
        defer { ownIdLock.unlock() }
        return UserDefaults.standard.dictionary(forKey: ownUserIdsKey)?[account] as? NSNumber
    }

    @objc(accountTitle:) static func accountTitle(_ account: String) -> String? {
        guard let id = ownUserId(for: account) else { return nil }
        guard let info = cachedChatInfo(peer: id.int64Value, account: account) ?? cachedPeerInfo(forId: id) else { return nil }
        let name = info["name"] ?? ""
        if let username = info["username"], !username.isEmpty {
            return name.isEmpty ? "@" + username : name + " (@" + username + ")"
        }
        return name.isEmpty ? nil : name + " · " + id.stringValue
    }

    static func rememberOwnUserId(_ id: Int64, account: String) {
        ownIdLock.lock()
        defer { ownIdLock.unlock() }
        var saved = UserDefaults.standard.dictionary(forKey: ownUserIdsKey) ?? [:]
        guard (saved[account] as? NSNumber)?.int64Value != id else { return }
        saved[account] = NSNumber(value: id)
        UserDefaults.standard.set(saved, forKey: ownUserIdsKey)
    }

    static func observe(_ users: [Api.User], account: String?) {
        if TLParser.processingHistoricalImport {
            // Self identity is stable; untimestamped peer names/photos and access
            // hashes from delayed NSE packets must not replace live observations.
            if let account = account, ownUserId(for: account) == nil,
               let own = users.first(where: { ($0.record["flags"] as? Int32 ?? 0) & (1 << 10) != 0 }),
               let id = own.record["id"] as? Int64 { rememberOwnUserId(id, account: account) }
            return
        }
        if let account = account, !account.isEmpty {
            for case let .user(data) in users where data.flags & (1 << 10) != 0 {
                rememberOwnUserId(data.id, account: account)
                break
            }
            // A profile is not the only source of usable peer credentials.
            // Preserve full hashes received in dialogs, messages and updates,
            // including exceptions saved before hash capture was introduced.
            let entries = UserDefaults.standard.array(forKey: "TGExtraGhostExceptions") as? [[String: Any]] ?? []
            let exceptions = Set(entries.compactMap { ($0["id"] as? NSNumber)?.int64Value })
            for case let .user(data) in users where exceptions.contains(data.id) {
                guard data.flags & (1 << 20) == 0, let hash = data.accessHash else { continue }
                ProfileNavigation.rememberAccessHash(peerId: data.id, accessHash: hash, account: account)
            }
        }
        notePeerNames(in: users)
        if let account = account, !account.isEmpty {
            noteScopedUsers(users, account: account)
            ProfileChangesJournal.shared.observe(users, account: account)
        }
    }

    private static let peerNameQueue = DispatchQueue(label: "com.tgextra.peerNames",
                                                     attributes: .concurrent)
    private static var _peerNames = [Int64: [String: String]]()

    private static func notePeerNames(in users: [Api.User]) {
        var batch = [Int64: [String: String]]()
        for user in users {
            guard case let .user(data) = user else { continue }
            var info = [String: String]()
            let name = [data.firstName, data.lastName]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            if !name.isEmpty { info["name"] = name }
            if let username = data.username, !username.isEmpty {
                info["username"] = username
            } else if let extra = data.usernames {
                for case let .username(entry) in extra where !entry.username.isEmpty {
                    info["username"] = entry.username
                    break
                }
            }
            guard !info.isEmpty else { continue }
            batch[data.id] = info
        }
        guard !batch.isEmpty else { return }
        peerNameQueue.async(flags: .barrier) {
            for (id, info) in batch { _peerNames[id] = info }
            if _peerNames.count > 2000 { _peerNames.removeAll(keepingCapacity: true) }
        }
    }

    @objc(cachedPeerInfoForId:) static func cachedPeerInfo(forId id: NSNumber) -> [String: String]? {
        var result: [String: String]?
        peerNameQueue.sync { result = _peerNames[id.int64Value] }
        return result
    }

    private static let chatLock = NSLock()
    private static var chatInfo = [String: [Int64: [String: String]]]()
    private static var chatOrder = [(String, Int64)]()
    private static let chatKindsKey = "TGExtraChatKindsByAccount"
    private static var savedChatKinds = UserDefaults.standard.dictionary(forKey: chatKindsKey) as? [String: String] ?? [:]
    private static var savedKindOrder = savedChatKinds.keys.sorted()

    private static func cache(_ info: [String: String], peer: Int64, account: String) {
        // Synchronous publication matters: deletion scopes read this in the same packet.
        chatLock.lock()
        defer { chatLock.unlock() }
        if chatInfo[account]?[peer] == nil { chatOrder.append((account, peer)) }
        chatInfo[account, default: [:]][peer] = info
        // Channel namespace alone cannot distinguish a megagroup from broadcast.
        // Keep only that immutable classification across launches, scoped by account.
        if peer <= -1_000_000_000_000, let kind = info["kind"] {
            let key = account + ":" + String(peer)
            if savedChatKinds[key] != kind {
                if savedChatKinds[key] == nil { savedKindOrder.append(key) }
                savedChatKinds[key] = kind
                while savedKindOrder.count > 4000 { savedChatKinds.removeValue(forKey: savedKindOrder.removeFirst()) }
                UserDefaults.standard.set(savedChatKinds, forKey: chatKindsKey)
            }
        }
        if chatOrder.count > 4000 {
            let (oldAccount, oldPeer) = chatOrder.removeFirst()
            chatInfo[oldAccount]?.removeValue(forKey: oldPeer)
            if chatInfo[oldAccount]?.isEmpty == true { chatInfo.removeValue(forKey: oldAccount) }
        }
    }

    private static func noteScopedUsers(_ users: [Api.User], account: String) {
        for case let .user(user) in users {
            guard user.flags & ((1 << 20) | (1 << 13)) == 0 else { continue }
            var info = ["kind": "private", "name": [user.firstName, user.lastName]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")]
            info["username"] = user.username
            cache(info, peer: user.id, account: account)
        }
    }

    static func observeChats(_ chats: [TLRecord], account: String?) {
        guard let account = account, !account.isEmpty else { return }
        for chat in chats where chat.typeName == "Chat" {
            guard let id = chat["id"] as? Int64, id > 0,
                  let title = chat["title"] as? String else { continue }
            let kind: String
            let peer: Int64
            switch chat.constructorName {
            case "chat", "chatForbidden": kind = "group"; peer = -id
            case "channel", "channelForbidden":
                guard id <= Int64.max - 1_000_000_000_000,
                      let flags = chat["flags"] as? Int32 else { continue }
                peer = -(1_000_000_000_000 + id)
                if flags & (1 << 8) != 0 { kind = "group" }
                else if flags & (1 << 5) != 0 { kind = "channel" }
                else { continue }
                if flags & (1 << 12) != 0, cachedChatInfo(peer: peer, account: account) != nil { continue }
            default: continue
            }
            var info = ["kind": kind, "name": title]
            info["username"] = chat["username"] as? String
            cache(info, peer: peer, account: account)
        }
    }

    static func chatKind(peer: Int64, account: String?) -> String? {
        guard let account = account, !account.isEmpty, peer != 0 else { return nil }
        if peer > 0 { return "private" }
        if peer > -1_000_000_000_000 { return "group" }
        chatLock.lock()
        defer { chatLock.unlock() }
        return chatInfo[account]?[peer]?["kind"] ?? savedChatKinds[account + ":" + String(peer)]
    }

    static func rememberChatKind(_ kind: String, peer: Int64, account: String) {
        guard ["group", "channel"].contains(kind), peer < -1_000_000_000_000, peer > -2_000_000_000_000 else { return }
        var info = cachedChatInfo(peer: peer, account: account) ?? [:]
        info["kind"] = kind
        cache(info, peer: peer, account: account)
    }

    static func cachedChatInfo(peer: Int64, account: String?) -> [String: String]? {
        guard let account = account, !account.isEmpty else { return nil }
        chatLock.lock()
        defer { chatLock.unlock() }
        return chatInfo[account]?[peer]
    }
}
