import Foundation
import ObjectiveC

#if TGEXTRA_TESTING
private func filteredLayoutSupported() -> Bool { false }
#else
@_silgen_name("TGExtraFilteredMessageLayoutSupported")
private func filteredLayoutSupported() -> Bool
#endif
@_silgen_name("TGExtraFilteredLayoutEntry")
private func filteredLayoutEntry() -> UnsafeRawPointer
@_silgen_name("TGExtraReleaseFilteredLayout")
private func releaseFilteredLayout(_ context: UnsafeRawPointer?)
@_silgen_name("TGExtraCallFilteredLayout")
private func callFilteredLayout(_ code: UnsafeRawPointer, _ context: UnsafeRawPointer?, _ result: UnsafeMutableRawPointer,
                                _ item: UnsafeRawPointer, _ params: UnsafeRawPointer, _ top: UInt32, _ bottom: UInt32, _ header: UInt64)
@_silgen_name("TGExtraRequestFilteredMessageUpdate")
private func requestFilteredUpdate(_ code: UnsafeRawPointer, _ context: UnsafeRawPointer?,
                                   _ peerNamespace: UInt32, _ peer: Int64, _ namespace: Int32, _ id: Int32)

private protocol FilteredMessageOptional {
    static var isReference: Bool { get }
}
extension Optional: FilteredMessageOptional {
    fileprivate static var isReference: Bool { Wrapped.self is AnyObject.Type }
}

private final class FilteredMessageBinding: NSObject {
    let key: String
    let expanded: Bool
    let requestUpdate: () -> Void
    private let lock = NSLock()
    private var height = 0.0
    init(key: String, expanded: Bool, requestUpdate: @escaping () -> Void) {
        self.key = key
        self.expanded = expanded
        self.requestUpdate = requestUpdate
    }
    var originalHeight: Double {
        get { lock.lock(); defer { lock.unlock() }; return height }
        set { lock.lock(); height = newValue; lock.unlock() }
    }
}

private final class FilteredLayoutContext {
    let code: UnsafeRawPointer
    let context: UnsafeRawPointer?
    let binding: FilteredMessageBinding
    init(code: UnsafeRawPointer, context: UnsafeRawPointer?, binding: FilteredMessageBinding) {
        self.code = code
        self.context = context
        self.binding = binding
    }
    deinit { releaseFilteredLayout(context) }
}

@objc(TGExtraFilteredMessages)
final class FilteredMessages: NSObject {
    private static var bindingKey: UInt8 = 0
    private static let lock = NSLock()
    private static var expandedMessages = Set<String>()
    static let preference = "TGExtraCollapseFilteredMessages"
    static let controlHeight = 44.0

    @objc static func isSupported() -> Bool { filteredLayoutSupported() }

    private static func field(_ name: String, _ value: Any) -> Any? {
        guard let stored = HostValueReader.storedField(name, in: value) else { return nil }
        let unwrapped = HostValueReader.unwrapOptional(stored)
        if Mirror(reflecting: unwrapped).displayStyle == .optional { return nil }
        return unwrapped
    }

    // Validate the reviewed MessageId / Bool / Optional<class> function shape.
    // Read the stored thick closure without reabstracting its foreign signature.
    private static func updateAction(item: Any, message: Any) -> (() -> Void)? {
        guard let interaction = field("controllerInteraction", item),
              let function = field("requestMessageUpdate", interaction),
              let messageId = field("id", message),
              let peerId = field("peerId", messageId),
              let nsField = field("namespace", peerId), let rawPeerNS = HostValueReader.rawNumber(nsField),
              let peerNS = UInt32(exactly: rawPeerNS),
              let idField = field("id", peerId), let peer = HostValueReader.rawNumber(idField),
              let messageNS = field("namespace", messageId) as? Int32,
              let id = field("id", messageId) as? Int32 else { return nil }
        let metadata = unsafeBitCast(type(of: function), to: UnsafePointer<UInt>.self)
        guard metadata[0] == 0x302, metadata[1] == 0x4000003 || metadata[1] == 3 else { return nil }
        let optionalType = unsafeBitCast(metadata[5] & ~UInt(1), to: Any.Type.self)
        func validMessageId<T>(_ value: T) -> Bool {
            MemoryLayout<T>.size == 24 && MemoryLayout<T>.alignment == 8
        }
        guard let optional = optionalType as? FilteredMessageOptional.Type, optional.isReference,
              _openExistential(messageId, do: validMessageId),
              unsafeBitCast(metadata[2], to: Any.Type.self) == Void.self,
              unsafeBitCast(metadata[3] & ~UInt(1), to: Any.Type.self) == type(of: messageId),
              unsafeBitCast(metadata[4] & ~UInt(1), to: Any.Type.self) == Bool.self else { return nil }
        func readPair<T>(_ value: T) -> (UnsafeRawPointer, UnsafeRawPointer?)? {
            guard MemoryLayout<T>.size == 16 else { return nil }
            return withUnsafeBytes(of: value) { $0.load(as: (UnsafeRawPointer, UnsafeRawPointer?).self) }
        }
        guard let pair = _openExistential(function, do: readPair) else { return nil }
        return {
            withExtendedLifetime(function) { requestFilteredUpdate(pair.0, pair.1, peerNS, peer, messageNS, id) }
        }
    }

