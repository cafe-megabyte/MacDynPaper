import Darwin
import Foundation
import Guarded
import MacDynPaperKit

/// For the log: what became of the poster's earlier processes. iOS starts new ones all the time without
/// ending the old ones in a way they could notice themselves.
///
/// Every process has a file `Log/end-<pid>`, empty as long as it runs. The next process reads and removes it.
enum Processes {
    /// Call once per process. Returns a line for the log.
    static func begin(in directory: URL) -> String {
        let manager = FileManager.default
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
        var ends: [String] = []
        for name in ((try? manager.contentsOfDirectory(atPath: directory.path)) ?? []).sorted() where name.hasPrefix("end-") {
            guard let pid = pid_t(name.dropFirst(4)), pid != getpid() else { continue }
            let url = directory.appendingPathComponent(name)
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            if text.isEmpty, isRunning(pid) {
                ends.append("\(pid) still there")
                continue
            }
            ends.append("\(pid) " + (text.isEmpty ? "killed by iOS" : text.hasPrefix("00") ? "exited" : "ended by signal \(text)"))
            try? manager.removeItem(at: url)
        }
        let file = directory.appendingPathComponent("end-\(getpid())")
        manager.createFile(atPath: file.path, contents: nil, attributes: [.protectionKey: FileProtectionType.none])
        IDPNoteEnd(file.path)
        return ends.isEmpty ? "no earlier processes" : "earlier: " + ends.joined(separator: ", ")
    }

    /// Signal 0 only asks. Another process may refuse it, but then it exists.
    private static func isRunning(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 || errno == EPERM }
}
