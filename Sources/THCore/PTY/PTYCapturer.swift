import CTHPty
import Darwin
import Foundation

public enum PTYError: Error, CustomStringConvertible {
    case spawnFailed(Int32)
    public var description: String {
        switch self {
        case .spawnFailed(let e): return "could not start shell: \(String(cString: strerror(e)))"
        }
    }
}

/// Runs a program on a new PTY and relays bytes between it and the user's terminal.
public final class PTYCapturer {
    public struct Callbacks {
        /// Called once, right after the child has started, with its pid.
        public var onStart: (pid_t) -> Void = { _ in }
        public var onOutput: (Data) -> Void = { _ in }
        /// `hidden` is true while the child is reading a password (line mode with echo off).
        public var onInput: (_ data: Data, _ hidden: Bool) -> Void = { _, _ in }
        public var onResize: (winsize) -> Void = { _ in }
        public init() {}
    }

    private let terminal: Int32?
    private let output: Int32?

    /// - Parameters:
    ///   - terminal: the user's terminal. It is put in raw mode, and its input,
    ///     size changes and hang-ups are passed on. `nil` runs the child unattended.
    ///   - output: where child output is copied, or `nil` to only capture it.
    public init(terminal: Int32? = nil, output: Int32? = nil) {
        self.terminal = terminal
        self.output = output
    }

    public static func size(of fd: Int32) -> winsize? {
        var ws = winsize()
        guard ioctl(fd, TIOCGWINSZ, &ws) == 0, ws.ws_col > 0, ws.ws_row > 0 else { return nil }
        return ws
    }

    /// Returns the child's exit code (128 + signal number if it was killed).
    /// Throws only if the child never started, so the caller can fall back safely.
    public func run(
        executable: String,
        argv: [String],
        environment: (_ ttyName: String) -> [String: String] = { _ in ProcessInfo.processInfo.environment },
        cwd: String? = nil,
        callbacks: Callbacks
    ) throws -> Int32 {
        var savedTermios = termios()
        let haveTermios = terminal.map { tcgetattr($0, &savedTermios) == 0 } ?? false
        var ws = terminal.flatMap(Self.size) ?? winsize(ws_row: 24, ws_col: 80, ws_xpixel: 0, ws_ypixel: 0)

        let signalFD: Int32 = terminal == nil ? -1 : cth_signals_install()

        var master: Int32 = -1, slave: Int32 = -1
        var name = [CChar](repeating: 0, count: 256)
        let opened = withUnsafePointer(to: &savedTermios) {
            cth_openpty(haveTermios ? $0 : nil, &ws, &master, &slave, &name)
        }
        var pid: pid_t = -1
        var failure = errno
        if opened == 0 {
            var cArgv = argv.map { strdup($0) } + [nil]
            var cEnv = environment(String(cString: name)).map { strdup("\($0.key)=\($0.value)") } + [nil]
            pid = cth_spawn(executable, &cArgv, &cEnv, cwd, slave)
            failure = errno
            cArgv.forEach { free($0) }
            cEnv.forEach { free($0) }
            close(slave)
            if pid < 0 { close(master) }
        }
        guard pid > 0 else {
            if terminal != nil { cth_signals_restore() }
            throw PTYError.spawnFailed(failure)
        }

        if let terminal, haveTermios {
            var raw = savedTermios
            cfmakeraw(&raw)
            tcsetattr(terminal, TCSANOW, &raw)
        }
        defer {
            if let terminal {
                if haveTermios {
                    tcsetattr(terminal, TCSANOW, &savedTermios)
                }
                cth_signals_restore()
            }
        }

        callbacks.onStart(pid)
        callbacks.onResize(ws)
        return pump(pid: pid, master: master, signalFD: signalFD, initialSize: ws, callbacks: callbacks)
    }

