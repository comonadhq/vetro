extension ControlMessage {
    func encodeHostAddressMessage(_ writer: inout BinaryWriter) throws(ProtocolError) -> Bool {
        guard case let .hostAddresses(list) = self else { return false }
        writer.writeUInt8(Tag.hostAddresses.rawValue)
        writer.writeUInt8(list.pausedKinds.rawValue)
        writer.writeBool(list.tailscaleNode != nil)
        if let node = list.tailscaleNode {
            try writer.writeString(node.stableNodeID, maxBytes: HostTailscaleNode.maxStableNodeIDByteCount)
            try writer.writeString(node.signerLoginName, maxBytes: HostTailscaleNode.maxSignerLoginNameByteCount)
        }
        writer.writeUInt8(UInt8(list.addresses.count))
        for address in list.addresses {
            try writer.writeString(address, maxBytes: HostAddressList.maxAddressByteCount)
        }
        return true
    }

    static func decodeHostAddressBody(tag: Tag, reader: inout BinaryReader) throws(ProtocolError) -> Self? {
        guard tag == .hostAddresses else { return nil }
        let pausedKinds = try HostAddressKinds(rawValue: reader.readUInt8())
        var tailscaleNode: HostTailscaleNode?
        if try reader.readBool() {
            tailscaleNode = try HostTailscaleNode(
                stableNodeID: reader.readString(maxBytes: HostTailscaleNode.maxStableNodeIDByteCount),
                signerLoginName: reader.readString(maxBytes: HostTailscaleNode.maxSignerLoginNameByteCount)
            )
        }
        let count = try Int(reader.readUInt8())
        guard count <= HostAddressList.maxAddresses else {
            throw .valueOutOfRange("hostAddresses count out of range \(count)")
        }
        var addresses: [String] = []
        for _ in 0 ..< count {
            try addresses.append(reader.readString(maxBytes: HostAddressList.maxAddressByteCount))
        }
        return try .hostAddresses(HostAddressList(
            addresses: addresses,
            pausedKinds: pausedKinds,
            tailscaleNode: tailscaleNode
        ))
    }
}
