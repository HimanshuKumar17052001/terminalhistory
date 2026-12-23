import Foundation
import Testing
@testable import THCore

@Suite struct ShellHookTests {
    @Test func installIsRepeatableAndReversible() throws {
        let dir = TempDir(), rc = dir.file("dotfiles-zshrc"), link = dir.file(".zshrc")
        let original = "export A=1\n# mine\n"
        try Data(original.utf8).write(to: rc)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: rc)
        try ShellHook.install("echo hook", into: link)
        let once = try String(contentsOf: rc, encoding: .utf8)
        try ShellHook.install("echo hook", into: link)
        #expect(try String(contentsOf: rc, encoding: .utf8) == once)
        #expect(once.hasPrefix(original) && once.contains("echo hook"))
        #expect(try ShellHook.uninstall(from: link))
        #expect(try String(contentsOf: rc, encoding: .utf8) == original)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == rc.path)
    }
    @Test func removesVersion1Hook() {
        let old = "a\n\n# terminalhistory: cwd sidecar (do not edit, removed by th uninstall)\n[ x ]\ncase \"$SHELL\" in\n  */zsh)  y ;;\nesac\nb\n"
        #expect(ShellHook.remove(from: old) == "a\nb\n")
    }
    @Test(arguments: ["/bin/zsh", "/bin/bash"])
    func hookReportsDirectory(_ shell: String) throws {
        let dir = TempDir()
        let hook = try #require(ShellHook.target(shell: shell, home: dir.url))
        try ShellHook.install(hook.code, into: hook.file)
        let run = shell.hasSuffix("zsh") ? "setopt noclobber nounset; cd /usr; __th_precmd; __th_preexec 'my\ncmd'; (exit 3); __th_precmd; __th_precmd"
            : "set -o history -o noclobber -o nounset; cd /usr; __th_precmd; history -s 'my\ncmd'; (exit 3); __th_precmd; __th_precmd"
        var out = Data(), cb = PTYCapturer.Callbacks()
        cb.onOutput = { out.append($0) }
        _ = try PTYCapturer().run(executable: shell, argv: [shell, "-c", ". '\(hook.file.path)'; \(run)"], environment: { tty in
            ["TH_SESSION_DIR": dir.url.path, "TH_SESSION_TTY": tty, "PATH": "/usr/bin:/bin"]
        }, callbacks: cb)
        #expect(String(decoding: out, as: UTF8.self) == "")
        #expect(try String(contentsOf: dir.file("cwd"), encoding: .utf8) == "/usr\n")
        var log = CommandLog(sessionID: "S", hideSecrets: true)
        let commands = log.take(from: dir.url)
        #expect(commands.map(\.text) == ["my\ncmd"] && commands.first?.exitCode == 3 && commands.first?.cwd == "/usr")
        #expect(abs(Double(commands.first?.startedAt ?? 0) - Double(nowMS())) < 60_000)
        #expect(log.take(from: dir.url).isEmpty)
    }
}
