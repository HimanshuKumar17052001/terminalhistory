import Darwin
import Foundation
import THCore

enum System {
    /// Runs a program on the user's terminal, so that it can ask for a password.
    static func run(_ path: String, _ args: [String]) -> Bool {
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        var argv = ([path] + args).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var pid: pid_t = 0, status: Int32 = 0
        guard posix_spawn(&pid, path, &actions, nil, &argv, environ) == 0 else { return false }
        while waitpid(pid, &status, 0) < 0 { if errno != EINTR { return false } }
        return status == 0
    }

    /// The login shell as the system stores it now. (getpwuid may answer from a cache.)
    static func loginShell() -> String? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/dscl")
        p.arguments = [".", "-read", "/Users/\(NSUserName())", "UserShell"]
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return ShellResolver.loginShell() }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        guard let r = text.range(of: "UserShell: ") else { return ShellResolver.loginShell() }
        return text[r.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum Setup {
    static func run(_ p: ArgumentParser) -> Int32 {
        let binary = AppSupport.installedBinary
        let current = System.loginShell()

        var config = Config()
        // When th is already the login shell, the real one is whatever an earlier setup saved.
        let real = ShellResolver.resolve([current, config.userShell, config.previousShell])
        config.previousShell = real
        if !(config.userShell.map(ShellResolver.isUsable) ?? false) { config.userShell = real }
        do { try config.save() } catch {
            Subcommands.printError("cannot save settings: \(error)")
            return 1
        }
        let shell = config.userShell ?? real
        print("✓ Your shell is \(shell)")

        if let hook = ShellHook.target(shell: shell, home: FileManager.default.homeDirectoryForCurrentUser, zdotdir: ProcessInfo.processInfo.environment["ZDOTDIR"]) {
            do {
                try ShellHook.install(hook.code, into: hook.file)
                print("✓ Added the hook to \(hook.file.path)")
            } catch { print("! Could not edit \(hook.file.path): \(error.localizedDescription). Recording still works.") }
        }

        if p.isSet("no-chsh") { print("Login shell left as it is (\(current ?? "unknown"))."); return 0 }
        if current == binary { print("✓ th is already your login shell"); return 0 }

        // A login shell that does not start locks the user out of every terminal, so try it first.
        guard selfTest(binary) else {
            Subcommands.printError("\(binary) did not pass its test, so your login shell was not changed")
            return 1
        }
        print("✓ \(binary) works")
        let shells = (try? String(contentsOfFile: "/etc/shells", encoding: .utf8)) ?? ""
        if !shells.split(separator: "\n").contains(Substring(binary)) {
            print("Adding \(binary) to /etc/shells (needs your password)")
            guard System.run("/usr/bin/sudo", ["/bin/sh", "-c", "printf '%s\\n' \"$1\" >> /etc/shells", "sh", binary]) else {
                Subcommands.printError("could not edit /etc/shells, so your login shell was not changed")
                return 1
            }
        }
        print("Changing your login shell (needs your password)")
        guard System.run("/usr/bin/chsh", ["-s", binary]), System.loginShell() == binary else {
            Subcommands.printError("your login shell was not changed. Try: chsh -s \(binary)")
            return 1
        }
        print("✓ th is your login shell. Open a new terminal window to start recording.")
        print("  To undo: th uninstall. If a terminal ever fails to open: chsh -s \(real)")
        return 0
    }

    /// Starts the binary the way a terminal does and checks that a shell answers and is recorded.
    static func selfTest(_ binary: String) -> Bool {
        guard access(binary, X_OK) == 0 else { return false }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("th-selftest-\(getpid())")
        defer { try? FileManager.default.removeItem(at: dir) }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var output = Data()
        var callbacks = PTYCapturer.Callbacks()
        callbacks.onOutput = { output.append($0) }
        let code = try? PTYCapturer().run(
            executable: binary, argv: ["th", "--shell", "/bin/sh", "-c", "echo th-$((40+2)); exit 7"],
            environment: { _ in
                var env = ProcessInfo.processInfo.environment
                for k in env.keys where k.hasPrefix("TH_") { env[k] = nil }
                env["TH_DATA_DIR"] = dir.path
                env["TH_CONFIG_DIR"] = dir.path
                return env
            }, callbacks: callbacks)
        guard code == 7, String(decoding: output, as: UTF8.self).contains("th-42"),
              let store = try? SessionStore(url: dir.appendingPathComponent("store.sqlite")) else { return false }
        return (try? store.recentSessions(limit: 1).first?.exitCode) == 7
    }
}
