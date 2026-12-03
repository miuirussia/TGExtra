import Foundation
import tgapiC

@objc(TGExtraProfileNavigation)
final class ProfileNavigation: NSObject {
    private static let accessHashesKey = "TGExtraProfileAccessHashesByAccount"
    private static let accessHashesLock = NSLock()

    @objc(rememberProfileForPeerId:fromNode:)
    static func rememberProfile(peerId: NSNumber, fromNode node: Any) {
        guard let context = HostValueReader.storedField("context", in: node) else { return }
        let data = HostValueReader.storedField("data", in: node)
        guard let peer = HostValueReader.storedField("peer", in: node)
                ?? data.flatMap({ HostValueReader.storedField("peer", in: $0) }) else { return }
        rememberAccessHash(peerId: peerId.int64Value, peer: peer, context: context)
    }

    private static func rememberAccessHash(peerId: Int64, peer: Any, context: Any) {
        var user = HostValueReader.unwrapOptional(peer)
        if String(reflecting: type(of: user)) == "TelegramCore.EnginePeer" {
            guard let payload = Mirror(reflecting: user).children.first,
                  payload.label == "user" else { return }
            user = payload.value
        }
        guard peerId > 0,
              String(reflecting: type(of: user)) == "TelegramCore.TelegramUser",
              let id = HostValueReader.storedField("id", in: user),
              let namespace = HostValueReader.storedField("namespace", in: id),
              HostValueReader.rawNumber(namespace) == 0,
              let value = HostValueReader.storedField("id", in: id),
              HostValueReader.rawNumber(value) == peerId,
              let hash = HostValueReader.storedField("accessHash", in: user),
              let payload = Mirror(reflecting: HostValueReader.unwrapOptional(hash)).children.first,
              payload.label == "personal", let hashValue = payload.value as? Int64, hashValue != 0,
              let account = HostAccountReader.account(in: context) else { return }
        rememberAccessHash(peerId: peerId, accessHash: hashValue, account: account)
    }

    static func rememberAccessHash(peerId: Int64, accessHash: Int64, account: String) {
        guard peerId > 0, accessHash != 0 else { return }
        accessHashesLock.lock()
        defer { accessHashesLock.unlock() }
        var accounts = UserDefaults.standard.dictionary(forKey: accessHashesKey) ?? [:]
        var hashes = accounts[account] as? [String: NSNumber] ?? [:]
        let key = String(peerId)
        guard hashes[key]?.int64Value != accessHash else { return }
        hashes[key] = NSNumber(value: accessHash)
        accounts[account] = hashes
        UserDefaults.standard.set(accounts, forKey: accessHashesKey)
        TGExtraLogProfileState(peerId, "access hash saved account=\(account)")
    }

    private static func accessHash(peerId: Int64, context: Any) -> Int64 {
        guard let account = HostAccountReader.account(in: context) else { return 0 }
        accessHashesLock.lock()
        defer { accessHashesLock.unlock() }
        let accounts = UserDefaults.standard.dictionary(forKey: accessHashesKey)
        let hashes = accounts?[account] as? [String: NSNumber]
        return hashes?[String(peerId)]?.int64Value ?? 0
    }

