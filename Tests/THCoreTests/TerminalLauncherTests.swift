import Foundation
import Testing
@testable import THCore

@Suite struct TerminalLauncherTests {
    private func commands(_ name: String) -> [LaunchCommand] {
        TerminalLauncherRegistry().launcher(for: name)?.commands(scriptPath: "/tmp/r.command") ?? []
    }
    @Test func appleScriptTerminalsFallBackToOpen() {
        for (name, app, verb) in [("terminal", "Terminal", "do script"), ("iterm", "iTerm", "create window with default profile command")] {
            let c = commands(name)
            #expect(c.count == 2 && c[0].executable == "/usr/bin/osascript")
            #expect(c[0].arguments.contains { $0.contains(verb) && $0.contains("/bin/sh /tmp/r.command") })
            #expect(c[1] == LaunchCommand(executable: "/usr/bin/open", arguments: ["-a", app, "/tmp/r.command"]))
        }
    }
    @Test func otherTerminals() {
        #expect(commands("warp") == [LaunchCommand(executable: "/usr/bin/open", arguments: ["-a", "Warp", "/tmp/r.command"])])
        #expect(commands("ghostty").first?.arguments.suffix(3) == ["-e", "/bin/sh", "/tmp/r.command"])
        #expect(commands("/opt/term -e {script} -x").first?.arguments.last?.contains("(/opt/term -e /tmp/r.command -x)") == true)
        #expect(commands("nonsense").isEmpty)
    }
    @Test func failureIsReported() {
        struct Broken: TerminalLauncher {
            let name = "broken"
            func commands(scriptPath: String) -> [LaunchCommand] { [LaunchCommand(executable: "/usr/bin/false", arguments: [])] }
        }
        #expect(throws: LaunchError.self) { try Broken().launch(scriptPath: "/x") }
    }
}
