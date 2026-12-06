import Foundation

/// Replaces the `apple_desktop:solar` value of a HEIC file without re-encoding (PLAN §8.2).
///
/// Only ever call this on a disposable clone (an output file), never on a master or source.
public enum HEIFPatcher {

    public enum PatchError: Error, CustomStringConvertible {
        case layout(HEIFLayout.ParseError)
        case notUTF8
        case noSolarValue
        case cannotRelocate(String)

        public var description: String {
            switch self {
            case .layout(let e): "HEIF layout: \(e)"
            case .notUTF8: "XMP packet is not UTF-8"
            case .noSolarValue: "XMP packet has no apple_desktop:solar value"
            case .cannotRelocate(let why): "cannot relocate XMP item: \(why)"
            }
        }
    }

    public enum Strategy: String, Sendable { case inPlace, appended }

    /// Patches the file at `url` and returns how it was done.
    @discardableResult
    public static func replaceSolar(in url: URL, with base64: String) throws -> Strategy {
        let layout: HEIFLayout
        do { layout = try HEIFLayout(url: url) } catch let e as HEIFLayout.ParseError { throw PatchError.layout(e) }

        let old = try layout.readXMP(from: url)
        guard let oldText = String(data: old, encoding: .utf8) else { throw PatchError.notUTF8 }
        guard let range = XMPPacket.valueRange(of: DesktopMetadata.Kind.solar.rawValue, in: oldText) else {
            throw PatchError.noSolarValue
        }
        var newText = oldText
        newText.replaceSubrange(range, with: base64)

        if let fitted = fit(newText, intoLength: old.count) {
            try write(fitted, to: url, at: layout.xmp.fileOffset)
            return .inPlace
        }

        // Append the new packet at the end of the file and point the item's extent to it.
        let location = layout.xmp.location
        guard location.constructionMethod == 0 else { throw PatchError.cannotRelocate("item stored in idat") }
        let extent = location.extents[0]
        guard let lengthField = extent.lengthField else { throw PatchError.cannotRelocate("no length field") }
        let newData = Data(newText.utf8)
        let newOffset = layout.fileSize

        var patches: [(HEIFLayout.Field, UInt64)] = [(lengthField, UInt64(newData.count))]
        if let offsetField = extent.offsetField, newOffset >= location.baseOffset {
            patches.append((offsetField, newOffset - location.baseOffset))
        } else if let baseField = location.baseOffsetField, extent.offset == 0 {
            patches.append((baseField, newOffset))
        } else {
            throw PatchError.cannotRelocate("no writable offset field")
        }
        for (field, value) in patches where field.size == 4 && value > UInt64(UInt32.max) {
            throw PatchError.cannotRelocate("offset does not fit into 32 bits")
        }

        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: newOffset)
        try handle.write(contentsOf: newData)
        for (field, value) in patches {
            try handle.seek(toOffset: field.fileOffset)
            try handle.write(contentsOf: Data.bigEndian(value, size: field.size))
        }
        try handle.synchronize()
        return .appended
    }

    /// Adjusts the whitespace padding before `<?xpacket end` so that the packet has exactly
    /// `length` bytes. Returns `nil` if it cannot.
    static func fit(_ text: String, intoLength length: Int) -> Data? {
        var data = Data(text.utf8)
        let delta = length - data.count
        if delta == 0 { return data }
        guard let marker = data.range(of: Data("<?xpacket end".utf8)) else { return nil }
        if delta > 0 {
            data.insert(contentsOf: Data(repeating: 0x20, count: delta), at: marker.lowerBound)
            return data
        }
        // Remove `-delta` whitespace bytes directly before the marker, if there are that many.
        var available = 0
        var i = marker.lowerBound
        while i > data.startIndex, [0x20, 0x0A, 0x0D, 0x09].contains(data[i - 1]), available < -delta {
            i -= 1
            available += 1
        }
        guard available == -delta else { return nil }
        data.removeSubrange(i ..< marker.lowerBound)
        return data
    }

    private static func write(_ data: Data, to url: URL, at offset: UInt64) throws {
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: offset)
        try handle.write(contentsOf: data)
        try handle.synchronize()
    }
}
