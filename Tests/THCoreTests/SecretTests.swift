import Foundation
import Testing
@testable import THCore

// Made up, and joined from pieces so that secret scanners do not report this file.
private let body = "a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6q7R8"
private let github = "ghp" + "_" + body

@Suite struct SecretScannerTests {
    @Test(arguments: [
        ("export GITHUB_TOKEN=\(github)", "export GITHUB_TOKEN=****************************************"),
        ("echo \(github) x", "echo ghp_************************************ x"),
        ("DB_PASSWORD=hunter2 ./run", "DB_PASSWORD=******* ./run"),
        ("DB_PASSWORD='two words' ./run", "DB_PASSWORD='*********' ./run"),
        ("  \"client_secret\": \"abcdef\",", "  \"client_secret\": \"******\","),
        ("  password: hunter2", "  password: *******"),
        ("tool --password correcthorse -v", "tool --password ************ -v"),
        ("tool --api-key=abc -v", "tool --api-key=*** -v"),
        ("psql postgres://me:s3cret@db.local/app", "psql postgres://me:******@db.local/app"),
        ("Authorization: Bearer \(body)", "Authorization: Bearer ************************************"),
        ("curl 'https://x.test/?token=abc123&page=2'", "curl 'https://x.test/?token=******&page=2'"),
    ])
    func hides(_ line: String, _ expected: String) { #expect(SecretScanner.mask(line) == expected) }

    @Test(arguments: [
        "git commit -m 'token refresh'", "max_tokens=4096", "PWD=/Users/me/code", "Password: ", "Enter password:",
        "let token: String", "token = parser.next()", "token: expired", "  --token string   Bearer token", "--password PASSWORD",
        "PASSWORD=$OTHER", "PASSWORD=${OTHER}", "password=<your password>", "if token == nil {", "Token::new()",
        "http://localhost:3000/a@b", "class=\"sk-loading-spinner-large-dots\"", "git@github.com:me/repo.git", "tokens: 1532",
        "basic understanding of things", "ssh-keygen -t ed25519", "commit 3f2a9c1be0d7748812aa93cc01fe5a77b1c2d3e4",
    ])
    func leavesAlone(_ line: String) { #expect(SecretScanner.mask(line) == line) }
}

@Suite struct SecretFilterTests {
    /// Feeds `chunks` and returns everything that would be saved. Checks that nothing waits forever.
    private func save(_ chunks: [Data], columns: Int = 80, takeEach: Bool = true) -> Data {
        var f = SecretFilter(), out = Data()
        f.add(Event(seq: 0, ts: 0, direction: .meta, data: Data(#"{"kind":"size","cols":\#(columns),"rows":24}"#.utf8)))
        func keep(_ e: [Event]) { for x in e where x.direction == .out { out.append(x.data) } }
        for c in chunks {
            f.add(Event(seq: 0, ts: 0, direction: .out, data: c))
            if takeEach { keep(f.take()) }
        }
        keep(f.take(all: true))
        return out
    }
    private func text(_ d: Data) -> String { String(decoding: d, as: UTF8.self) }
    private func bytes(_ s: String) -> [Data] { s.utf8.map { Data([$0]) } }

    @Test func findsSecretsCutAnywhere() {
        let s = "$ env\r\nTOKEN=\(github)\r\nHOME=/x\r\n$ "
        let expected = "$ env\r\nTOKEN=\(String(repeating: "*", count: 40))\r\nHOME=/x\r\n$ "
        let all = Data(s.utf8)
        for cut in 0...all.count { #expect(text(save([Data(all.prefix(cut)), Data(all.dropFirst(cut))])) == expected) }
        #expect(text(save(bytes(s))) == expected)
    }
    @Test func seesThroughColours() {
        let out = text(save(bytes("ghp_\u{1B}[31m\(body.prefix(18))\u{1B}[0m\(body.dropFirst(18))\r\n")))
        #expect(out == "ghp_\u{1B}[31m\(String(repeating: "*", count: 18))\u{1B}[0m\(String(repeating: "*", count: 18))\r\n")
    }
    /// zsh-syntax-highlighting draws the whole word again after every key.
    @Test func hidesEveryRedrawWhileTyping() {
        var s = "$ "
        let command = "export GITHUB_TOKEN=\(github)"
        for n in 1...command.count {
            s += String(repeating: "\u{08}", count: n - 1) + "\u{1B}[4m" + command.prefix(n) + "\u{1B}[24m"
        }
        let out = text(save(bytes(s + "\r\n"), columns: 200))
        for n in 3...body.count { #expect(!out.contains(body.prefix(n))) }
        #expect(out.utf8.count == s.utf8.count + 2)
    }
    @Test func hidesTypingThatWrapsInANarrowWindow() {
        // zsh moves to the next row by printing a space and going back.
        let line = Array("$ export GITHUB_TOKEN=\(github)")
        var s = ""
        for (i, c) in line.enumerated() { s.append(c); if (i + 1) % 20 == 0 { s += " \r" } }
        let out = text(save(bytes(s + "\r\n"), columns: 20))
        #expect(!out.contains("a1B2") && !out.contains("k1L2") && !out.contains("q7R8") && out.contains("GITHUB_"))
    }
    @Test func keepsEarlierSecretWhenTheLineIsReplaced() {
        #expect(text(save(bytes("API_KEY=abc123\r\u{1B}[Kdone\r\n"))) == "API_KEY=******\r\u{1B}[Kdone\r\n")
    }
    @Test func hidesWindowTitles() {
        let out = text(save(bytes("\u{1B}]2;echo \(github)\u{07}\u{1B}]2;echo ghp_a1B\u{1B}\\ok\r\n")))
        #expect(!out.contains("a1B") && out.contains("ok"))
    }
    @Test func hidesPrivateKeys() {
        let begin = "-----BEGIN OPENSSH " + "PRIVATE KEY-----", end = "-----END OPENSSH " + "PRIVATE KEY-----"
        let out = text(save(bytes("\(begin)\r\nb3BlbnNzaC1r\r\nQyNTUxOQAAACD=\r\n\(end)\r\nhello\r\n")))
        #expect(out == "\(begin)\r\n************\r\n**************\r\n\(end)\r\nhello\r\n")
        // Cut short by `head`: later output must not stay hidden.
        #expect(text(save(bytes("\(begin)\r\nb3BlbnNzaC1r\r\nme@mac %\r\nhello\r\n"))).hasSuffix("me@mac %\r\nhello\r\n"))
    }
    @Test func longLinesAreNotHeldBackForever() {
        let long = String(repeating: "x", count: 65_500) + " " + github + String(repeating: " y", count: 40_000)
        let data = Data(long.utf8)
        let out = text(save(stride(from: 0, to: data.count, by: 1000).map { Data(data[$0..<min($0 + 1000, data.count)]) }))
        #expect(!out.contains(body) && out.count == long.count)
        var f = SecretFilter(), saved = 0
        for i in 0..<30_000 { f.add(Event(seq: 0, ts: 0, direction: .out, data: Data("\rprogress \(i) of 30000 and some more words here".utf8))); saved += f.take().count }
        #expect(saved > 0)
    }
    /// Whatever the output, only secrets may change, and never the length.
    @Test func ordinaryOutputIsUntouched() {
        var g = SystemRandomNumberGenerator()
        let parts = ["hello ", "wörld 世界 👍🏽 ", "\r\n", "\r", "\u{08}\u{08}", "\u{1B}[31m", "\u{1B}[K", "\u{1B}[3D", "\u{1B}[2C", "\u{1B}[A", "\u{1B}[5;9H", "\u{1B}[2P", "\u{1B}[3@",
                     "\u{1B}[1K", "\u{1B}[2X", "\u{1B}[?1049h", "\u{1B}[?1049l", "\t", "\u{1B}]0;title\u{07}", "\u{1B}(B", "\u{1B}P1$r\u{1B}\\", "\u{1B}M", "\u{1B}[B", "\u{1B}[12G", "x=1 "]
        for _ in 0..<300 {
            let all = Data((0..<120).map { _ in parts.randomElement(using: &g)! }.joined().utf8)
            var chunks: [Data] = [], i = 0
            while i < all.count { let n = Int.random(in: 1...40, using: &g); chunks.append(Data(all[i..<min(i + n, all.count)])); i += n }
            #expect(save(chunks, columns: 20) == all)
        }
    }
    @Test func typedKeysAreHiddenToo() {
        var f = SecretFilter()
        for (i, c) in "TOKEN=abX\u{7F}c123\r".utf8.enumerated() { f.add(Event(seq: 0, ts: UInt64(i), direction: .in, data: Data([c]))) }
        let events = f.take()
        #expect(text(events.reduce(Data()) { $0 + $1.data }) == "TOKEN=***\u{7F}****\r")
        #expect(events.map(\.ts) == Array(0..<UInt64(events.count)))
    }
}

@Suite struct SecretRecordingTests {
    private func record(hide: Bool, fail: Bool = false) throws -> (session: Session, everything: String, found: Int) {
        let dir = TempDir()
        let r = SessionRecorder(shell: "/bin/sh", cwd: "/", host: "test", pending: PendingLog(directory: dir.file("wal")), hideSecrets: hide) {
            if fail { throw SessionStoreError.openFailed("test") }
            return try dir.store()
        }
        r.start()
        r.appendInput(Data("export TOKEN=\(github)\r".utf8), hidden: false)
        r.appendOutput(Data("$ export TOKEN=\(github)\r\n$ echo hi\r\nhi\r\n$ ".utf8))
        r.finish(exitCode: 0)
        var files = ""
        if fail { for f in PendingLog(directory: dir.file("wal")).files() { files += try String(contentsOf: f, encoding: .utf8) } }
        let store = try dir.store()
        if fail { PendingLog(directory: dir.file("wal")).merge(into: store) }
        let s = try #require(try store.session(id: r.sessionID))
        let events = try store.events(sessionID: s.id)
        #expect(events.map(\.seq) == Array(0..<events.count))
        let data = events.map { String(decoding: $0.data, as: UTF8.self) }.joined()
        #expect(data.contains("echo hi\r\nhi\r\n$ "))
        #expect(try Search(store: store).query("echo hi", limit: 5).count == 1)
        return (s, data + files, try Search(store: store).query("a1B2c3D4e5", limit: 5).count)
    }
    @Test(arguments: [false, true]) func secretsAreNowhereInTheDatabase(fail: Bool) throws {
        let r = try record(hide: true, fail: fail)
        #expect(!r.everything.contains(body) && r.found == 0)
        #expect(!r.everything.contains(Data(body.utf8).base64EncodedString().prefix(20)))
        #expect(r.session.title == "export TOKEN=" + String(repeating: "*", count: 40))
    }
    @Test func canBeTurnedOff() throws {
        let r = try record(hide: false)
        #expect(r.everything.contains(body) && r.found == 1)
    }
}