    private func pump(pid: pid_t, master: Int32, signalFD: Int32, initialSize: winsize, callbacks: Callbacks) -> Int32 {
        _ = fcntl(master, F_SETFL, fcntl(master, F_GETFL) | O_NONBLOCK)
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var toChild = Data()
        var lastSize = initialSize
        var status: Int32?
        var hungUp = false
        var masterOpen = true

        // Reads what is available. Returns false once the child side is closed.
        func readMaster() -> (open: Bool, gotData: Bool) {
            let n = read(master, &buffer, buffer.count)
            if n > 0 {
                let data = Data(buffer[0..<n])
                if let output, !Self.writeAll(output, data) { hungUp = true }
                callbacks.onOutput(data)
                return (true, true)
            }
            if n < 0 && (errno == EAGAIN || errno == EINTR) { return (true, false) }
            return (false, false)
        }

        while status == nil && !hungUp && masterOpen {
            var fds = [
                pollfd(fd: master, events: Int16(POLLIN) | (toChild.isEmpty ? 0 : Int16(POLLOUT)), revents: 0),
                pollfd(fd: signalFD, events: Int16(POLLIN), revents: 0),
                // Stop reading while the child is not consuming, so a huge paste cannot grow without limit.
                pollfd(fd: toChild.count < 256 * 1024 ? (terminal ?? -1) : -1, events: Int16(POLLIN), revents: 0),
            ]
            if poll(&fds, nfds_t(fds.count), -1) < 0 {
                if errno == EINTR || errno == EAGAIN { continue }
                break
            }

            if fds[1].revents != 0 {
                var signals = [UInt8](repeating: 0, count: 64)
                let n = read(signalFD, &signals, signals.count)
                for s in signals.prefix(max(0, n)) {
                    switch Int32(s) {
                    case SIGWINCH:
                        if let terminal, var ws = Self.size(of: terminal) {
                            _ = ioctl(master, TIOCSWINSZ, &ws)
                            if ws.ws_col != lastSize.ws_col || ws.ws_row != lastSize.ws_row { callbacks.onResize(ws) }
                            lastSize = ws
                        }
                    case SIGHUP, SIGTERM:
                        hungUp = true
                    case SIGCHLD:
                        var st: Int32 = 0
                        if waitpid(pid, &st, WNOHANG) == pid { status = st }
                    default: break
                    }
                }
            }

            if fds[0].revents & Int16(POLLOUT) != 0, !toChild.isEmpty {
                let n = toChild.withUnsafeBytes { write(master, $0.baseAddress, $0.count) }
                if n > 0 { toChild = Data(toChild.dropFirst(n)) }
            }
            if fds[0].revents & Int16(POLLIN | POLLHUP | POLLERR) != 0 {
                masterOpen = readMaster().open
            }

            if fds[2].revents != 0, let terminal {
                let n = read(terminal, &buffer, buffer.count)
                if n > 0 {
                    let data = Data(buffer[0..<n])
                    var tio = termios()
                    let hidden = tcgetattr(master, &tio) == 0
                        && tio.c_lflag & tcflag_t(ICANON) != 0 && tio.c_lflag & tcflag_t(ECHO) == 0
                    callbacks.onInput(data, hidden)
                    toChild.append(data)
                } else if n == 0 || (errno != EINTR && errno != EAGAIN) {
                    hungUp = true
                }
            }
        }

        if hungUp && status == nil {
            // The window was closed: closing the master hangs up everything on the child's terminal.
            kill(pid, SIGHUP)
            kill(pid, SIGCONT)
            while readMaster().gotData {}
            close(master)
            for _ in 0..<50 {
                var st: Int32 = 0
                if waitpid(pid, &st, WNOHANG) == pid { return Self.exitCode(st) }
                usleep(10_000)
            }
            return 128 + SIGHUP
        }

        // Background jobs may keep the PTY open after the shell exits, so take what is there and stop.
        if status != nil { while masterOpen { let r = readMaster(); if !r.gotData { break } } }
        close(master)
        while status == nil {
            var st: Int32 = 0
            let r = waitpid(pid, &st, 0)
            if r == pid { status = st } else if errno != EINTR { return 1 }
        }
        return Self.exitCode(status ?? 0)
    }

    private static func exitCode(_ status: Int32) -> Int32 {
        status & 0x7f == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
    }

    static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let n = write(fd, raw.baseAddress! + offset, raw.count - offset)
                if n > 0 { offset += n; continue }
                if n < 0 && errno == EINTR { continue }
                if n < 0 && errno == EAGAIN {
                    var p = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    _ = poll(&p, 1, 1000)
                    continue
                }
                return false
            }
            return true
        }
    }
}
