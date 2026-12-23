import Foundation
import Testing
@testable import THCore

@Suite struct SessionReplayerTests {
    @Test func dropsWhatWouldDisturbTheNewTerminal() {
        var s = ReplaySanitizer()
        let bad = "\u{1B}[6n\u{1B}[c\u{1B}]11;?\u{7}\u{1B}[?2004h\u{1B}[?1000h\u{1B}[>1u\u{1B}[3J\u{1B}]0;t\u{7}\u{1B}]52;c;eA==\u{7}\u{1B}P+q\u{1B}\\\u{7}\u{1B}c"
        #expect(s.process(Data((bad + "\u{1B}[31mred\u{1B}[0m\r\n\u{1B}[?1049hvim\u{1B}[?1049lé").utf8)) == Data("\u{1B}[31mred\u{1B}[0m\r\né".utf8))
    }

    /// Runs the real script on a real terminal, with bytes that a shell could misread.
    @Test func scriptPrintsExactBytesThenStartsShellInDirectory() throws {
        let dir = TempDir(), store = try dir.store()
        let cwd = dir.file("it's a \"dir\" $HOME")
        try FileManager.default.createDirectory(at: cwd, withIntermediateDirectories: true)
        let text = "100% \\033 \\n 'q' \"$HOME\" `id` \u{1B}[31mred\u{1B}[0m é"
        try store.add(makeSession("S"), output: text)
        let shell = dir.file("fakeshell")
        #expect(FileManager.default.createFile(atPath: shell.path, contents: Data("#!/bin/sh\necho \"SHELL:$1:$(pwd)\"\n".utf8), attributes: [.posixPermissions: 0o755]))
        let script = dir.file("replay.command")
        try Data(SessionReplayer(store: store).replayScript(for: "S", shellPath: shell.path, cwdFinal: cwd.path, thPath: "/nonexistent").utf8).write(to: script)
        var out = Data()
        var cb = PTYCapturer.Callbacks()
        cb.onOutput = { out.append($0) }
        #expect(try PTYCapturer().run(executable: "/bin/sh", argv: ["sh", script.path], callbacks: cb) == 0)
        let s = String(decoding: out, as: UTF8.self)
        #expect(s.contains(text))
        #expect(s.contains("end of session S"))
        #expect(s.contains("SHELL:-l:") && s.contains("it's a \"dir\" $HOME"))
        #expect(!FileManager.default.fileExists(atPath: script.path))
    }
    @Test func zshLineMarksDoNotDependOnWidth() {
        let mark = "\u{1B}[1m\u{1B}[7m%\u{1B}[27m\u{1B}[1m\u{1B}[0m" + String(repeating: " ", count: 99) + "\r \r"
        let text = mark + "$ é\r\n" + mark + "$ printf x\r\nx" + mark + "$ 100%\r\n"
        #expect(SessionReplayer.removingZshLineMarks(Data(text.utf8)) == Data("$ é\r\n$ printf x\r\nx\r\n$ 100%\r\n".utf8))
    }
    @Test func missingSessionThrows() throws {
        let dir = TempDir(), store = try dir.store()
        #expect(throws: SessionStoreError.self) { try SessionReplayer(store: store).output(for: "X") }
    }
}
