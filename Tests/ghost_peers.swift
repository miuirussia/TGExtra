import Foundation
import tgapiC
import TestSupport

// Invoke from the main test harness to exercise serialized requests through the
// actual host schema and the same fake-response entry point as MtProtoKit/Rust.
func testGhostExceptionPeers() {
    let settings = ["TGExtraGhostModeEnabled", "disableMessageReadReceipt", "disableTypingStatus", "disableStoriesReadReceipt"]
    let saved = settings.map { defaults.object(forKey: $0) }
    for key in settings { defaults.set(true, forKey: key) }
    defer {
        for (key, value) in zip(settings, saved) {
            if let value = value { defaults.set(value, forKey: key) }
            else { defaults.removeObject(forKey: key) }
        }
    }
    let raw: Int64 = 739421
    let channelId = -(1_000_000_000_000 + raw)
    let inputs: [(Api.InputPeer, Int64)] = [
        (.inputPeerUser(.init(userId: raw, accessHash: 1)), raw),
        (.inputPeerChat(.init(chatId: raw)), -raw),
        (.inputPeerChannel(.init(channelId: raw, accessHash: 1)), channelId),
        (.inputPeerChannelFromMessage(.init(peer: .inputPeerUser(.init(userId: 99, accessHash: 1)), msgId: 7, channelId: raw)), channelId)
    ]
    for (peer, key) in inputs {
        let payload = Api.functions.messages.readHistory(peer: peer, maxId: 8).1.makeData()
        check(TGExtraFakeResponseForPayload(payload) != nil, "Nonexception history reads remain hidden")
        TGExtraTestSetGhostException(key, true)
        check(TGExtraFakeResponseForPayload(payload) == nil, "Canonical user/group/channel history exceptions reach the server")
        for (_, other) in inputs where other != key {
            TGExtraTestSetGhostException(other, true)
            TGExtraTestSetGhostException(key, false)
            check(TGExtraFakeResponseForPayload(payload) != nil, "Same raw ID in another namespace cannot enable receipts")
            TGExtraTestSetGhostException(other, false)
            TGExtraTestSetGhostException(key, true)
        }
        TGExtraTestSetGhostException(key, false)
    }
    let channelInputs: [Api.InputChannel] = [
        .inputChannel(.init(channelId: raw, accessHash: 1)),
        .inputChannelFromMessage(.init(peer: .inputPeerUser(.init(userId: 99, accessHash: 1)), msgId: 7, channelId: raw))
    ]
    for channel in channelInputs {
        let payload = Api.functions.channels.readHistory(channel: channel, maxId: 8).1.makeData()
        check(TGExtraFakeResponseForPayload(payload) != nil, "Channel read request is initially hidden")
        TGExtraTestSetGhostException(channelId, true)
        check(TGExtraFakeResponseForPayload(payload) == nil, "InputChannel and InputChannelFromMessage honor the channel exception")
        TGExtraTestSetGhostException(channelId, false)
    }
}
