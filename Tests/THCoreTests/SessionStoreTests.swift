import Foundation
import SQLite3
import Testing
@testable import THCore

@Suite struct SessionStoreTests {
    @Test func storesSessionsAndCompressedEvents() throws {
        let dir = TempDir(), store = try dir.store()
        let s = makeSession("S1", status: .active, pid: 7)
        let text = String(repeating: "same ", count: 5000)
        try store.add(s, output: text, "")
        #expect(try store.session(id: "S1") == s)
        #expect(try store.events(sessionID: "S1").map(\.data) == [Data(text.utf8), Data()])
        let mode = try FileManager.default.attributesOfItem(atPath: store.url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }
    @Test func listsNewestFirstWithFilters() throws {
        let dir = TempDir(), store = try dir.store()
        for i in 0..<5 { try store.add(makeSession("S\(i)", startedAt: UInt64(i) * 1000, pinned: i == 0)) }
        #expect(try store.recentSessions(limit: 3).map(\.id) == ["S4", "S3", "S2"])
        #expect(try store.recentSessions(limit: 3, pinnedOnly: true).map(\.id) == ["S0"])
        #expect(try store.recentSessions(limit: 9, from: 1000, to: 3000).map(\.id) == ["S2", "S1"])
    }
    @Test func savingARecordingKeepsThePin() throws {
        let dir = TempDir(), store = try dir.store()
        var s = makeSession("S", status: .active)
        try store.record(s, events: [], finishedText: [], screen: ["one"])
        try store.setPinned("S", pinned: true)
        s.title = "t"
        try store.record(s, events: [], finishedText: [], screen: ["two"])
        #expect(try store.session(id: "S")?.pinned == true)
        #expect(try Search(store: store).query("one", limit: 1).isEmpty)
        #expect(try Search(store: store).query("two", limit: 1).count == 1)
    }
    @Test func resolvesPartialIDs() throws {
        let dir = TempDir(), store = try dir.store()
        try store.add(makeSession("01AAAX"))
        try store.add(makeSession("01AAAY"))
        #expect(try store.resolve("aaay").id == "01AAAY")
        #expect(throws: SessionStoreError.self) { try store.resolve("01A") }
        #expect(throws: SessionStoreError.self) { try store.resolve("%") }
    }
    @Test func onlyDeadRecordersAreMarkedCrashed() throws {
        let dir = TempDir(), store = try dir.store(), now = nowMS()
        try store.add(makeSession("LIVE", startedAt: now, status: .active, pid: getpid()))
        try store.add(makeSession("GONE", startedAt: now, status: .active, pid: 99_999_999), output: "a", "b")
        try store.add(makeSession("REUSED", startedAt: 1000, status: .active, pid: getpid()))
        try store.add(makeSession("LEGACY", startedAt: now - 48 * 3_600_000, status: .active))
        #expect(try store.markDeadSessionsCrashed() == 3)
        #expect(try store.session(id: "LIVE")?.status == .active)
        #expect(try store.session(id: "GONE")?.status == .crashed)
        #expect(try store.session(id: "GONE")?.endedAt == now + 1000)
    }
    @Test func erasedSessionsLeaveNothingInTheFiles() throws {
        let dir = TempDir(), store = try dir.store()
        let recorder = try dir.store()   // another terminal keeps the database open
        var s = makeSession("GONE", pinned: true)
        s.title = "zebratitle"
        try store.add(s, output: "zebraword and more\r\n")
        for i in 0..<20 { try recorder.add(makeSession("KEEP\(i)"), output: "other text \(i)\r\n") }
        func onDisk(_ word: String) throws -> Bool {
            try ["store.sqlite", "store.sqlite-wal"].contains { name in
                guard FileManager.default.fileExists(atPath: dir.file(name).path) else { return false }
                return try Data(contentsOf: dir.file(name)).range(of: Data(word.utf8)) != nil
            }
        }
        #expect(try onDisk("zebraword") && onDisk("zebratitle"))
        try store.erase(ids: ["GONE"])
        #expect(try !onDisk("zebra"))
        #expect(try store.events(sessionID: "GONE").isEmpty)
        #expect(try Search(store: store).query("zebraword", limit: 5).isEmpty)
        #expect(try Search(store: store).query("other", limit: 50).count == 20)
        try recorder.add(makeSession("LATER"), output: "still works")
    }
    @Test func erasesAllOrNothing() throws {
        let dir = TempDir(), store = try dir.store()
        try store.add(makeSession("DONE"))
        try store.add(makeSession("RUN", status: .active, pid: getpid()))
        #expect(throws: SessionStoreError.self) { try store.erase(ids: ["DONE", "RUN"]) }
        #expect(throws: SessionStoreError.self) { try store.erase(ids: ["DONE", "MISSING"]) }
        #expect(try store.recentSessions(limit: 9).count == 2)
    }
    @Test func migratesVersion1() throws {
        let dir = TempDir()
        var db: OpaquePointer?
        sqlite3_open(dir.file("store.sqlite").path, &db)
        let v1 = """
        CREATE TABLE sessions (id TEXT PRIMARY KEY, started_at INTEGER NOT NULL, ended_at INTEGER, shell TEXT NOT NULL, cwd_initial TEXT NOT NULL,
          cwd_final TEXT, host TEXT NOT NULL, status TEXT NOT NULL, exit_code INTEGER, pinned INTEGER NOT NULL DEFAULT 0, title TEXT,
          bytes_in INTEGER NOT NULL DEFAULT 0, bytes_out INTEGER NOT NULL DEFAULT 0);
        CREATE TABLE events (session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE, seq INTEGER NOT NULL, ts INTEGER NOT NULL,
          direction TEXT NOT NULL, data BLOB NOT NULL, PRIMARY KEY (session_id, seq));
        CREATE VIRTUAL TABLE events_fts USING fts5(data, content='', tokenize='unicode61');
        CREATE TABLE meta ( key TEXT PRIMARY KEY, value TEXT NOT NULL );
        CREATE TRIGGER events_ai AFTER INSERT ON events BEGIN INSERT INTO events_fts(rowid, data) VALUES (new.rowid, CAST(new.data AS TEXT)); END;
        CREATE TRIGGER events_ad AFTER DELETE ON events BEGIN DELETE FROM events_fts WHERE rowid = old.rowid; END;
        INSERT INTO sessions(id,started_at,shell,cwd_initial,host,status,pinned) VALUES('OLD',5,'/bin/zsh','/','h','exited',1);
        INSERT INTO events VALUES('OLD',0,5,'out',CAST('kept text' AS BLOB)), ('ORPHAN',0,5,'out',CAST('x' AS BLOB));
        """
        #expect(sqlite3_exec(db, v1, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(db)
        for _ in 0..<2 {    // opening again must not migrate again
            let store = try dir.store()
            #expect(try store.session(id: "OLD")?.pinned == true)
            #expect(try store.events(sessionID: "OLD").first?.data == Data("kept text".utf8))
            #expect(try Search(store: store).query("kept", limit: 5).count == 1)
        }
        let store = try dir.store()
        try store.deleteSessions(ids: ["OLD"])
        #expect(try store.session(id: "OLD") == nil)
    }
    @Test func manyProcessesCanOpenANewDatabaseAtOnce() async throws {
        let dir = TempDir(), url = dir.file("store.sqlite")
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<8 { group.addTask { try SessionStore(url: url).add(makeSession("S\(i)"), output: "x") } }
            try await group.waitForAll()
        }
        #expect(try dir.store().recentSessions(limit: 20).count == 8)
    }
}
