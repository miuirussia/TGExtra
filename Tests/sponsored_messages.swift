import Foundation
import TestSupport
import tgapiC

func testSponsoredMessageRequests() {
    let original = HostSchema.shared!
    let savedSchema = HostSchema.testSchema
    let savedSetting = defaults.object(forKey: "disableAllAds")
    defer {
        HostSchema.testSchema = savedSchema
        defaults.set(savedSetting, forKey: "disableAllAds")
    }
    func packet(_ method: TLMethodID, flags: Int32) -> NSData {
        let record = TLRecord(function: method)
        record["flags"] = flags
        if method == .messagesGetSponsoredMessages {
            record["peer"] = Api.InputPeer.inputPeerChannel(.init(channelId: 77, accessHash: 1)).record
        }
        return record.serializedData()! as NSData
    }
    func fake(_ payload: NSData) -> NSData? {
        TGExtraFakeResponseForPayload(payload as Data) as NSData?
    }
    let empty = TLRecord(type: "messages.SponsoredMessages", constructor: "sponsoredMessagesEmpty").serializedData()! as NSData
    let channel = packet(.messagesGetSponsoredMessages, flags: 0)
    defaults.set(false, forKey: "disableAllAds")
    check(fake(channel) == nil, "Disabled ad blocking preserves channel ads")
    defaults.set(true, forKey: "disableAllAds")
    check(fake(channel) == empty, "Existing channel ad blocking still returns an empty answer")
    check(TLMethodID.feedGetSponsoredMessages.id == nil, "Older clients have no News ad method")

    // Extend the original IPA table with layer 236's feed request: flags only,
    // returning messages.SponsoredMessages. Production still uses the host table.
    let blob = try! Data(contentsOf: URL(fileURLWithPath: ProcessInfo.processInfo.environment["TGEXTRA_TL_SCHEMA"]!))
    let image = decompressGzip((blob as NSData).bytes, blob.count)!
    func u32(_ data: Data, _ at: Int) -> Int {
        data.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: UInt32.self))) }
    }
    func put32(_ data: inout Data, _ at: Int, _ value: Int) {
        var value = UInt32(value).littleEndian
        withUnsafeBytes(of: &value) { data.replaceSubrange(at..<at + 4, with: $0) }
    }
    func schema(id: UInt32, response: TLMethodID = .messagesGetSponsoredMessages) -> HostSchema {
        var updated = image
        let poolOffset = u32(image, 40), poolLength = u32(image, 44)
        let pool = image.subdata(in: poolOffset..<poolOffset + poolLength)
        put32(&updated, 40, updated.count)
        updated.append(pool)
        let name = Data((TLMethodID.feedGetSponsoredMessages.rawValue + "\0").utf8)
        updated.append(name)
        put32(&updated, 44, poolLength + name.count)
        let offset = u32(image, 64), count = u32(image, 28)
        var rows = image.subdata(in: offset..<offset + count * 28)
        func row(_ method: TLMethodID) -> Int {
            (0..<count).first { u32(rows, $0 * 28 + 4) == Int(UInt32(bitPattern: original.functions[method.rawValue]!.signature)) }! * 28
        }
        var feed = rows.subdata(in: row(.messagesGetSponsoredMessages)..<row(.messagesGetSponsoredMessages) + 28)
        put32(&feed, 0, poolLength)
        put32(&feed, 4, Int(id))
        feed[12] = 1; feed[13] = 0 // Only the flags field, no peer or msg_id.
        put32(&feed, 16, u32(rows, row(response) + 16))
        rows.append(feed)
        put32(&updated, 64, updated.count)
        updated.append(rows)
        put32(&updated, 28, count + 1)
        put32(&updated, 16, updated.count)
        return HostSchema(image: updated)!
    }
    let wireId: UInt32 = 0x87af16d4
    let missing = Buffer()
    missing.appendInt32(Int32(bitPattern: wireId)); missing.appendInt32(1)
    check(fake(missing.makeData() as NSData) == nil, "Older clients cannot match an absent News method by numeric ID")
    for id in [wireId, wireId &+ 1] {
        HostSchema.testSchema = schema(id: id)
        check(TLMethodID.feedGetSponsoredMessages.id == Int32(bitPattern: id), "News method IDs follow the host schema")
        for flags: Int32 in [0, 1] { // Added and For you.
            let request = packet(.feedGetSponsoredMessages, flags: flags)
            defaults.set(false, forKey: "disableAllAds")
            check(fake(request) == nil, "Both News feeds retain ads with blocking disabled")
            let allowed = TGExtraTestRustReadContentsRequest(request as Data, testAccount, empty as Data) as! [String: NSData]
            check(allowed["payload"] == request, "The Rust engine sends the original News request while blocking is disabled")
            defaults.set(true, forKey: "disableAllAds")
            check(fake(request) == empty, "Both News feeds receive sponsoredMessagesEmpty with blocking enabled")
            let blocked = TGExtraTestRustReadContentsRequest(request as Data, testAccount, serialized(Api.Bool.boolTrue) as Data) as! [String: NSData]
            check(blocked["payload"] == TLParser.privacyReplacementRequest() && blocked["response"] == empty,
                  "The Rust engine replaces News ad requests and delivers the empty sponsored answer")
            for length in 0..<request.length {
                check(fake((request as Data).prefix(length) as NSData) == nil, "Truncated News requests pass through")
            }
            check(fake(((request as Data) + Data(repeating: 0, count: 4)) as NSData) == nil,
                  "Unknown News request trailers pass through")
        }
        check(fake(channel) == empty, "Adding News support preserves channel ad blocking")
    }
    HostSchema.testSchema = schema(id: wireId, response: .accountUpdateStatus)
    check(fake(packet(.feedGetSponsoredMessages, flags: 1)) == nil,
          "A changed News response type cannot receive an incompatible sponsored answer")
    print("PASS sponsored messages: channels, both News feeds, off/on, older and newer host schemas, changed IDs and malformed requests")
}
