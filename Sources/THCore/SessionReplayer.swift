import Darwin
import Foundation

public final class SessionReplayer {
    /// Terminals keep far less scrollback than this; more would only delay the prompt.
    static let maxBytes = 8 * 1024 * 1024
    private let store: SessionStore
    public init(store: SessionStore) { self.store = store }

    /// The session as it looked, safe to print into any terminal.
    public func output(for id: String) throws -> Data {
        guard try store.session(id: id) != nil else { throw SessionStoreError.notFound(id) }
        var sanitizer = ReplaySanitizer()
        var data = Data()
        for e in try store.events(sessionID: id) where e.direction == .out { data.append(sanitizer.process(e.data)) }
        data = Self.removingZshLineMarks(data)
        if data.count > Self.maxBytes {
            var tail = Data(data.suffix(Self.maxBytes))
            if let nl = tail.firstIndex(of: 0x0a) { tail = Data(tail[(nl + 1)...]) }
            data = Data("\u{1B}[2m[earlier output left out]\u{1B}[0m\r\n".utf8) + tail
        }
        // Undo colours and line-drawing characters the session may have left on.
        data.append(contentsOf: "\u{1B}(B\u{1B}[0m\r\n\u{1B}[2m--- end of session \(id) ---\u{1B}[0m\r\n".utf8)
        return data
    }

    /// Before each prompt zsh prints an inverse "%" and enough spaces to fill the line, then
    /// returns to overwrite them. In a window of another width that leaves a stray "%" line.
    static func removingZshLineMarks(_ data: Data) -> Data {
        // Latin-1 maps every byte to one character and back, so other bytes pass through unchanged.
        guard var text = String(data: data, encoding: .isoLatin1) else { return data }
        let sgr = "(?:\\x1b\\[[0-9;]*m)*"
        let mark = "\(sgr)\\x1b\\[7m[%#]\(sgr) {10,}\\r \\r"
        text = text.replacingOccurrences(of: "(^|[\\r\\n])\(mark)", with: "$1", options: .regularExpression)
        // After output without a final newline, the mark is what started a new line.
        text = text.replacingOccurrences(of: mark, with: "\r\n", options: .regularExpression)
        return text.data(using: .isoLatin1) ?? data
    }

    /// Wraps output so that a recorder further out does not store it again.
    public static func unrecorded(_ data: Data) -> Data {
        Data(SessionRecorder.pauseMarker) + data + Data(SessionRecorder.resumeMarker)
    }

    /// A self-contained script that prints the session, returns to its directory and starts a shell.
    /// - Parameter thPath: if this exists the new shell is recorded too.
    public func replayScript(for id: String, shellPath: String, cwdFinal: String?, thPath: String = AppSupport.installedBinary) throws -> String {
        let payload = try output(for: id).base64EncodedString(options: [.lineLength76Characters, .endLineWithLineFeed])
        var s = """
        #!/bin/sh
        rm -f "$0"
        saved=$(stty -g 2>/dev/null)
        stty -echo -opost 2>/dev/null
        printf '\\033]6973;th-pause\\007\\033[H\\033[2J\\033[?25l'
        /usr/bin/base64 -D <<'TH_EOF'
        \(payload)
        TH_EOF
        printf '\\033[?25h\\033]6973;th-resume\\007'
        [ -n "$saved" ] && stty "$saved" 2>/dev/null

        """
        if let cwd = cwdFinal, !cwd.isEmpty {
            let q = Self.shellQuote(cwd)
            s += "cd \(q) 2>/dev/null || printf '%s\\n' \"terminalhistory: directory is gone: \"\(q)\n"
        }
        let shell = Self.shellQuote(shellPath), th = Self.shellQuote(thPath)
        s += "[ -x \(th) ] && exec \(th) --shell \(shell)\nexec \(shell) -l\n"
        return s
    }

    static func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}

public enum ReplayScript {
    /// Part of every replay script's path. The recorder uses it to avoid titling a session after the replay.
    static let fileMarker = "th-replay-"

    /// Writes the replay of `session` where a terminal can run it. The path has no spaces or quotes.
    public static func write(session: Session, store: SessionStore, config: Config) throws -> URL {
        let shell = ShellResolver.resolve([session.shell, config.userShell, config.previousShell])
        let script = try SessionReplayer(store: store).replayScript(for: session.id, shellPath: shell, cwdFinal: session.cwdFinal ?? session.cwdInitial)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(fileMarker)\(session.id)-\(UInt32.random(in: 0 ... .max)).command")
        guard FileManager.default.createFile(atPath: url.path, contents: Data(script.utf8), attributes: [.posixPermissions: 0o700]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return url
    }

    /// Opens the configured terminal and replays `session` in it. Blocks until the terminal has accepted it.
    public static func launch(session: Session, store: SessionStore, config: Config = Config()) throws {
        let registry = TerminalLauncherRegistry()
        let name = config.defaultTerminal ?? registry.detectInstalled()
        guard let launcher = registry.launcher(for: name) else { throw LaunchError.unknownTerminal(name) }
        let script = try write(session: session, store: store, config: config)
        do { try launcher.launch(scriptPath: script.path) } catch {
            try? FileManager.default.removeItem(at: script)
            throw error
        }
    }
}
