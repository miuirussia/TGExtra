import Foundation

extension TLCodec {
    // Same wire-only path as scan, with full peer records retained before message policies run.
    private static let peerVector: Int32 = 481674261
    static func scanWithPeers(_ reader: BufferReader, descriptor: TLConstructor, depth: Int = 0) -> Bool {
        guard depth < 128, let schema = HostSchema.shared, descriptor.typeIndex < schema.types.count else { return false }
        if !descriptor.canScan || ["User", "Chat"].contains(schema.types[descriptor.typeIndex]) || descriptor.name == "updateUserName" {
            return parse(reader, descriptor: descriptor, depth: depth) != nil
        }
        var flags0: Int32?, flags1: Int32?
        var flags0Start = 0, flags1Start = 0
        var restricted: TLRecord?
        for (index, field) in descriptor.fields.enumerated() {
            if field.flagsIndex >= 0 {
                guard let flags = field.flagsIndex == 0 ? flags0 : flags1 else { return false }
                if flags & (Int32(1) << field.flagBit) == 0 { continue }
            }
            let start = Int(reader.offset)
            if descriptor.restrictionIndex == index {
                guard let value = read(field, reader: reader, depth: depth + 1) else { return false }
                let record = TLRecord(descriptor: descriptor, type: schema.types[descriptor.typeIndex])
                let flagsName = descriptor.fields[field.flagsIndex].name
                record[flagsName] = field.flagsIndex == 0 ? flags0 : flags1
                record[field.name] = value
                let flagStart = field.flagsIndex == 0 ? flags0Start : flags1Start
                record.wireFields[flagsName] = flagStart..<flagStart + 4
                record.wireFields[field.name] = start..<Int(reader.offset)
                restricted = record
            } else if field.kind == 0 {
                guard let value = reader.readInt32() else { return false }
                if index == 0 { flags0 = value; flags0Start = start }
                else if index == 1 { flags1 = value; flags1Start = start }
            } else if field.kind == 7 {
                if field.boxedVector, reader.readInt32() != peerVector { return false }
                guard let count = reader.readInt32(), count >= 0, Int(count) <= reader.remaining / 4 else { return false }
                for _ in 0..<count {
                    guard scanPeerValue(field.elementKind, field: field, reader: reader, depth: depth + 1) else { return false }
                }
            } else if !scanPeerValue(field.kind, field: field, reader: reader, depth: depth + 1) { return false }
        }
        if let record = restricted { reader.parsedRecords.append(record) }
        return true
    }

    private static func scanPeerValue(_ kind: Int, field: TLField, reader: BufferReader, depth: Int) -> Bool {
        switch kind {
        case 0: return reader.skipValueBytes(4)
        case 1, 3: return reader.skipValueBytes(8)
        case 2: return reader.skipValueBytes(32)
        case 4, 5: return reader.skipTLBytes()
        case 6:
            let constructor: TLConstructor
            if field.bare {
                guard let value = HostSchema.shared?.bareConstructor(field) else { return false }
                constructor = value
            } else {
                guard let signature = reader.readInt32(), let value = descriptor(signature) else { return false }
                constructor = value
            }
            guard field.typeIndex == 65535 || constructor.typeIndex == field.typeIndex else { return false }
            return scanWithPeers(reader, descriptor: constructor, depth: depth)
        default: return false
        }
    }
}

enum TLPeerFeatures {
    static func observe(_ records: [TLRecord], account: String?) {
        // Establish own identity first, then preserve update/user wire order.
        let own = records.compactMap(Api.User.init).filter {
            ($0.record["flags"] as? Int32 ?? 0) & (1 << 10) != 0
        }
        PeerInfoStore.observe(own, account: account)
        guard !TLParser.processingHistoricalImport else { return }
        PeerInfoStore.observeChats(records, account: account)
        for record in records {
            if let user = Api.User(record) { PeerInfoStore.observe([user], account: account) }
            else if let account = account, record.constructorName == "updateUserName" {
                ProfileChangesJournal.shared.observeNameUpdate(record, account: account)
            }
        }
    }

    // A promo rewrite serializes its peer metadata too. Preserve forwarding bits
    // that decoded preparation normally clears only in the editable view.
    static func forwardingFlags(in records: [TLRecord]) -> [(TLRecord, TLFlagLocation)] {
        records.compactMap { record in
            guard let flag = TLFlag.noForwards.location(in: record),
                  let flags = record[flag.field] as? Int32, flags & flag.mask != 0 else { return nil }
            return (record, flag)
        }
    }

    static func restoreForwarding(_ flags: [(TLRecord, TLFlagLocation)]) {
        for (record, flag) in flags {
            if let value = record[flag.field] as? Int32 { record[flag.field] = value | flag.mask }
        }
    }

    @discardableResult
    static func stripPromo(_ record: TLRecord) -> Bool {
        guard UserDefaults.standard.bool(forKey: "TGExtraHideProxyPromo"),
              record.typeName == "help.PromoData", record.constructorName == "promoData",
              let descriptor = record.descriptor, let index = descriptor.fieldIndices["flags"],
              descriptor.fields[index].kind == 0, let flags = record["flags"] as? Int32,
              !descriptor.fields.contains(where: { $0.flagsIndex == index && $0.flagBit == 0 }) else { return false }
        // TLS1 omits standalone true flags; bit 0 is the official proxy flag.
        // Value-bearing fields use host schema presence bits, preserving every suggestion.
        let patch = TLDataPatch(record, rule: "hideProxyPromo")
        var changed = false
        for name in ["psaType", "psaMessage", "peer"] {
            changed = patch.removeOptionalField(name) || changed
        }
        if flags & 1 != 0 {
            record["flags"] = (record["flags"] as? Int32 ?? flags) & ~1
            changed = true
        }
        return changed
    }
}
