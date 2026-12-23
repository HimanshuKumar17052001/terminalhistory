import Foundation
import SQLite3
import Testing
@testable import THCore

@Suite struct CommandTests {
    private func parse(_ log: inout CommandLog, _ fields: String...) -> [Command] { log.parse(Data(fields.map { $0 + "\0" }.joined().utf8)) }

    @Test func pairsStartsWithEnds() {
        var log = CommandLog(sessionID: "S", hideSecrets: true)
        #expect(parse(&log, "S", "1", "10.5", "/a", "zsh").first?.endedAt == nil)
        // A shell inside the shell reports to the same file.
        let inner = parse(&log, "S", "2", "11", "/b", "false", "E", "2", "12,25", "1")
        #expect(inner == [Command(sessionID: "S", seq: 1, startedAt: 11_000, endedAt: 12_250, exitCode: 1, cwd: "/b", text: "false")])
        let outer = parse(&log, "junk", "E", "1", "20", "0", "E", "1", "21", "0", "S", "1", "x")
        #expect(outer == [Command(sessionID: "S", seq: 0, startedAt: 10_500, endedAt: 20_000, exitCode: 0, cwd: "/a", text: "zsh")])
    }
    @Test func hidesSecretsAndReplays() {
        var log = CommandLog(sessionID: "S", hideSecrets: true)
        let found = parse(&log, "S", "1", "1", "/", "true\nexport API_TOKEN=abcdef123456789\n", "S", "1", "2", "/", "/tmp/th-replay-X.command", "S", "1", "3", "/", "  ")
        #expect(found.map(\.text) == ["true\nexport API_TOKEN=***************"])
        var open = CommandLog(sessionID: "S", hideSecrets: false)
        #expect(parse(&open, "S", "1", "1", "/", "API_TOKEN=abcdef123456789").first?.text == "API_TOKEN=abcdef123456789")
    }
    @Test func findsByWordFolderResultAndTime() throws {
        let dir = TempDir(), store = try dir.store()
        func c(_ seq: Int, _ text: String, _ cwd: String, _ code: Int32?) -> Command {
            Command(sessionID: "S", seq: seq, startedAt: UInt64(seq) * 1000, endedAt: nil, exitCode: code, cwd: cwd, text: text)
        }
        try store.importSession(makeSession("S"), events: [], commands: [
            c(1, "docker build .", "/code/api", 1), c(2, "docker ps", "/code/api/sub", 0), c(3, "echo 100%_done\\", "/code/api2", 0), c(4, "sleep 9", "/", nil),
        ])
        func seqs(_ q: String = "", failed: Bool = false, dirs: [String] = [], from: UInt64 = 0) throws -> [Int] {
            try store.commands(matching: q, failedOnly: failed, directories: dirs, from: from, limit: 9).map(\.seq)
        }
        #expect(try seqs() == [4, 3, 2, 1])
        #expect(try seqs("BUILD dock") == [1])
        #expect(try seqs("%_") == [3] && seqs("_d") == [3] && seqs("done\\") == [3])
        #expect(try seqs(failed: true) == [1])
        #expect(try seqs(dirs: ["/code/api"]) == [2, 1] && seqs(dirs: ["/"]) == [4, 3, 2, 1])
        #expect(try seqs(from: 3000) == [4, 3])
        try store.erase(ids: ["S"])
        #expect(try seqs().isEmpty)
    }
    @Test func addsCommandsToAVersion2Database() throws {
        let dir = TempDir()
        try dir.store().add(makeSession("OLD"), output: "kept text")
        var db: OpaquePointer?
        sqlite3_open(dir.file("store.sqlite").path, &db)
        #expect(sqlite3_exec(db, "DROP TABLE commands; UPDATE meta SET value='2' WHERE key='schema_version'", nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)
        let store = try dir.store()
        #expect(try store.commands(limit: 5).isEmpty)
        #expect(try Search(store: store).query("kept", limit: 5).count == 1)
        #expect(try store.metaValue("schema_version") == "3")
    }
    @Test func printsOnOneLine() {
        let c = Command(sessionID: "S", seq: 0, startedAt: 0, cwd: "/", text: "for i in 1\ndo\techo \u{1B}[31m\ndone")
        #expect(SessionFormat.oneLine(c) == "for i in 1 ⏎ do echo [31m ⏎ done")
    }
}