    @objc(loadProfileForPeerId:fromNode:completion:)
    static func loadProfile(peerId: NSNumber, fromNode node: Any,
                            completion: @escaping ((() -> Bool)?) -> Void) {
        // Use the settings screen's account and native profile action, never a
        // shared context that may have been captured from another account.
        func reject(_ reason: String) {
            TGExtraLogProfileFailure(peerId.int64Value, reason)
            completion(nil)
        }
        guard peerId.int64Value > 0 else {
            reject("invalid user ID")
            return
        }
        guard TGExtraProfileLookupAvailable() else {
            reject("native lookup exports unavailable")
            return
        }
        let context: Any
        let samplePeer: Any
        let openProfile: (UnsafeRawPointer) -> Bool
        if String(reflecting: type(of: node)).hasSuffix(".SettingsScreenComponent.View") {
            guard let core = HostValueReader.storedField("core", in: node),
                  let wrappedContext = HostValueReader.storedField("context", in: core),
                  let peer = HostValueReader.storedField("peer", in: core) else {
                reject("source Settings V2 data unavailable")
                return
            }
            context = HostValueReader.unwrapOptional(wrappedContext)
            samplePeer = peer
            guard String(reflecting: type(of: context)) == "TelegramUI.AccountContextImpl",
                  let shared = HostValueReader.storedField("sharedContextImpl", in: context),
                  String(reflecting: type(of: shared)) == "TelegramUI.SharedAccountContextImpl",
                  settingsNavigationAvailable(context: context) else {
                reject("native Settings V2 profile navigation unavailable or incompatible")
                return
            }
            guard let source = sourceController(for: node), let navigation = navigationController(for: node) else {
                reject("source navigation controller unavailable")
                return
            }
            openProfile = { peer in
                guard settingsSourceIsCurrent(node, context: context, source: source, navigation: navigation) else {
                    TGExtraLogProfileFailure(peerId.int64Value, "source Settings V2 account or navigation changed")
                    return false
                }
                let request = ProfilePushRequest { controller in
                    guard settingsSourceIsCurrent(node, context: context, source: source, navigation: navigation) else { return }
                    TGExtraPushProfileController(Unmanaged.passUnretained(source).toOpaque(),
                        Unmanaged.passUnretained(controller).toOpaque())
                }
                withExtendedLifetime((context, shared, node, request)) {
                    TGExtraOpenSettingsProfile(Unmanaged.passUnretained(context as AnyObject).toOpaque(),
                        unsafeBitCast(type(of: context), to: UnsafeRawPointer.self),
                        Unmanaged.passUnretained(shared as AnyObject).toOpaque(),
                        Unmanaged.passUnretained(source).toOpaque(), peer,
                        Unmanaged.passUnretained(request).toOpaque())
                }
                // The native host may push asynchronously after loading Profile V2.
                return true
            }
        } else {
            guard let interaction = HostValueReader.storedField("_interaction", in: node),
                  let action = HostValueReader.storedField("openPeerInfo", in: interaction) else {
                reject("native profile action missing")
                return
            }
            let signature = String(reflecting: type(of: action))
            guard signature == "(TelegramCore.EnginePeer, Swift.Bool) -> ()" else {
                reject("unsupported native profile action signature: \(signature)")
                return
            }
            guard let data = HostValueReader.storedField("data", in: node),
                  let peer = HostValueReader.storedField("peer", in: data) else {
                reject("source peer data unavailable")
                return
            }
            guard let sourceContext = HostValueReader.storedField("context", in: node) else {
                reject("source account Postbox unavailable or incompatible")
                return
            }
            context = sourceContext
            samplePeer = peer
            guard let navigation = navigationController(for: node) else {
                reject("source navigation controller unavailable")
                return
            }
            let open = nativeActionWords(action)
            openProfile = { peer in
                guard let previous = (navigation.value(forKey: "viewControllers") as? [NSObject])?.last else {
                    TGExtraLogProfileFailure(peerId.int64Value, "navigation stack unavailable")
                    return false
                }
                withExtendedLifetime((node, action)) {
                    TGExtraInvokeProfileAction(open.function, open.context, peer)
                }
                let current = (navigation.value(forKey: "viewControllers") as? [NSObject])?.last
                let opened = current != nil && current !== previous
                if !opened {
                    TGExtraLogProfileFailure(peerId.int64Value, "native profile action did not open a controller")
                }
                return opened
            }
        }
        guard let account = HostValueReader.storedField("account", in: context),
              let postbox = HostValueReader.storedField("postbox", in: account),
              String(reflecting: type(of: postbox)) == "Postbox.Postbox" else {
            reject("source account Postbox unavailable or incompatible")
            return
        }
        let sample = HostValueReader.unwrapOptional(samplePeer)
        let peerType = type(of: sample)
        guard String(reflecting: peerType) == "TelegramCore.EnginePeer", compatiblePeerId(in: sample) else {
            reject("unsupported native peer or PeerId layout")
            return
        }
        let forceServerLookup = UserDefaults.standard.bool(forKey: "TGExtraForceProfileServerLookup")

        func load<Peer>(_: Peer.Type) {
            // EnginePeer is a one-word native enum. The host initializer below
            // constructs it, and its real value witnesses manage its lifetime.
            guard MemoryLayout<Peer>.size == MemoryLayout<UInt>.size else {
                reject("unsupported native EnginePeer size: \(MemoryLayout<Peer>.size)")
                return
            }
            func refresh(localState: String) {
                let accountName = HostAccountReader.account(in: context) ?? "unknown"
                let hasHash = accessHash(peerId: peerId.int64Value, context: context) != 0
                TGExtraLogProfileState(peerId.int64Value,
                    "lookup account=\(accountName) local=\(localState) accessHash=\(hasHash ? "saved" : "missing")")
                refreshProfile(peerId: peerId.int64Value, context: context) { failure in
                    if let failure = failure {
                        reject("\(failure); account=\(accountName) accessHash=\(hasHash ? "saved" : "missing")")
                    } else {
                        TGExtraLogProfileState(peerId.int64Value, "server lookup by ID succeeded")
                        lookup(refreshIfMissing: false)
                    }
                }
            }
            func lookup(refreshIfMissing: Bool) {
                let request = ProfileLookupRequest { transaction in
                    let result = UnsafeMutablePointer<Peer>.allocate(capacity: 1)
                    guard TGExtraCopyProfilePeer(transaction, peerId.int64Value, result) else {
                        result.deallocate()
                        DispatchQueue.main.async {
                            guard refreshIfMissing else {
                                reject("user not found in source account after server lookup by ID")
                                return
                            }
                            refresh(localState: "missing")
                        }
                        return
                    }
                    let peer = result.move()
                    result.deallocate()
                    DispatchQueue.main.async {
                        rememberAccessHash(peerId: peerId.int64Value, peer: peer, context: context)
                        if forceServerLookup && refreshIfMissing {
                            refresh(localState: "bypassed")
                            return
                        }
                        completion {
                            withUnsafePointer(to: peer) { openProfile($0) }
                        }
                    }
                }
                withExtendedLifetime((postbox, request)) {
                    TGExtraRunProfileLookup(Unmanaged.passUnretained(postbox as AnyObject).toOpaque(),
                        Unmanaged.passUnretained(request).toOpaque(),
                        unsafeBitCast(Void.self, to: UnsafeRawPointer.self))
                }
            }
            lookup(refreshIfMissing: true)
        }
        _openExistential(peerType, do: load)
    }

