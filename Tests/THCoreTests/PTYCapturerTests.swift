import Foundation
import Testing
@testable import THCore

@Suite struct PTYCapturerTests {
    private func run(_ script: String) throws -> (Int32, String) {
        var out = Data(), cb = PTYCapturer.Callbacks()
        cb.onOutput = { out.append($0) }
        let code = try PTYCapturer().run(executable: "/bin/sh", argv: ["sh", "-c", script], callbacks: cb)
        return (code, String(decoding: out, as: UTF8.self))
    }
    @Test func capturesOutputAndExitCode() throws {
        #expect(try run("printf hello; exit 7") == (7, "hello"))
    }
    @Test func childHasAControllingTerminal() throws {
        #expect(try run("test -t 0 && : </dev/tty && printf yes").1 == "yes")
    }
    @Test func reportsSignals() throws { #expect(try run("kill -TERM $$").0 == 143) }
    @Test func losesNothingOfLargeOutput() throws {
        let (code, out) = try run("seq 1 50000")
        #expect(code == 0 && out.hasSuffix("50000\r\n") && out.split(whereSeparator: \.isNewline).count == 50_000)
    }
    @Test func failedStartThrowsSoTheCallerCanFallBack() {
        #expect(throws: PTYError.self) { try PTYCapturer().run(executable: "/no/such/shell", argv: ["x"], callbacks: .init()) }
    }
}
