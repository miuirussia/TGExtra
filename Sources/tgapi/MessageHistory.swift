import Foundation

final class MessageHistoryStore {
    private let queue = DispatchQueue(label: "com.tgextra.editHistory", attributes: .concurrent)
    private struct EditEntry {
        var versions: [String]
        var editDate: Int32?
        var contents: [[String: Data]]
        // Zero denotes a revision whose timestamp was not saved by older builds.
        var dates: [Int32]
    }

    private var entries = [MessageKey: EditEntry]()
    private var cacheOrder = MessageKeyOrder()
    private var originalOrder = [MessageKey]()
    private var loaded = false
    private let archive: MessageHistoryArchive
    private var dirty = Set<MessageKey>()

    init(archive: MessageHistoryArchive = .shared) { self.archive = archive }

    private var persistScheduled = false
    private var persistGeneration: UInt64 = 0
    private let storageKey = "TGExtraEditHistoryByAccount"

    private let maxTrackedOriginals = 2000
    private let maxVersionsPerMessage = 20

    func load() {
        queue.async(flags: .barrier) { [self] in _ = loadLocked() }
    }

    @discardableResult
    func flush() -> Bool {
        queue.sync(flags: .barrier) {
            guard loadLocked() else { return false }
            for key in Array(dirty) { persistLocked(key) }
            return archive.flush()
        }
    }

    private func loadLocked() -> Bool {
        if loaded { return true }
        let legacy = UserDefaults.standard.dictionary(forKey: storageKey) as? [String: [String: Any]] ?? [:]
        guard archive.migrate(legacy) else { return false }
        originalOrder = archive.originalKeys()
        UserDefaults.standard.removeObject(forKey: storageKey)
        loaded = true
        trimOriginalsLocked()
        return true
    }

    private func trimOriginalsLocked() {
        while originalOrder.count > maxTrackedOriginals {
            let key = originalOrder.removeFirst()
            entries.removeValue(forKey: key)
            cacheOrder.remove(key)
            dirty.remove(key)
            archive.remove(key)
        }
    }

    private func entryLocked(for key: MessageKey) -> EditEntry? {
        guard loadLocked() else { return nil }
        cacheOrder.append(key)
        if let entry = entries[key] { return entry }
        guard let value = archive.revision(for: key), let versions = value["versions"] as? [String], !versions.isEmpty else {
            cacheOrder.remove(key)
            return nil
        }
        let savedContents = value["contents"] as? [[String: Data]] ?? []
        var dates = value["dates"] as? [Int32] ?? []
        if dates.count != versions.count {
            dates = Array(repeating: 0, count: versions.count)
            dates[dates.count - 1] = (value["editDate"] as? NSNumber)?.int32Value ?? 0
        }
        let entry = EditEntry(versions: versions, editDate: (value["editDate"] as? NSNumber)?.int32Value,
                              contents: savedContents.count == versions.count ? savedContents : Array(repeating: [:], count: versions.count),
                              dates: dates)
        entries[key] = entry
        trimCacheLocked()
        return entry
    }

    private func trimCacheLocked() {
        while cacheOrder.count > maxTrackedOriginals, let key = cacheOrder.first {
            if dirty.contains(key) { persistLocked(key) }
            entries.removeValue(forKey: key)
            cacheOrder.remove(key)
        }
    }

    private func persistLocked(_ key: MessageKey) {
        guard let entry = entries[key] else { return }
        var value: [String: Any] = ["versions": entry.versions, "contents": entry.contents, "dates": entry.dates]
        if let date = entry.editDate { value["editDate"] = NSNumber(value: date) }
        dirty.remove(key)
        archive.save(value, key: key)
    }

    private func schedulePersistLocked() {
        guard !persistScheduled else { return }
        persistScheduled = true
        let generation = persistGeneration
        queue.asyncAfter(deadline: .now() + 5.0, flags: .barrier) { [self] in
            guard generation == persistGeneration else { return }
            persistScheduled = false
            var batch = [MessageKey: [String: Any]]()
            for key in dirty {
                guard let entry = entries[key] else { continue }
                var value: [String: Any] = ["versions": entry.versions, "contents": entry.contents, "dates": entry.dates]
                if let date = entry.editDate { value["editDate"] = NSNumber(value: date) }
                batch[key] = value
            }
            dirty.removeAll()
            archive.save(batch)
        }
    }

    private func contentDiffers(_ lhs: [String: Data], _ rhs: [String: Data], fields: [String]) -> Bool {
        return fields.contains { field in
            guard let before = lhs[field], let after = rhs[field] else { return false }
            return before != after
        }
    }

