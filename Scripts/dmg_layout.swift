// Gives a mounted, writable volume its look: `swift dmg_layout.swift <volume> <app name>`.
// Called by make_dmg.sh.
//
// Finder keeps the look of a folder in its .DS_Store file. The usual way is to let Finder arrange the
// window by AppleScript, but that needs a permission, opens windows and is a matter of timing. This
// script writes the file itself. The format is undocumented but well known and stable: a small
// allocator ("Bud1") with a B-tree of records, here a tree of one node. If the look is lost in a
// future macOS, this file is the place to look.
import CoreServices
import Foundation

// Positions in points from the top left of the window; Support/DMGArt.swift draws the background to match.
let windowOrigin = (x: 360, y: 320) // from the bottom left of the screen
let windowSize = (width: 640, height: 420) // without the title bar
let titleBar = 32
let iconSize = 128
let appPosition = (x: 160, y: 210)
let applicationsPosition = (x: 480, y: 210)
// Only seen by people who let Finder show hidden files.
let hiddenPosition = (x: 160, y: 700)

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

guard CommandLine.arguments.count == 3 else { fail("usage: dmg_layout.swift <volume> <app name>") }
let volume = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let appName = CommandLine.arguments[2]
let background = volume.appendingPathComponent(".background/Background.tiff")
guard FileManager.default.fileExists(atPath: background.path) else { fail("\(background.path) is missing") }

// MARK: - Reference to the background

/// The classic alias record that Finder's view settings expect. Its functions are no longer visible in
/// Swift, but still part of CoreServices.
func aliasRecord(for url: URL) -> Data {
    typealias Handle = UnsafeMutablePointer<UnsafeMutableRawPointer?>
    typealias NewAlias = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>, UInt32,
                                         UnsafeMutablePointer<Handle?>, UnsafeMutablePointer<UInt8>?) -> Int32
    typealias HandleSize = @convention(c) (Handle) -> Int
    let library = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_LAZY)
    guard let newAlias = dlsym(library, "FSNewAliasFromPath"), let handleSize = dlsym(library, "GetHandleSize") else {
        fail("macOS no longer has alias records")
    }
    var handle: Handle?
    let status = unsafeBitCast(newAlias, to: NewAlias.self)(nil, url.path, 0, &handle, nil)
    guard status == 0, let handle, let bytes = handle.pointee else { fail("no alias for \(url.path): \(status)") }
    return Data(bytes: bytes, count: unsafeBitCast(handleSize, to: HandleSize.self)(handle))
}

// MARK: - Records

extension Data {
    mutating func append(_ value: UInt32) { Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) } }
    mutating func append(_ code: String) { append(contentsOf: code.utf8) }
}

struct Record {
    var file: String
    var code: String
    var type: String
    var value: Data

    static func blob(_ file: String, _ code: String, _ content: Data) -> Record {
        var value = Data()
        value.append(UInt32(content.count))
        value.append(content)
        return Record(file: file, code: code, type: "blob", value: value)
    }

    static func plist(_ file: String, _ code: String, _ content: [String: Any]) throws -> Record {
        blob(file, code, try PropertyListSerialization.data(fromPropertyList: content, format: .binary, options: 0))
    }

    static func position(_ file: String, _ point: (x: Int, y: Int)) -> Record {
        var content = Data()
        content.append(UInt32(point.x))
        content.append(UInt32(point.y))
        content.append(0xFFFF_FFFF as UInt32)
        content.append(0xFFFF_0000 as UInt32)
        return blob(file, "Iloc", content)
    }

    var data: Data {
        var data = Data()
        let name = Array(file.utf16)
        data.append(UInt32(name.count))
        for unit in name { Swift.withUnsafeBytes(of: unit.bigEndian) { data.append(contentsOf: $0) } }
        data.append(code)
        data.append(type)
        data.append(value)
        return data
    }
}

