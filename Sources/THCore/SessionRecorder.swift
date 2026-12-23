import Darwin
import Foundation

/// Records one session. Everything slow happens on a private queue, so neither the
/// database nor the disk can delay the user's shell.
public final class SessionRecorder {
    /// Printed around a replay so that watching an old session does not record it a second time.
    static let pauseMarker = Array("\u{1B}]6973;th-pause\u{07}".utf8)
    static let resumeMarker = Array("\u{1B}]6973;th-resume\u{07}".utf8)
    private static let maxBacklog = 32 * 1024 * 1024

    public let sessionID: String
    /// Private directory where the shell hook reports the working directory and first command.
    public let sessionDirectory: URL

    private let queue = DispatchQueue(label: "th.recorder", qos: .utility)
    private let backlog = NSCondition()
    private var backlogBytes = 0

    // Only touched on `queue`.
    private let openStore: () throws -> SessionStore
    private let pending: PendingLog
    private var store: SessionStore?
    private var databaseFailed = false
    private var session: Session
    private var seq = 0
    private var events: [Event] = []        // ready to be saved
    private var secrets: SecretFilter?
    private var out = Data()
    private var input = Data()
    private var held = Data()               // possible start of a marker, waiting for the rest
    private var paused = false
    private var flushScheduled = false
    private var renderer = TerminalRenderer(includeFullScreenPrograms: true)
    private var lastScreen: [String] = []
    private var firstCommand = FirstCommandDetector()
    private var titleIsFinal = false
    private var commandLog: CommandLog
    private var commands: [Command] = []    // new or changed since the last save

    public init(shell: String, cwd: String = FileManager.default.currentDirectoryPath, host: String = SessionRecorder.hostName(),
                pending: PendingLog = PendingLog(), hideSecrets: Bool = true, openStore: @escaping () throws -> SessionStore) {
        let now = Self.now()
        sessionID = ULID.generate(at: now)
        sessionDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("th-\(sessionID)", isDirectory: true)
        AppSupport.createPrivateDirectory(sessionDirectory)
        self.openStore = openStore
        self.pending = pending
        secrets = hideSecrets ? SecretFilter() : nil
        commandLog = CommandLog(sessionID: sessionID, hideSecrets: hideSecrets)
        session = Session(id: sessionID, startedAt: now, endedAt: nil, shell: shell, cwdInitial: cwd, cwdFinal: nil, host: host,
                          status: .active, exitCode: nil, pinned: false, title: nil, bytesIn: 0, bytesOut: 0, lines: 0, pid: getpid())
    }

    public static func hostName() -> String {
        var name = [CChar](repeating: 0, count: 256)
        guard gethostname(&name, name.count - 1) == 0 else { return "mac" }
        return String(cString: name).replacingOccurrences(of: ".local", with: "")
    }
    static func now() -> UInt64 { UInt64(max(0, Date().timeIntervalSince1970 * 1000)) }

    // MARK: - Called from the PTY loop

    private var shellPID: pid_t = 0

    public func start(shellPID: pid_t = 0) {
        queue.async { [self] in
            self.shellPID = shellPID
            flush()
        }
    }

    public func appendOutput(_ data: Data) {
        let ts = Self.now()
        enqueue(data.count) { [self] in
            session.bytesOut += Int64(data.count)
            let visible = removingPausedParts(data)
            session.lines += Int64(visible.withUnsafeBytes { bytes in bytes.reduce(0) { $1 == 0x0a ? $0 + 1 : $0 } })
            if !visible.isEmpty { closeInput(ts); out.append(visible) }
            if out.count >= 32 * 1024 { flush() } else { scheduleFlush() }
        }
    }

    /// Hidden input (passwords) is counted but never kept.
    public func appendInput(_ data: Data, hidden: Bool) {
        let ts = Self.now()
        enqueue(data.count) { [self] in
            session.bytesIn += Int64(data.count)
            guard !hidden, !paused else { return }
            firstCommand.feed(data)
            closeOutput(ts)
            input.append(data)
            scheduleFlush()
        }
    }

    public func resized(cols: Int, rows: Int) {
        enqueue(0) { [self] in
            closeOutput(Self.now())
            addMeta(SessionMeta(kind: .size, cols: cols, rows: rows))
        }
    }

    /// Writes what is left and closes the session. Blocks until it is stored.
    public func finish(exitCode: Int32) {
        queue.sync { [self] in
            if !paused { out.append(held) }
            held.removeAll()
            closeOutput(Self.now())
            readHookFiles()
            addMeta(SessionMeta(kind: .exit, code: exitCode))
            session.status = .exited
            session.exitCode = exitCode
            session.endedAt = Self.now()
            flush()
            store?.close()
            store = nil
        }
        try? FileManager.default.removeItem(at: sessionDirectory)
    }

    private func enqueue(_ bytes: Int, _ work: @escaping () -> Void) {
        backlog.lock()
        while backlogBytes > Self.maxBacklog { backlog.wait() }
        backlogBytes += bytes
        backlog.unlock()
        queue.async { [self] in
            work()
            backlog.lock()
            backlogBytes -= bytes
            backlog.signal()
            backlog.unlock()
        }
    }

