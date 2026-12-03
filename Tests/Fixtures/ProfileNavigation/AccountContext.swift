import Display
import TelegramCore
import TelegramPresentationData
import SwiftSignalKit

// Match the host's public navigation signature, including its large mode enum.
public enum PeerInfoControllerMode {
    public enum PeerInfoMediaKind { case photoVideo, file }
    case generic
    case calls(messages: [EngineMessage])
    case group(sourceMessageId: EngineMessage.Id)
    case reaction(EngineMessage.Id)
    case forumTopic(thread: ChatReplyThreadMessage)
    case recommendedChannels, myProfile, gifts, upgradableGifts, myProfileGifts, groupsInCommon
    case monoforum(EnginePeer.Id)
    case storyAlbum(id: Int64)
    case giftCollection(id: Int64)
    case media(kind: PeerInfoMediaKind, messageIndex: EngineMessage.Index)
    case chatSideList
#if FUTURE_SETTINGS_PROFILE_MODE_LAYOUT
    case future(Int64, Int64, Int64, Int64, Int64, Int64)
#elseif FUTURE_SETTINGS_PROFILE_MODE_CASES
    case future(Int64)
#endif
}

public protocol AccountContext: AnyObject {
    var account: Account { get }
    var engine: TelegramEngine { get }
}

public protocol SharedAccountContext: AnyObject {
    func pushPeerInfoController(context: AccountContext,
        updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?,
        peer: EnginePeer, mode: PeerInfoControllerMode, avatarInitiallyExpanded: Bool,
        fromChat: Bool, requestsContext: PeerInvitationImportersContext?, source: ViewController?,
        push: @escaping (ViewController) -> Void)
}

public extension SharedAccountContext {
    func pushPeerInfoController(context: AccountContext,
        updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)? = nil,
        peer: EnginePeer, mode: PeerInfoControllerMode = .generic, avatarInitiallyExpanded: Bool = false,
        fromChat: Bool = false, source: ViewController? = nil, push: @escaping (ViewController) -> Void) {
        pushPeerInfoController(context: context, updatedPresentationData: updatedPresentationData,
            peer: peer, mode: mode, avatarInitiallyExpanded: avatarInitiallyExpanded,
            fromChat: fromChat, requestsContext: nil, source: source, push: push)
    }
}
