import Darwin
import Foundation

/// One command typed in a recorded session.
public struct Command: Equatable, Codable, Identifiable {
    public var id: String { "\(sessionID)/\(seq)" }
    public var sessionID: String
    public var seq: Int
    public var startedAt: UInt64
    /// Nil while it runs, and for a command that ended its shell, such as `exit`.
    public var endedAt: UInt64?
    public var exitCode: Int32?
    public var cwd: String
    public var text: String

    public var failed: Bool { (exitCode ?? 0) != 0 }
}

/// Reads what the shell hook reports. Every field ends with a NUL byte, which a command cannot contain:
///     S <shell pid> <seconds> <directory> <command>
///     E <shell pid> <seconds> <exit code>
/// The pid keeps a shell started inside another one apart from it.
struct CommandLog {
    static let fileName = "commands"
    private static let maxLength = 10_000

    let sessionID: String
    let hideSecrets: Bool
    private var count = 0
    private var running: [Substring: Command] = [:]

    init(sessionID: String, hideSecrets: Bool) { self.sessionID = sessionID; self.hideSecrets = hideSecrets }

    /// Takes the file away, so that commands do not stay behind in it, and returns new and changed commands.
    mutating func take(from directory: URL) -> [Command] {
        let file = directory.appendingPathComponent(Self.fileName).path, taken = file + ".taken"
        guard rename(file, taken) == 0 else { return [] }
        usleep(2000)    // a shell that had just opened the file finishes its line
        defer { unlink(taken) }
        guard let data = FileManager.default.contents(atPath: taken) else { return [] }
        return parse(data)
    }

    mutating func parse(_ data: Data) -> [Command] {
        let fields = String(decoding: data, as: UTF8.self).split(separator: "\0", omittingEmptySubsequences: false)
        var changed: [Int: Command] = [:], i = 0
        while i < fields.count {
            if fields[i] == "S", i + 4 < fields.count {
                let pid = fields[i + 1], text = clean(String(fields[i + 4]))
                running[pid] = nil
                if let start = Self.milliseconds(fields[i + 2]), !text.isEmpty, !text.contains(ReplayScript.fileMarker) {
                    let c = Command(sessionID: sessionID, seq: count, startedAt: start, cwd: String(fields[i + 3]), text: text)
                    count += 1
                    running[pid] = c
                    changed[c.seq] = c
                }
                i += 5
            } else if fields[i] == "E", i + 3 < fields.count {
                if var c = running.removeValue(forKey: fields[i + 1]) {
                    c.endedAt = Self.milliseconds(fields[i + 2]).map { max($0, c.startedAt) }
                    c.exitCode = Int32(fields[i + 3])
                    changed[c.seq] = c
                }
                i += 4
            } else { i += 1 }
        }
        return changed.values.sorted { $0.seq < $1.seq }
    }

    private func clean(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return String((hideSecrets ? SecretScanner.mask(text) : text).prefix(Self.maxLength))
    }

    private static func milliseconds(_ s: Substring) -> UInt64? {
        // Some languages write the fraction after a comma.
        guard let t = Double(s.replacingOccurrences(of: ",", with: ".")), t > 0, t < 1e12 else { return nil }
        return UInt64(t * 1000)
    }
}
