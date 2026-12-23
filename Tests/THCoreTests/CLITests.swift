import Foundation
import Testing
@testable import th
@testable import THCore

@Suite struct CLITests {
    @Test func parser() {
        let p = ArgumentParser(args: ["list", "--pinned", "ABC", "--limit", "5", "--format=txt", "--", "--x"])
        #expect(p.subcommand == "list" && p.isSet("pinned"))
        #expect(p.positional == ["ABC", "--x"] && p.flags["limit"] == "5" && p.flags["format"] == "txt")
        #expect(ArgumentParser(args: []).subcommand == nil)
    }

    @Test func invocation() {
        func parse(_ a: [String], inside: Bool = false, tty: Bool = true) -> Invocation { .parse(a, insideSession: inside, stdinIsTTY: tty) }
        let login = Invocation.shell(nil, args: [], loginName: true)
        #expect(parse(["-th"]) == login)
        #expect(parse(["-th"], inside: true) == login)
        #expect(parse(["/x/th"]) == login)
        #expect(parse(["th"], inside: true) == .command([]))
        #expect(parse(["th"], tty: false) == .command([]))
        #expect(parse(["th", "-l"]) == .shell(nil, args: ["-l"], loginName: false))
        #expect(parse(["th", "-c", "list"]) == .shell(nil, args: ["-c", "list"], loginName: false))
        #expect(parse(["th", "--shell", "/bin/sh", "--", "-c", "x"]) == .shell("/bin/sh", args: ["-c", "x"], loginName: true))
        #expect(parse(["th", "list"]) == .command(["list"]))
        #expect(parse(["th", "--version"]) == .command(["--version"]))
    }

    /// This check stands between a broken build and a user who cannot open a terminal.
    @Test func selfTestAcceptsOnlyAWorkingBinary() {
        #expect(Setup.selfTest(Self.binary))
        #expect(!Setup.selfTest("/bin/echo"))
        #expect(!Setup.selfTest("/no/such/file"))
    }

    private static let binary = Bundle(for: TempDir.self).bundleURL.deletingLastPathComponent().appendingPathComponent("th").path

    /// Runs the built program as a terminal does, isolated from the user's data.
    @Test func recordsThroughTheBuiltBinary() throws {
        let binary = Self.binary
        let dir = TempDir()
        func run(_ argv: [String]) throws -> (Int32, String) {
            var out = Data(), cb = PTYCapturer.Callbacks()
            cb.onOutput = { out.append($0) }
            let code = try PTYCapturer().run(executable: binary, argv: argv, environment: { _ in
                ["TH_DATA_DIR": dir.url.path, "TH_CONFIG_DIR": dir.url.path, "PATH": "/usr/bin:/bin", "HOME": dir.url.path, "SHELL": binary]
            }, callbacks: cb)
            return (code, String(decoding: out, as: UTF8.self))
        }
        #expect(try run(["th", "--shell", "/bin/sh", "-c", "echo rec-$SHELL; exit 4"]) == (4, "rec-/bin/sh\r\n"))
        // What editors and ssh do: not a session, and SHELL must be left alone.
        let (code, out) = try run(["th", "-c", "echo $SHELL; exit 6"])
        #expect(code == 6 && out.contains(binary))
        let sessions = try dir.store().recentSessions(limit: 9)
        #expect(sessions.count == 1 && sessions.first?.exitCode == 4)
        #expect(try run(["th", "search", "rec"]).1.contains("«rec»"))
        #expect(try run(["th", "nonsense"]).0 == 2)
        let id = try #require(sessions.first?.id)
        #expect(try run(["th", "delete"]).0 == 2)
        #expect(try run(["th", "delete", String(id.suffix(6)), id, "--yes"]) == (0, "deleted \(id)\r\n"))
        #expect(try run(["th", "delete", id, "--yes"]).0 == 1)
        #expect(try dir.store().recentSessions(limit: 9).isEmpty)
    }
}
