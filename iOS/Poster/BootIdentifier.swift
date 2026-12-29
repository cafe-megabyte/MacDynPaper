import Foundation

/// Works around a suspected bug in Apple's PosterFoundation that keeps iOS from saving any still image.
///
/// iOS writes the identifier of the current boot session next to every still image. Where the process may not
/// read `kern.bootsessionuuid`, `+[NSString pf_bootInstanceIdentifier]` returns 36 null characters instead of
/// `nil`, and the property list with it is invalid ("cannot contain embedded null characters"). For `nil`,
/// Apple's code leaves the entry out. So this replaces the method, in this process only, and only if its
/// result is broken.
enum BootIdentifier {
    /// Returns what it found, for the log. Never the identifier itself.
    static func repair() -> String {
        "kern.bootsessionuuid \(access) · iOS makes of it: \(repairResult())"
    }

    private static var access: String {
        var buffer = [CChar](repeating: 0, count: 64)
        var size = buffer.count
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else {
            let code = errno
            return "unreadable, errno \(code) (\(String(cString: strerror(code))))"
        }
        return "readable, \(size) bytes"
    }

    private static func repairResult() -> String {
        let selector = NSSelectorFromString("pf_bootInstanceIdentifier")
        guard let method = class_getClassMethod(NSString.self, selector) else { return "nothing, method missing" }
        guard let value = (NSString.self as AnyObject).perform(selector)?.takeUnretainedValue() as? String else { return "nil" }
        let nulls = value.unicodeScalars.count { $0 == "\0" }
        guard nulls > 0 else { return "\(value.count) characters, none null" }
        let none: @convention(block) (AnyObject) -> NSString? = { _ in nil }
        method_setImplementation(method, imp_implementationWithBlock(none))
        return "\(nulls) null characters, replaced by nil"
    }
}