    // MARK: - On the queue

    private func scheduleFlush() {
        guard !flushScheduled else { return }
        flushScheduled = true
        queue.asyncAfter(deadline: .now() + .milliseconds(500)) { [weak self] in
            guard let self, self.flushScheduled else { return }
            self.flush()
        }
    }

    // Input and output keep their relative order by ending one event when the other begins.
    private func closeOutput(_ ts: UInt64) {
        if !out.isEmpty { add(.out, out, ts); out = Data() }
    }
    private func closeInput(_ ts: UInt64) {
        if !input.isEmpty { add(.in, input, ts); input = Data() }
    }
    private func add(_ direction: EventDirection, _ data: Data, _ ts: UInt64) {
        let event = Event(seq: 0, ts: ts, direction: direction, data: data)
        if secrets == nil { ready([event]) } else { secrets!.add(event) }
    }
    /// Search text is made from the same events that are saved, so it cannot contain anything they do not.
    private func ready(_ new: [Event]) {
        for var e in new {
            e.seq = seq
            seq += 1
            renderer.feed(event: e)
            events.append(e)
        }
    }
    private func addMeta(_ meta: SessionMeta) {
        if let data = try? JSONEncoder().encode(meta) { add(.meta, data, Self.now()) }
    }

    private func flush() {
        flushScheduled = false
        guard session.status == .exited || session.endedAt == nil else { return }
        let ts = Self.now()
        closeInput(ts)
        closeOutput(ts)
        readHookFiles()
        if secrets != nil { ready(secrets!.take(all: session.status == .exited)) }
        let finished = renderer.takeCommitted()
        let screen = renderer.screenText()
        if !databaseFailed {
            do {
                if store == nil { store = try openStore() }
                try store!.record(session, events: events, commands: commands, finishedText: finished, screen: screen == lastScreen ? nil : screen)
                lastScreen = screen
                events.removeAll()
                commands.removeAll()
                return
            } catch {
                // Stay with the file for the rest of the session: merging rebuilds the search text from all events.
                databaseFailed = true
                Log.error("session \(sessionID) is being saved to a file: \(error)")
            }
        }
        do {
            try pending.append(session, events: events, commands: commands)
            events.removeAll()
            commands.removeAll()
        } catch {
            Log.error("session \(sessionID) could not be saved: \(error)")
            // Nothing is writable. Keep a bounded amount in memory in case that changes.
            if events.reduce(0, { $0 + $1.data.count }) > Self.maxBacklog { events.removeAll() }
        }
    }

    private func readHookFiles() {
        func read(_ name: String) -> String? {
            guard let s = try? String(contentsOf: sessionDirectory.appendingPathComponent(name), encoding: .utf8) else { return nil }
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        if let cwd = read("cwd") ?? ProcessInspector.currentDirectory(of: shellPID), cwd != session.cwdFinal {
            session.cwdFinal = cwd
            addMeta(SessionMeta(kind: .cwd, path: cwd))
        }
        let new = commandLog.take(from: sessionDirectory)
        commands += new
        guard !titleIsFinal else { return }
        if let first = new.first {
            titleIsFinal = true
            session.title = title(first.text)
        } else if session.title == nil, let typed = firstCommand.command {
            session.title = title(typed)
        }
    }

    private func title(_ command: String) -> String {
        let line = command.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return String((secrets == nil ? line : SecretScanner.mask(line)).prefix(120))
    }

    private func removingPausedParts(_ data: Data) -> Data {
        var rest = held + data
        held = Data()
        var visible = Data()
        while true {
            let marker = paused ? Self.resumeMarker : Self.pauseMarker
            if let r = rest.range(of: Data(marker)) {
                if !paused { visible.append(rest[rest.startIndex..<r.lowerBound]) }
                rest = Data(rest[r.upperBound...])
                paused.toggle()
                continue
            }
            let keep = (1..<marker.count).reversed().first { rest.count >= $0 && rest.suffix($0).elementsEqual(marker.prefix($0)) } ?? 0
            if !paused { visible.append(rest.dropLast(keep)) }
            held = Data(rest.suffix(keep))
            return visible
        }
    }
}

/// Works out the first command from key presses, for shells without the hook.
struct FirstCommandDetector {
    private(set) var command: String?
    private var parser = ANSIParser()
    private var line: [UInt8] = []

    mutating func feed(_ data: Data) {
        guard command == nil else { return }
        var line = self.line, found: String?
        parser.parse(data) { token in
            guard found == nil else { return }
            switch token {
            case .text(let t): line += t
            case .control(0x7f), .control(0x08):
                while let last = line.popLast(), last & 0xc0 == 0x80 {}
            case .control(0x03), .control(0x15): line.removeAll()
            case .control(0x17):
                while line.last == 0x20 { line.removeLast() }
                while let last = line.last, last != 0x20 { line.removeLast() }
            case .control(0x0d), .control(0x0a):
                let text = String(decoding: line, as: UTF8.self).trimmingCharacters(in: .whitespaces)
                line.removeAll()
                if !text.isEmpty && !text.contains(ReplayScript.fileMarker) { found = text }
            default: break
            }
        }
        self.line = line
        command = found
    }
}