    private static func refreshProfile(peerId: Int64, context: Any,
                                       completion: @escaping (String?) -> Void) {
        guard TGExtraProfileRefreshAvailable(),
              let engine = HostValueReader.storedField("engine", in: context),
              String(reflecting: type(of: engine)) == "TelegramCore.TelegramEngine" else {
            completion("user not found in source account; native server lookup by ID unavailable")
            return
        }
        guard let referenceType = _typeByName("12TelegramCore13PeerReferenceO") else {
            completion("native PeerReference metadata unavailable")
            return
        }
        func referenceLayout<Value>(_: Value.Type) -> Bool {
            MemoryLayout<Value>.size == 17 && MemoryLayout<Value>.alignment == 8
        }
        guard _openExistential(referenceType, do: referenceLayout) else {
            completion("unsupported native PeerReference layout")
            return
        }
        let request = ProfileRefreshRequest(completion: completion)
        withExtendedLifetime((engine, request)) {
            request.token = TGExtraRefreshProfilePeer(Unmanaged.passUnretained(engine as AnyObject).toOpaque(),
                peerId, accessHash(peerId: peerId, context: context),
                Unmanaged.passUnretained(request).toOpaque())
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak request] in
            request?.finish("server lookup by ID timed out")
        }
    }

    private static func compatiblePeerId(in peer: Any) -> Bool {
        guard let payload = Mirror(reflecting: peer).children.first?.value,
              let id = HostValueReader.storedField("id", in: payload),
              String(reflecting: type(of: id)) == "Postbox.PeerId" else { return false }
        let fields = Array(Mirror(reflecting: id).children)
        guard fields.map({ $0.label ?? "" }) == ["namespace", "id"] else { return false }
        // The native getPeer call lowers this struct to UInt32 and Int64.
        // Reject a future reordered or widened ID before entering that ABI.
        func nativeSize<Value>(_ value: Value) -> Int { MemoryLayout<Value>.size }
        let idSize = _openExistential(id, do: nativeSize)
        let namespaceSize = _openExistential(fields[0].value, do: nativeSize)
        let valueSize = _openExistential(fields[1].value, do: nativeSize)
        return idSize == 16 && namespaceSize == 4 && valueSize == 8
    }

    private static func sourceController(for node: Any) -> NSObject? {
        guard let value = HostValueReader.storedField("controller", in: node) else { return nil }
        return HostValueReader.unwrapOptional(value) as? NSObject
    }

    private static func navigationController(for node: Any) -> NSObject? {
        guard let controller = sourceController(for: node),
              controller.responds(to: NSSelectorFromString("navigationController")),
              let navigation = controller.value(forKey: "navigationController") as? NSObject,
              navigation.responds(to: NSSelectorFromString("viewControllers")) else { return nil }
        return navigation
    }

    private static func settingsNavigationAvailable(context: Any) -> Bool {
        guard let mode = _typeByName("14AccountContext22PeerInfoControllerModeO") else { return false }
        func compatible<Mode>(_: Mode.Type) -> Bool {
            MemoryLayout<Mode>.size == 37 && MemoryLayout<Mode>.alignment == 8
        }
        return _openExistential(mode, do: compatible) && TGExtraSettingsProfileNavigationAvailable(
            unsafeBitCast(type(of: context), to: UnsafeRawPointer.self))
    }

    private static func settingsSourceIsCurrent(_ node: Any, context: Any, source: NSObject, navigation: NSObject) -> Bool {
        guard let core = HostValueReader.storedField("core", in: node),
              let current = HostValueReader.storedField("context", in: core) else { return false }
        return HostValueReader.unwrapOptional(current) as AnyObject === context as AnyObject &&
            sourceController(for: node) === source && navigationController(for: node) === navigation
    }

    private struct NativeActionWords {
        let function: UnsafeRawPointer
        let context: UnsafeRawPointer?
    }

    private static func nativeActionWords(_ action: Any) -> NativeActionWords {
        // Invoke the concrete host closure ABI. Casting to a generic function
        // would change the enum argument from a register to an indirect value.
        // A thick function occupies two words in Any's inline value buffer.
        return withUnsafeBytes(of: action) {
            NativeActionWords(function: $0.load(as: UnsafeRawPointer.self),
                context: $0.load(fromByteOffset: MemoryLayout<UInt>.size, as: UnsafeRawPointer?.self))
        }
    }
}

