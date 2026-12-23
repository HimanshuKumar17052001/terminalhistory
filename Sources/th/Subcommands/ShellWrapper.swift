import Darwin
import Foundation
import THCore

enum ShellWrapper {
    private static let environment = ProcessInfo.processInfo.environment

    /// Whether this terminal is already being recorded. The variables alone are not enough:
    /// apps started from a recorded shell inherit them and then open terminals of their own.
    static func isInsideSession() -> Bool {
        guard environment["TH_SESSION_ID"] != nil, let recorded = environment["TH_SESSION_TTY"], let tty = ttyname(STDIN_FILENO) else { return false }
        return String(cString: tty) == recorded
    }

    static func run(shell explicit: String?, args: [String], loginName: Bool) -> Never {
        let config = Config()
        // The inherited value only counts inside the session that set it.
        let inherited = isInsideSession() ? environment["TH_USER_SHELL"] : nil
        let shell = ShellResolver.resolve([explicit, inherited, config.userShell, config.previousShell, environment["SHELL"]])
        if let explicit, shell != explicit { warn("\(explicit) cannot be used, starting \(shell)") }
        let argv = [(loginName ? "-" : "") + (loginName ? (shell as NSString).lastPathComponent : shell)] + args

        let interactive = isatty(STDIN_FILENO) != 0 && isatty(STDOUT_FILENO) != 0
        // Programs run `$SHELL -c …` constantly (editors, ssh, scp). Those are not sessions.
        let isOneCommand = explicit == nil && args.contains { $0.hasPrefix("-") && !$0.hasPrefix("--") && $0.contains("c") }
        guard interactive, !isOneCommand, config.captureEnabled, (environment["TH_DISABLE"] ?? "").isEmpty, !isInsideSession() else {
            exec(shell, argv, setShell: loginName)
        }

        let recorder = SessionRecorder(shell: shell, hideSecrets: config.hideSecrets) { try SessionStore(url: AppSupport.storeURL()) }
        var callbacks = PTYCapturer.Callbacks()
        callbacks.onStart = { recorder.start(shellPID: $0) }
        callbacks.onOutput = { recorder.appendOutput($0) }
        callbacks.onInput = { recorder.appendInput($0, hidden: $1) }
        callbacks.onResize = { recorder.resized(cols: Int($0.ws_col), rows: Int($0.ws_row)) }
        do {
            let code = try PTYCapturer(terminal: STDIN_FILENO, output: STDOUT_FILENO).run(
                executable: shell, argv: argv,
                environment: { tty in
                    var env = environment
                    env["TH_SESSION_ID"] = recorder.sessionID
                    env["TH_SESSION_DIR"] = recorder.sessionDirectory.path
                    env["TH_SESSION_TTY"] = tty
                    env["TH_USER_SHELL"] = shell
                    env["SHELL"] = shell
                    return env
                },
                callbacks: callbacks)
            recorder.finish(exitCode: code)
            exit(code)
        } catch {
            try? FileManager.default.removeItem(at: recorder.sessionDirectory)
            warn("\(error); this session is not recorded")
            exec(shell, argv, setShell: loginName)
        }
    }

    /// Becomes the shell. SHELL stays as it was for `-c` calls: an editor that asks the login
    /// shell for its environment must still see `th` there, or its terminals go unrecorded.
    private static func exec(_ shell: String, _ argv: [String], setShell: Bool) -> Never {
        if setShell { setenv("SHELL", shell, 1) }
        for path in [shell, "/bin/zsh", "/bin/sh"] {
            var cArgs = argv.map { strdup($0) } + [nil]
            execv(path, &cArgs)
            warn("cannot start \(path): \(String(cString: strerror(errno)))")
        }
        exit(127)
    }

    private static func warn(_ message: String) { Subcommands.printError(message) }
}