    private static func messageKey(item: Any, message: RenderedMessageReader.RenderedMessage) -> String? {
        guard let account = HostAccountReader.account(in: item) else { return nil }
        return "\(account):\(message.peer):\(message.namespace):\(message.id)"
    }

    @objc(matchesNode:messageKey:) static func matches(node: AnyObject, messageKey key: String) -> Bool {
        guard let keyword = field("matchedFilterKeyword", node) as? String, !keyword.isEmpty,
              let item = field("item", node),
              let message = RenderedMessageReader.renderedMessages(from: item).first else { return false }
        return messageKey(item: item, message: message) == key
    }

    private static func makeBinding(node: AnyObject) -> FilteredMessageBinding? {
        guard filteredLayoutSupported(), UserDefaults.standard.bool(forKey: preference),
              let keyword = field("matchedFilterKeyword", node) as? String, !keyword.isEmpty,
              let item = field("item", node),
              let message = RenderedMessageReader.renderedMessages(from: item).first,
              let key = messageKey(item: item, message: message),
              let update = updateAction(item: item, message: message.value) else { return nil }
        lock.lock()
        let expanded = expandedMessages.contains(key)
        lock.unlock()
        return FilteredMessageBinding(key: key, expanded: expanded, requestUpdate: update)
    }

    @objc(stateFromNode:) static func state(from node: AnyObject) -> [String: Any]? {
        guard let binding = objc_getAssociatedObject(node, &bindingKey) as? FilteredMessageBinding else { return nil }
        return ["key": binding.key, "expanded": binding.expanded, "height": binding.originalHeight]
    }

    @objc(toggleNode:) static func toggle(node: AnyObject) -> Bool {
        guard Thread.isMainThread, UserDefaults.standard.bool(forKey: preference),
              let binding = objc_getAssociatedObject(node, &bindingKey) as? FilteredMessageBinding,
              let current = makeBinding(node: node), current.key == binding.key else { return false }
        lock.lock()
        if binding.expanded { expandedMessages.remove(binding.key) }
        else { expandedMessages.insert(binding.key) }
        lock.unlock()
        binding.requestUpdate()
        return true
    }

    static func wrap(code: UnsafeRawPointer, context: UnsafeRawPointer?, node: AnyObject,
                     output: UnsafeMutableRawPointer) {
        let binding = makeBinding(node: node)
        objc_setAssociatedObject(node, &bindingKey, binding, .OBJC_ASSOCIATION_RETAIN)
        guard let binding else {
            output.storeBytes(of: (code, context), as: (UnsafeRawPointer, UnsafeRawPointer?).self)
            return
        }
        let wrapper = FilteredLayoutContext(code: code, context: context, binding: binding)
        let pair = (filteredLayoutEntry(), UnsafeRawPointer(Unmanaged.passRetained(wrapper).toOpaque()))
        output.storeBytes(of: pair, as: (UnsafeRawPointer, UnsafeRawPointer?).self)
    }
}

@_cdecl("TGExtraInvokeFilteredMessageLayout")
public func invokeFilteredMessageLayout(_ context: UnsafeRawPointer, _ result: UnsafeMutableRawPointer,
                                  _ item: UnsafeRawPointer, _ params: UnsafeRawPointer,
                                  _ top: UInt32, _ bottom: UInt32, _ header: UInt64) {
    let wrapper = Unmanaged<FilteredLayoutContext>.fromOpaque(context).takeUnretainedValue()
    callFilteredLayout(wrapper.code, wrapper.context, result, item, params, top, bottom, header)
    // The reviewed indirect result contains CGSize, UIEdgeInsets and the
    // original apply closure. Leave that closure's ownership and ABI untouched.
    let height = result.load(fromByteOffset: 8, as: Double.self)
    wrapper.binding.originalHeight = height
    result.storeBytes(of: wrapper.binding.expanded ? height + FilteredMessages.controlHeight : FilteredMessages.controlHeight,
                      toByteOffset: 8, as: Double.self)
}

@_cdecl("TGExtraWrapFilteredMessageLayout")
public func wrapFilteredMessageLayout(_ code: UnsafeRawPointer, _ context: UnsafeRawPointer?,
                              _ node: UnsafeRawPointer, _ output: UnsafeMutableRawPointer) {
    FilteredMessages.wrap(code: code, context: context,
                          node: Unmanaged<AnyObject>.fromOpaque(node).takeUnretainedValue(), output: output)
}
