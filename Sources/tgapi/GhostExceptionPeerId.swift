import Foundation

enum GhostExceptionPeerId {
    static let channelOffset: Int64 = 1_000_000_000_000

    static func key(namespace: Int64, id: Int64) -> Int64? {
        guard id > 0 else { return nil }
        switch namespace {
        case 0: return id // Preserve existing user exception IDs.
        case 1:
            // Reserve the channel range; an oversized chat ID must never alias it.
            guard id < channelOffset else { return nil }
            return -id
        case 2:
            guard id <= Int64.max - channelOffset else { return nil }
            return -(channelOffset + id)
        default: return nil // Secret/local peers are not profile exceptions.
        }
    }

    static func displayedKey(in wrapped: Any, depth: Int = 0) -> Int64? {
        guard depth < 6 else { return nil }
        let peer = HostValueReader.unwrapOptional(wrapped)
        let peerId = HostValueReader.storedField("namespace", in: peer) != nil
            ? peer : HostValueReader.storedField("id", in: peer) ?? peer
        if let ns = HostValueReader.storedField("namespace", in: peerId),
           let namespace = HostValueReader.rawNumber(ns),
           let value = HostValueReader.storedField("id", in: peerId),
           let id = HostValueReader.rawNumber(value) {
            return key(namespace: namespace, id: id)
        }
        let mirror = Mirror(reflecting: peer)
        guard mirror.displayStyle == .enum else { return nil }
        return mirror.children.lazy.compactMap { displayedKey(in: $0.value, depth: depth + 1) }.first
    }
}