let bounds = "{{\(windowOrigin.x), \(windowOrigin.y)}, {\(windowSize.width), \(windowSize.height + titleBar)}}"
var version = Data()
version.append(1 as UInt32)
let bookmark = try background.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)

var records = [
    try Record.plist(".", "bwsp", [
        "WindowBounds": bounds, "ShowToolbar": false, "ShowTabView": false, "ShowStatusBar": false,
        "ShowPathbar": false, "ShowSidebar": false, "ContainerShowSidebar": false,
        "PreviewPaneVisibility": false, "SidebarWidth": 0,
    ]),
    try Record.plist(".", "icvp", [
        "viewOptionsVersion": 1, "arrangeBy": "none", "iconSize": Double(iconSize), "textSize": 13.0,
        "labelOnBottom": true, "showIconPreview": false, "showItemInfo": false,
        "gridSpacing": 100.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0,
        "scrollPositionX": 0.0, "scrollPositionY": 0.0,
        "backgroundType": 2, "backgroundImageAlias": aliasRecord(for: background),
        "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
    ]),
    Record(file: ".", code: "icvl", type: "type", value: Data("icnv".utf8)),
    Record.blob(".", "pBBk", bookmark),
    Record(file: ".", code: "vSrn", type: "long", value: version),
    Record.position(".background", hiddenPosition),
    Record.position(".VolumeIcon.icns", hiddenPosition),
    Record.position(appName, appPosition),
    Record.position("Applications", applicationsPosition),
]
// The tree is sorted by file name, regardless of case, then by code.
records.sort { ($0.file.lowercased(), $0.code) < ($1.file.lowercased(), $1.code) }

// MARK: - File

var leaf = Data()
leaf.append(0 as UInt32) // a leaf, no next node
leaf.append(UInt32(records.count))
for record in records { leaf.append(record.data) }
let leafLog = 13
guard leaf.count <= 1 << leafLog else { fail("the records take \(leaf.count) bytes, too many for one node") }

// Blocks: 0 the table below at 2048 (2^11 bytes), 1 the head of the tree at 32 (2^5), 2 the leaf at 8192 (2^13).
let addresses: [UInt32] = [2048 | 11, 32 | 5, UInt32(1 << leafLog | leafLog)]

var table = Data()
table.append(UInt32(addresses.count))
table.append(0 as UInt32)
for index in 0 ..< 256 { table.append(index < addresses.count ? addresses[index] : 0) }
table.append(1 as UInt32) // one tree
table.append(contentsOf: [4])
table.append("DSDB")
table.append(1 as UInt32)
// Free space by size. The blocks above and the first 32 bytes leave exactly one free block of every other size.
for log in 0 ..< 32 {
    let isFree = log > 5 && log < 31 && ![11, leafLog].contains(log)
    table.append(isFree ? 1 : 0 as UInt32)
    if isFree { table.append(UInt32(1) << UInt32(log)) }
}

var tree = Data()
for value in [2, 0, UInt32(records.count), 1, 4096] as [UInt32] { tree.append(value) }

var body = Data(count: 1 << (leafLog + 1))
var header = Data("Bud1".utf8)
for value in [2048, 2048, 2048] as [UInt32] { header.append(value) }
for (offset, data) in [(0, header), (32, tree), (2048, table), (1 << leafLog, leaf)] {
    body.replaceSubrange(offset ..< offset + data.count, with: data)
}
var file = Data()
file.append(1 as UInt32)
file.append(body)
try file.write(to: volume.appendingPathComponent(".DS_Store"))

// MARK: - Volume icon

// The flag "has a custom icon" on the volume makes Finder look for .VolumeIcon.icns.
var finderInfo = [UInt8](repeating: 0, count: 32)
finderInfo[8] = 0x04
guard setxattr(volume.path, "com.apple.FinderInfo", finderInfo, finderInfo.count, 0, 0) == 0 else {
    fail("the volume icon cannot be set: \(String(cString: strerror(errno)))")
}
