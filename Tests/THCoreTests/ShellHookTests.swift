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
        let run = shell.hasSuffix("zsh") ? "cd /usr; __th_preexec 'my cmd'; __th_precmd" : "cd /usr; __th_precmd"
        var out = Data(), cb = PTYCapturer.Callbacks()
        cb.onOutput = { out.append($0) }
        _ = try PTYCapturer().run(executable: shell, argv: [shell, "-c", ". '\(hook.file.path)'; \(run)"], environment: { tty in
            ["TH_SESSION_DIR": dir.url.path, "TH_SESSION_TTY": tty, "PATH": "/usr/bin:/bin"]
        }, callbacks: cb)
        #expect(String(decoding: out, as: UTF8.self) == "")
        #expect(try String(contentsOf: dir.file("cwd"), encoding: .utf8) == "/usr\n")
        if shell.hasSuffix("zsh") { #expect(try String(contentsOf: dir.file("cmd"), encoding: .utf8) == "my cmd\n") }
    }
}