private final class ProfileLookupRequest {
    let body: (UnsafeMutableRawPointer) -> Void
    init(body: @escaping (UnsafeMutableRawPointer) -> Void) { self.body = body }
}

private final class ProfileRefreshRequest {
    var token: UnsafeMutableRawPointer?
    private var completion: ((String?) -> Void)?

    init(completion: @escaping (String?) -> Void) { self.completion = completion }

    func finish(_ failure: String?) {
        guard let completion = completion else { return }
        self.completion = nil
        if let token = token {
            self.token = nil
            TGExtraDisposeProfileRefresh(token)
        }
        completion(failure)
    }
}

@_cdecl("TGExtraProfileRefreshFinished")
func profileRefreshFinished(_ context: UnsafeMutableRawPointer, _ success: Bool) {
    let request = Unmanaged<ProfileRefreshRequest>.fromOpaque(context).takeUnretainedValue()
    DispatchQueue.main.async {
        request.finish(success ? nil : "server lookup by ID failed; user inaccessible or access hash required")
    }
}

@_cdecl("TGExtraProfileLookupBody")
func profileLookupBody(_ context: UnsafeMutableRawPointer, _ transaction: UnsafeMutableRawPointer) {
    Unmanaged<ProfileLookupRequest>.fromOpaque(context).takeUnretainedValue().body(transaction)
}

private final class ProfilePushRequest {
    let push: (NSObject) -> Void
    init(push: @escaping (NSObject) -> Void) { self.push = push }
}

@_cdecl("TGExtraSettingsProfilePush")
func settingsProfilePush(_ request: UnsafeMutableRawPointer, _ controller: UnsafeMutableRawPointer) {
    Unmanaged<ProfilePushRequest>.fromOpaque(request).takeUnretainedValue().push(
        Unmanaged<NSObject>.fromOpaque(controller).takeUnretainedValue())
}
