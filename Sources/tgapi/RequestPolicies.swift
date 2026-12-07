import Foundation
import tgapiC

extension TLParser {
    static let typingSettings = [
        "sendMessageTypingAction": "disableTypingStatus",
        "sendMessageRecordVideoAction": "disableRecordingVideoStatus",
        "sendMessageUploadVideoAction": "disableUploadingVideoStatus",
        "sendMessageRecordAudioAction": "disableRecordingVoiceStatus",
        "sendMessageUploadAudioAction": "disableUploadingVoiceStatus",
        "sendMessageUploadPhotoAction": "disableUploadingPhotoStatus",
        "sendMessageUploadDocumentAction": "disableUploadingFileStatus",
        "sendMessageGeoLocationAction": "disableChoosingLocationStatus",
        "sendMessageChooseContactAction": "disableChoosingContactStatus",
        "sendMessageGamePlayAction": "disablePlayingGameStatus",
        "sendMessageRecordRoundAction": "disableRecordingRoundVideoStatus",
        "sendMessageUploadRoundAction": "disableUploadingRoundVideoStatus",
        "speakingInGroupCallAction": "disableSpeakingInGroupCallStatus",
        "sendMessageHistoryImportAction": "reserverHistroyImport",
        "sendMessageChooseStickerAction": "disableChoosingStickerStatus",
        "sendMessageEmojiInteraction": "disableEmojiInteractionStatus",
        "sendMessageEmojiInteractionSeen": "disableEmojiAcknowledgementStatus",
    ]

    static func exceptionPeer(_ record: TLRecord) -> Bool {
        guard let peer = (record["peer"] ?? record["channel"]) as? TLRecord else { return false }
        let namespace: Int64
        let field: String
        switch peer.constructorName {
        case "inputPeerUser", "inputPeerUserFromMessage", "peerUser":
            namespace = 0; field = "userId"
        case "inputPeerChat", "peerChat":
            namespace = 1; field = "chatId"
        case "inputPeerChannel", "inputPeerChannelFromMessage", "inputChannel", "inputChannelFromMessage", "peerChannel":
            namespace = 2; field = "channelId"
        default: return false
        }
        guard let id = peer[field] as? Int64,
              let key = GhostExceptionPeerId.key(namespace: namespace, id: id) else { return false }
        return TGExtraIsGhostException(key)
    }

    @objc static func fakeResponseForPayload(_ payload: NSData) -> NSData? {
        guard let method = requestMethod(payload) else { return nil }
        let defaults = UserDefaults.standard
        let ghost = defaults.bool(forKey: "TGExtraGhostModeEnabled")
        let constructor: String
        switch method {
        case .accountUpdateStatus:
            guard ghost, defaults.bool(forKey: "disableOnlineStatus"), let record = request(payload),
                  let offline = record["offline"] as? TLRecord, offline.constructorName == "boolFalse" else { return nil }
            constructor = "boolTrue"
        case .messagesSetEncryptedTyping:
            guard ghost, defaults.bool(forKey: "disableTypingStatus"), request(payload) != nil else { return nil }
            constructor = "boolTrue"
        case .messagesSetTyping:
            guard ghost, let record = request(payload), !exceptionPeer(record),
                  let action = record["action"] as? TLRecord, let key = typingSettings[action.constructorName],
                  defaults.bool(forKey: key) else { return nil }
            constructor = "boolTrue"
        case .messagesReadHistory, .channelsReadHistory, .messagesReadDiscussion, .messagesReadEncryptedHistory:
            guard ghost, defaults.bool(forKey: "disableMessageReadReceipt") || defaults.bool(forKey: "TGExtraGhostReadOnReply"),
                  let record = request(payload), !exceptionPeer(record) else { return nil }
            constructor = method == .messagesReadHistory ? "affectedMessages" : "boolTrue"
        case .messagesReadMentions, .messagesReadReactions:
            let key = method == .messagesReadMentions ? "disableMentionReadReceipt" : "disableReactionReadReceipt"
            guard ghost, defaults.bool(forKey: key), let record = request(payload), !exceptionPeer(record) else { return nil }
            constructor = "affectedHistory"
        case .storiesReadStories:
            guard ghost, defaults.bool(forKey: "disableStoriesReadReceipt"),
                  let record = request(payload), !exceptionPeer(record) else { return nil }
            constructor = "vector"
        case .storiesIncrementViews:
            guard ghost, defaults.bool(forKey: "disableStoriesReadReceipt"),
                  let record = request(payload), !exceptionPeer(record) else { return nil }
            constructor = "boolTrue"
        case .messagesGetSponsoredMessages, .feedGetSponsoredMessages:
            guard defaults.bool(forKey: "disableAllAds"), request(payload) != nil else { return nil }
            constructor = "sponsoredMessagesEmpty"
        case .messagesSendScreenshotNotification:
            guard defaults.bool(forKey: "TGExtraDisableScreenshotNotification"), request(payload) != nil else { return nil }
            constructor = "updates"
        default: return nil
        }
        return emptyResponse(method: method, constructor: constructor)
    }

    @objc static func rewriteRequestPayload(_ payload: NSData) -> NSData? {
        switch requestMethod(payload) {
        case .messagesForward:
            guard UserDefaults.standard.bool(forKey: "TGExtraForwardDropAuthor"),
                  let record = request(payload), let flags = record["flags"] as? Int32,
                  flags & (1 << 11) == 0 else { return nil }
            record["flags"] = flags | (1 << 11)
            return record.serializedData().map { $0 as NSData }
        case .helpGetAppConfig: return rewriteAppConfigRequest(payload)
        case .messagesSendMedia, .messagesUploadMedia, .messagesSendMultiMedia: return rewriteVoiceUpload(payload)
        default: return nil
        }
    }
}
