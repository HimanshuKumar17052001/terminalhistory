import Darwin
import Foundation
import THCore

enum Uninstall {
    static func run(_ p: ArgumentParser) -> Int32 {
        let config = Config(), fm = FileManager.default
        let binary = AppSupport.installedBinary, app = "/Applications/TerminalHistory.app"
        let shell = ShellResolver.resolve([config.previousShell, config.userShell])
        let yes = p.isSet("yes", "y")
        func confirm(_ question: String) -> Bool {
            print("\(question) [y/N] ", terminator: "")
            fflush(stdout)
            return ["y", "yes"].contains(readLine()?.lowercased() ?? "")
        }
        func report(_ ok: Bool, _ done: String, _ failed: String) { print(ok ? "✓ \(done)" : "! \(failed)") }

        if !yes {
            guard isatty(STDIN_FILENO) != 0 else { Subcommands.printError("pass --yes to uninstall without questions"); return 2 }
            guard confirm("Make \(shell) your login shell again and remove TerminalHistory?") else { return 1 }
        }

        if System.loginShell().map(ShellResolver.isTH) ?? true {
            print("Changing your login shell to \(shell) (needs your password)")
            _ = System.run("/usr/bin/chsh", ["-s", shell])
            // Removing the binary while it is still the login shell would lock the user out.
            guard let now = System.loginShell(), !ShellResolver.isTH(now) else {
                Subcommands.printError("your login shell is still th, so nothing was removed. Run: chsh -s \(shell)  and try again")
                return 1
            }
        }
        print("✓ Login shell is \(System.loginShell() ?? shell)")

        let home = fm.homeDirectoryForCurrentUser
        var files = [".zshrc", ".bashrc", ".bash_profile", ".bash_login", ".profile", ".config/fish/config.fish"].map { home.appendingPathComponent($0) }
        if let z = ProcessInfo.processInfo.environment["ZDOTDIR"], !z.isEmpty { files.append(URL(fileURLWithPath: z).appendingPathComponent(".zshrc")) }
        for f in files {
            do { if try ShellHook.uninstall(from: f) { print("✓ Removed the hook from \(f.path)") } } catch {
                print("! Could not edit \(f.path): \(error.localizedDescription)")
            }
        }

        if fm.fileExists(atPath: app) {
            // Only the app itself can remove its login item.
            _ = System.run(app + "/Contents/MacOS/TerminalHistory", ["--unregister-login-item"])
            _ = System.run("/usr/bin/pkill", ["-x", "TerminalHistory"])
            try? fm.removeItem(atPath: app)
            report(!fm.fileExists(atPath: app), "Removed \(app)", "Could not remove \(app)")
        }

        let listed = ((try? String(contentsOfFile: "/etc/shells", encoding: .utf8)) ?? "").split(separator: "\n").contains(Substring(binary))
        if listed && (yes || confirm("Remove th from /etc/shells? This needs your password.")) {
            // The new list goes through a temporary file, and is written in place to keep owner and mode.
            let script = "t=$(mktemp) && { grep -vxF -- \"$1\" /etc/shells > \"$t\"; [ -s \"$t\" ]; } && cat \"$t\" > /etc/shells; r=$?; rm -f \"$t\"; exit $r"
            report(System.run("/usr/bin/sudo", ["/bin/sh", "-c", script, "sh", binary]), "Removed th from /etc/shells", "Could not edit /etc/shells")
        }

        if p.isSet("purge") || (!yes && confirm("Delete all recorded sessions and settings? This cannot be undone.")) {
            for d in [AppSupport.url(), AppSupport.configDirectory(), home.appendingPathComponent("Library/Logs/TerminalHistory")] where fm.fileExists(atPath: d.path) {
                try? fm.removeItem(at: d)
                report(!fm.fileExists(atPath: d.path), "Deleted \(d.path)", "Could not delete \(d.path)")
            }
        } else {
            print("  Your sessions are still in \(AppSupport.url().path)")
        }
        try? fm.removeItem(atPath: binary)
        report(!fm.fileExists(atPath: binary), "Removed \(binary)", "Could not remove \(binary)")
        return 0
    }
}
