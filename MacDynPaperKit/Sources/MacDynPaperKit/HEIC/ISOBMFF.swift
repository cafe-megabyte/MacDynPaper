import Foundation

/// Just enough ISO base media file format (ISO/IEC 14496-12) and HEIF item parsing to find
/// the XMP item of a HEIC file and patch its location (PLAN §8.2).
public struct HEIFLayout: Sendable {

    public enum ParseError: Error, CustomStringConvertible {
        case notHEIF
        case truncated
        case missingBox(String)
        case noXMPItem
        case unsupported(String)

        public var description: String {
            switch self {
            case .notHEIF: "not a HEIF file"
            case .truncated: "file is truncated"
            case .missingBox(let b): "missing '\(b)' box"
            case .noXMPItem: "no XMP item"
            case .unsupported(let s): "unsupported layout: \(s)"
            }
        }
    }

    /// Location of an integer field in the file that can be rewritten in place.
    public struct Field: Sendable, Hashable {
        public var fileOffset: UInt64
        public var size: Int
    }

    public struct Extent: Sendable, Hashable {
        public var offset: UInt64
        public var length: UInt64
        public var offsetField: Field?
        public var lengthField: Field?
    }

    public struct ItemLocation: Sendable, Hashable {
        public var itemID: UInt32
        public var constructionMethod: Int
        public var baseOffset: UInt64
        public var baseOffsetField: Field?
        public var extents: [Extent]
    }

    public struct XMPItem: Sendable {
        public var itemID: UInt32
        public var location: ItemLocation
        /// Absolute file offset and length of the packet's bytes.
        public var fileOffset: UInt64
        public var length: UInt64
    }

    public let fileSize: UInt64
    public let xmp: XMPItem

    /// Parses the `meta` box of the file at `url`. Reads only the box headers and the `meta`
    /// box, never the image data.
    public init(url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        fileSize = try handle.seekToEnd()

        // Top-level boxes.
        var offset: UInt64 = 0
        var metaRange: (payload: UInt64, end: UInt64)?
        var sawFtyp = false
        while offset + 8 <= fileSize {
            try handle.seek(toOffset: offset)
            guard let header = try handle.read(upToCount: 16), header.count >= 8 else { throw ParseError.truncated }
            var size = UInt64(header.be32(0))
            let type = header.fourCC(4)
            var headerSize: UInt64 = 8
            if size == 1 {
                guard header.count >= 16 else { throw ParseError.truncated }
                size = header.be64(8)
                headerSize = 16
            } else if size == 0 {
                size = fileSize - offset
            }
            guard size >= headerSize else { throw ParseError.truncated }
            if type == "ftyp" { sawFtyp = true }
            if type == "meta" { metaRange = (offset + headerSize, offset + size) }
            offset += size
        }
        guard sawFtyp else { throw ParseError.notHEIF }
        guard let metaRange else { throw ParseError.missingBox("meta") }

        try handle.seek(toOffset: metaRange.payload)
        guard let meta = try handle.read(upToCount: Int(metaRange.end - metaRange.payload)),
              meta.count == Int(metaRange.end - metaRange.payload) else { throw ParseError.truncated }

        // `meta` is a FullBox: 4 bytes version/flags, then child boxes.
        let children = try Self.boxes(in: meta, from: 4, to: meta.count)
        guard let iinf = children.first(where: { $0.type == "iinf" }) else { throw ParseError.missingBox("iinf") }
        guard let iloc = children.first(where: { $0.type == "iloc" }) else { throw ParseError.missingBox("iloc") }
        let idat = children.first(where: { $0.type == "idat" })

        let xmpID = try Self.findXMPItemID(meta, iinf)
        let locations = try Self.parseItemLocations(meta, iloc, fileBase: metaRange.payload)
        guard let location = locations.first(where: { $0.itemID == xmpID }) else { throw ParseError.noXMPItem }
        guard location.extents.count == 1 else { throw ParseError.unsupported("XMP item has \(location.extents.count) extents") }
        let extent = location.extents[0]

        let start: UInt64
        switch location.constructionMethod {
        case 0:
            start = location.baseOffset + extent.offset
        case 1:
            guard let idat else { throw ParseError.missingBox("idat") }
            start = metaRange.payload + UInt64(idat.payload) + location.baseOffset + extent.offset
        default:
            throw ParseError.unsupported("construction method \(location.constructionMethod)")
        }
        var length = extent.length
        if length == 0 { length = fileSize - start }   // 0 = to the end of the data
        guard start + length <= fileSize else { throw ParseError.truncated }
        xmp = XMPItem(itemID: xmpID, location: location, fileOffset: start, length: length)
    }