    func record(_ text: String, key: MessageKey, editDate: Int32?,
                allowUndatedEdit: Bool = false, content: [String: Data],
                localSnapshot: Bool = false, messageDate: Int32? = nil) -> Bool {
        return queue.sync(flags: .barrier) {
            guard loadLocked() else { return false }
            guard var entry = entryLocked(for: key) else {
                entries[key] = EditEntry(versions: [text], editDate: editDate, contents: [content], dates: [editDate ?? messageDate ?? 0])
                cacheOrder.append(key)
                originalOrder.append(key)
                dirty.insert(key)
                trimOriginalsLocked()
                trimCacheLocked()
                schedulePersistLocked()
                return false
            }
            if entry.versions.count == 1, entry.dates[0] == 0, let date = messageDate, date > 0, editDate == nil {
                entry.dates[0] = date
                entries[key] = entry
                dirty.insert(key)
                schedulePersistLocked()
            }
            guard editDate != nil || allowUndatedEdit else { return false }
            if let date = editDate, let latestDate = entry.editDate, date < latestDate { return false }
            let previousContent = entry.contents.last ?? [:]
            let contentChanged = contentDiffers(previousContent, content, fields: ["entities", "mediaIdentity", "rich"])
            if localSnapshot, let latestDate = entry.editDate {
                guard let date = editDate else { return false }
                if date <= latestDate && (entry.versions.last != text || contentChanged) { return false }
            }
            let dateChanged = editDate != nil && entry.editDate != editDate
            if let date = editDate { entry.editDate = date }
            guard entry.versions.last != text || contentChanged else {
                let merged = previousContent.merging(content) { _, observed in observed }
                let learnedContent = merged != previousContent
                if learnedContent { entry.contents[entry.contents.count - 1] = merged }
                let learnedDate = entry.dates.last == 0 && (editDate ?? 0) > 0
                if dateChanged || learnedDate, let date = editDate { entry.dates[entry.dates.count - 1] = date }
                if dateChanged || learnedContent || learnedDate {
                    entries[key] = entry
                    if entry.versions.count > 1 { persistLocked(key) }
                    else { dirty.insert(key); schedulePersistLocked() }
                }
                return false
            }
            if entry.versions.count == 1 { originalOrder.removeAll { $0 == key } }
            entry.versions.append(text)
            entry.contents.append(content)
            entry.dates.append(editDate ?? Int32(Date().timeIntervalSince1970))
            if entry.versions.count > maxVersionsPerMessage {
                let removed = 1..<(entry.versions.count - maxVersionsPerMessage + 1)
                entry.versions.removeSubrange(removed)
                entry.contents.removeSubrange(removed)
                entry.dates.removeSubrange(removed)
            }
            entries[key] = entry
            persistLocked(key)
            let now = Date().timeIntervalSince1970
            var event: [String: Any] = ["kind": "edited", "account": key.account, "peer": key.peer,
                "id": key.id, "namespace": key.namespace, "text": text,
                "old": entry.versions[entry.versions.count - 2], "date": now]
            if key.peer > 0 { event["name"] = PeerInfoStore.cachedPeerInfo(forId: NSNumber(value: key.peer))?["name"] }
            archive.saveEvent(event,
                identifier: "edited:\(key.storageKey):\(UUID().uuidString)", date: now)
            TLParser.notifyEventLogChanged()
            return true
        }
    }

    @discardableResult
    func clear() -> Bool {
        queue.sync(flags: .barrier) {
            guard archive.clear() else { return false }
            loaded = true
            entries.removeAll()
            cacheOrder = MessageKeyOrder()
            dirty.removeAll()
            originalOrder.removeAll()
            persistGeneration &+= 1
            persistScheduled = false
            for key in [storageKey, "TGExtraEditHistoryByPeer", "TGExtraEditHistory", "TGExtraEditHistoryPeers"] {
                UserDefaults.standard.removeObject(forKey: key)
            }
            return true
        }
    }

    func discard(_ key: MessageKey) -> Bool {
        queue.sync(flags: .barrier) {
            guard entryLocked(for: key) != nil else { return false }
            entries.removeValue(forKey: key)
            cacheOrder.remove(key)
            originalOrder.removeAll { $0 == key }
            dirty.remove(key)
            archive.remove(key)
            return true
        }
    }

    func versions(for key: MessageKey) -> [String]? {
        queue.sync(flags: .barrier) {
            guard let versions = entryLocked(for: key)?.versions, versions.count > 1 else { return nil }
            return versions
        }
    }

    func details(for key: MessageKey) -> [[String: Any]]? {
        return queue.sync(flags: .barrier) {
            guard let entry = entryLocked(for: key), entry.versions.count > 1 else { return nil }
            return entry.contents.enumerated().map { index, content in
                let previous = index > 0 ? entry.contents[index - 1] : content
                let richFormattingChanged = index > 0 && entry.versions[index] == entry.versions[index - 1] &&
                    contentDiffers(previous, content, fields: ["rich"])
                var detail: [String: Any] = ["text": entry.versions[index], "content": content,
                        "mediaChanged": contentDiffers(previous, content, fields: ["mediaIdentity"]),
                        "formatChanged": contentDiffers(previous, content, fields: ["entities"]) || richFormattingChanged]
                if entry.dates[index] > 0 { detail["date"] = NSNumber(value: entry.dates[index]) }
                return detail
            }
        }
    }

#if TGEXTRA_TESTING
    var cachedEntryCount: Int { queue.sync { entries.count } }
#endif
}
