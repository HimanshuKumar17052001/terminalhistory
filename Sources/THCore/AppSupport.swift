import Darwin
import Foundation

/// Where things live. `TH_DATA_DIR` and `TH_CONFIG_DIR` move them, for tests and debugging.
public enum AppSupport {
    public static func url() -> URL {
        directory(env: "TH_DATA_DIR") {
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/TerminalHistory", isDirectory: true)
        }
    }
    public static func configDirectory() -> URL {
        directory(env: "TH_CONFIG_DIR") {
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/terminalhistory", isDirectory: true)
        }
    }
    public static func storeURL() -> URL {
        if let path = environment("TH_DB_PATH") { return URL(fileURLWithPath: path) }
        return url().appendingPathComponent("store.sqlite")
    }
    /// Batches that could not be written to the database wait here.
    public static func pendingDirectory() -> URL { url().appendingPathComponent("wal", isDirectory: true) }

    /// The installed command, whether or not it exists yet.
    public static let installedBinary = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/th").path

    private static func environment(_ key: String) -> String? {
        ProcessInfo.processInfo.environment[key].flatMap { $0.isEmpty ? nil : $0 }
    }
    private static func directory(env: String, _ fallback: () -> URL) -> URL {
        let dir = environment(env).map { URL(fileURLWithPath: $0, isDirectory: true) } ?? fallback()
        createPrivateDirectory(dir)
        return dir
    }
    static func createPrivateDirectory(_ dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        chmod(dir.path, 0o700)
    }
}

/// Appends to `~/Library/Logs/TerminalHistory/<date>.log`, with secrets removed.
public enum Log {
    /// Next to the data when that has been moved, so that experiments stay out of the user's own log.
    nonisolated(unsafe) static var directory = ProcessInfo.processInfo.environment["TH_DATA_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0).appendingPathComponent("logs") }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/TerminalHistory", isDirectory: true)

    public static func error(_ message: String) {
        let dir = directory
        AppSupport.createPrivateDirectory(dir)
        let now = ISO8601DateFormatter().string(from: Date())
        let fd = open(dir.appendingPathComponent("\(now.prefix(10)).log").path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return }
        _ = PTYCapturer.writeAll(fd, Data("\(now) \(redact(message))\n".utf8))
        close(fd)
    }
    public static func redact(_ s: String) -> String {
        s.replacingOccurrences(of: "(?i)(token|secret|password|api[_-]?key)=[^\\s]+", with: "$1=[redacted]", options: .regularExpression)
    }
}