    /// Reads the XMP packet bytes.
    public func readXMP(from url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: xmp.fileOffset)
        guard let data = try handle.read(upToCount: Int(xmp.length)), data.count == Int(xmp.length) else {
            throw ParseError.truncated
        }
        return data
    }

    // MARK: - Box parsing

    struct Box {
        var type: String
        /// Offsets within the containing buffer.
        var start: Int
        var payload: Int
        var end: Int
    }

    static func boxes(in data: Data, from: Int, to: Int) throws -> [Box] {
        var result: [Box] = []
        var offset = from
        while offset + 8 <= to {
            var size = Int(data.be32(offset))
            let type = data.fourCC(offset + 4)
            var header = 8
            if size == 1 {
                guard offset + 16 <= to else { throw ParseError.truncated }
                size = Int(data.be64(offset + 8))
                header = 16
            } else if size == 0 {
                size = to - offset
            }
            guard size >= header, offset + size <= to else { throw ParseError.truncated }
            result.append(Box(type: type, start: offset, payload: offset + header, end: offset + size))
            offset += size
        }
        return result
    }

    static func findXMPItemID(_ meta: Data, _ iinf: Box) throws -> UInt32 {
        var p = iinf.payload
        let version = meta[meta.startIndex + p]
        p += 4
        p += version == 0 ? 2 : 4   // entry_count
        for infe in try boxes(in: meta, from: p, to: iinf.end) where infe.type == "infe" {
            var q = infe.payload
            let v = meta[meta.startIndex + q]
            q += 4
            guard v >= 2 else { continue }   // versions 0/1 carry no item_type; not used by HEIC
            let itemID: UInt32
            if v == 2 { itemID = UInt32(meta.be16(q)); q += 2 } else { itemID = meta.be32(q); q += 4 }
            q += 2   // item_protection_index
            let itemType = meta.fourCC(q)
            q += 4
            guard itemType == "mime" else { continue }
            let (_, afterName) = meta.cString(at: q, limit: infe.end)
            let (contentType, _) = meta.cString(at: afterName, limit: infe.end)
            if contentType == "application/rdf+xml" { return itemID }
        }
        throw ParseError.noXMPItem
    }

    static func parseItemLocations(_ meta: Data, _ iloc: Box, fileBase: UInt64) throws -> [ItemLocation] {
        var p = iloc.payload
        let version = Int(meta[meta.startIndex + p])
        p += 4
        let sizes1 = meta[meta.startIndex + p], sizes2 = meta[meta.startIndex + p + 1]
        p += 2
        let offsetSize = Int(sizes1 >> 4), lengthSize = Int(sizes1 & 0xF)
        let baseOffsetSize = Int(sizes2 >> 4)
        let indexSize = (version == 1 || version == 2) ? Int(sizes2 & 0xF) : 0
        for size in [offsetSize, lengthSize, baseOffsetSize, indexSize] where ![0, 4, 8].contains(size) {
            throw ParseError.unsupported("iloc field size \(size)")
        }

        func read(_ size: Int) throws -> (value: UInt64, field: Field?) {
            guard p + size <= iloc.end else { throw ParseError.truncated }
            defer { p += size }
            switch size {
            case 0: return (0, nil)
            case 4: return (UInt64(meta.be32(p)), Field(fileOffset: fileBase + UInt64(p), size: 4))
            default: return (meta.be64(p), Field(fileOffset: fileBase + UInt64(p), size: 8))
            }
        }

        let itemCount: Int
        if version < 2 { itemCount = Int(meta.be16(p)); p += 2 } else { itemCount = Int(meta.be32(p)); p += 4 }

        var result: [ItemLocation] = []
        for _ in 0 ..< itemCount {
            let itemID: UInt32
            if version < 2 { itemID = UInt32(meta.be16(p)); p += 2 } else { itemID = meta.be32(p); p += 4 }
            var constructionMethod = 0
            if version == 1 || version == 2 {
                constructionMethod = Int(meta.be16(p) & 0xF)
                p += 2
            }
            p += 2   // data_reference_index
            let base = try read(baseOffsetSize)
            let extentCount = Int(meta.be16(p))
            p += 2
            var extents: [Extent] = []
            for _ in 0 ..< extentCount {
                _ = try read(indexSize)
                let off = try read(offsetSize)
                let len = try read(lengthSize)
                extents.append(Extent(offset: off.value, length: len.value, offsetField: off.field, lengthField: len.field))
            }
            result.append(ItemLocation(itemID: itemID, constructionMethod: constructionMethod,
                                       baseOffset: base.value, baseOffsetField: base.field, extents: extents))
        }
        return result
    }
}

// MARK: - Big-endian helpers

extension Data {
    func be16(_ offset: Int) -> UInt16 {
        let i = startIndex + offset
        return UInt16(self[i]) << 8 | UInt16(self[i + 1])
    }

    func be32(_ offset: Int) -> UInt32 {
        let i = startIndex + offset
        return UInt32(self[i]) << 24 | UInt32(self[i + 1]) << 16 | UInt32(self[i + 2]) << 8 | UInt32(self[i + 3])
    }

    func be64(_ offset: Int) -> UInt64 {
        UInt64(be32(offset)) << 32 | UInt64(be32(offset + 4))
    }

    func fourCC(_ offset: Int) -> String {
        let i = startIndex + offset
        return String(decoding: self[i ..< i + 4], as: UTF8.self)
    }

    /// Reads a NUL-terminated UTF-8 string; returns it and the offset after the terminator.
    func cString(at offset: Int, limit: Int) -> (String, Int) {
        var end = offset
        while end < limit, self[startIndex + end] != 0 { end += 1 }
        let s = String(decoding: self[(startIndex + offset) ..< (startIndex + end)], as: UTF8.self)
        return (s, Swift.min(end + 1, limit))
    }

    static func bigEndian(_ value: UInt64, size: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: size)
        for i in 0 ..< size { bytes[size - 1 - i] = UInt8(truncatingIfNeeded: value >> (8 * UInt64(i))) }
        return Data(bytes)
    }
}
