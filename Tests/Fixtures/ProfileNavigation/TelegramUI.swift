import Foundation
import Display
import AccountContext
import TelegramCore
import TelegramPresentationData
import SwiftSignalKit
import Postbox

public final class AccountContextImpl: AccountContext {
    public let sharedContextImpl: SharedAccountContextImpl
    public let account: Account
    public let engine: TelegramEngine
    public init(postbox: Postbox, shared: SharedAccountContextImpl) {
        sharedContextImpl = shared
        account = Account(postbox: postbox)
        engine = TelegramEngine(account: account)
    }
}

public final class SharedAccountContextImpl: SharedAccountContext {
    public var opened: [(Account, Int64)] = []
    public var pendingPush: (() -> Void)?
    public init() {}
    public func pushPeerInfoController(context: AccountContext,
        updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?,
        peer: EnginePeer, mode: PeerInfoControllerMode, avatarInitiallyExpanded: Bool,
        fromChat: Bool, requestsContext: PeerInvitationImportersContext?, source: ViewController?,
        push: @escaping (ViewController) -> Void) {
        precondition(Thread.isMainThread)
        guard case .generic = mode else { preconditionFailure("Open a regular profile") }
        precondition(updatedPresentationData == nil && !avatarInitiallyExpanded && !fromChat)
        precondition(requestsContext == nil && source != nil)
        opened.append((context.account, peer.id))
        // Profile V2 can load its data before calling push, after this method returns.
        pendingPush = { push(ViewController()) }
    }
}
