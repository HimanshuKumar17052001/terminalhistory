import Foundation
import Testing
@testable import THCore

@Suite struct SessionRecorderTests {
    private func recorder(_ dir: TempDir, fail: Bool = false) -> SessionRecorder {
        SessionRecorder(shell: "/bin/sh", cwd: "/", host: "test", pending: PendingLog(directory: dir.file("wal"))) {
            if fail { throw SessionStoreError.openFailed("test") }
            return try dir.store()
        }
    }
    private func all(_ store: SessionStore, _ id: String, _ d: EventDirection) throws -> String {
        String(decoding: try store.events(sessionID: id).filter { $0.direction == d }.reduce(Data()) { $0 + $1.data }, as: UTF8.self)
    }

    @Test func recordsOutputInputAndExit() throws {
        let dir = TempDir(), r = recorder(dir)
        r.start()
        for c in "git sx\u{7F}tatus\r" { r.appendInput(Data(String(c).utf8), hidden: false) }
        r.appendOutput(Data("clean\r\n".utf8))
        r.appendInput(Data("hunter2\r".utf8), hidden: true)
        r.finish(exitCode: 3)
        let store = try dir.store(), s = try #require(try store.session(id: r.sessionID))
        #expect(s.title == "git status" && s.status == .exited && s.exitCode == 3 && s.lines == 1)
        #expect(try all(store, s.id, .out) == "clean\r\n")
        #expect(try !all(store, s.id, .in).contains("hunter2"))
        #expect(!FileManager.default.fileExists(atPath: r.sessionDirectory.path))
    }
    @Test func hookFilesWin() throws {
        let dir = TempDir(), r = recorder(dir)
        r.appendInput(Data("cd Dev\t\r".utf8), hidden: false)
        try Data("/tmp/x y\n".utf8).write(to: r.sessionDirectory.appendingPathComponent("cwd"))
        try Data("S\01\05\0/\0cd Developer\0".utf8).write(to: r.sessionDirectory.appendingPathComponent("commands"))
        r.finish(exitCode: 0)
        let s = try dir.store().session(id: r.sessionID)
        #expect(s?.title == "cd Developer" && s?.cwdFinal == "/tmp/x y")
    }
    @Test func skipsReplaysEvenWhenMarkersAreSplit() throws {
        let dir = TempDir(), r = recorder(dir)
        for b in Data("a".utf8) + SessionReplayer.unrecorded(Data("OLD".utf8)) + Data("b".utf8) { r.appendOutput(Data([b])) }
        r.finish(exitCode: 0)
        #expect(try all(dir.store(), r.sessionID, .out) == "ab")
    }
    @Test func databaseFailureLosesNothing() throws {
        let dir = TempDir(), r = recorder(dir, fail: true), pending = PendingLog(directory: dir.file("wal"))
        r.start()
        try Data("S\01\05\0/\0make precious\0E\01\07\02\0".utf8).write(to: r.sessionDirectory.appendingPathComponent("commands"))
        r.appendOutput(Data("precious\r\n".utf8))
        r.finish(exitCode: 0)
        #expect(pending.files().count == 1)
        let store = try dir.store()
        #expect(pending.merge(into: store) == 0)
        #expect(try all(store, r.sessionID, .out) == "precious\r\n")
        #expect(try Search(store: store).query("precious", limit: 1).count == 1)
        #expect(try store.commands(failedOnly: true, limit: 5).map(\.text) == ["make precious"])
        #expect(pending.files().isEmpty)
    }
}
