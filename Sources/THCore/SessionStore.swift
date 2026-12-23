import Darwin
import Foundation
import SQLite3

public enum SessionStatus: String, Codable { case active, exited, crashed }
public enum EventDirection: String, Codable { case `in`, out, meta }

public struct Session: Equatable, Codable, Identifiable {
    public var id: String
    public var startedAt: UInt64
    public var endedAt: UInt64?
    public var shell: String
    public var cwdInitial: String
    public var cwdFinal: String?
    public var host: String
    public var status: SessionStatus
    public var exitCode: Int32?
    public var pinned: Bool
    public var title: String?
    public var bytesIn: Int64
    public var bytesOut: Int64
    public var lines: Int64 = 0
    /// Process id of the recorder, used to notice sessions that died without saying so.
    public var pid: Int32?
}

public struct Event: Equatable, Codable {
    public var seq: Int
    public var ts: UInt64
    public var direction: EventDirection
    public var data: Data
}

/// Payload of `.meta` events.
public struct SessionMeta: Codable, Equatable {
    public enum Kind: String, Codable { case size, cwd, exit }
    public var kind: Kind
    public var cols: Int?
    public var rows: Int?
    public var path: String?
    public var code: Int32?
}

public struct SearchResult: Equatable, Identifiable {
    public var id: String { sessionID }
    public let sessionID: String
    public let snippet: String
    public let startedAt: UInt64
    public let title: String?
}

public enum SessionStoreError: Error, CustomStringConvertible {
    case openFailed(String), sql(String), newerSchema(Int), notFound(String), ambiguous(String), running(String)
    public var description: String {
        switch self {
        case .openFailed(let m): return "cannot open the session database: \(m)"
        case .sql(let m): return "database error: \(m)"
        case .newerSchema(let v): return "the database was written by a newer version (schema \(v))"
        case .notFound(let id): return "no such session: \(id)"
        case .ambiguous(let id): return "'\(id)' matches more than one session"
        case .running(let id): return "session \(id) is still running. Close its window first"
        }
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public final class SessionStore {
    public static let schemaVersion = 3
    private var db: OpaquePointer?
    public let url: URL

    public init(url: URL, busyTimeoutMS: Int32 = 3000) throws {
        self.url = url
        let rc = sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard rc == SQLITE_OK else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "code \(rc)"
            close()
            throw SessionStoreError.openFailed(message)
        }
        do {
            sqlite3_busy_timeout(db, busyTimeoutMS)
            // Sessions hold whatever was on screen, so only the owner may read them.
            chmod(url.path, 0o600)
            try enableWAL(timeoutMS: busyTimeoutMS)
            try exec("PRAGMA synchronous = NORMAL")
            try exec("PRAGMA foreign_keys = ON")
            try migrate()
        } catch {
            close()
            throw error
        }
    }

    /// SQLite ignores the busy timeout for this switch, so several terminals opening
    /// a new database together would fail without retrying.
    private func enableWAL(timeoutMS: Int32) throws {
        let deadline = Date().addingTimeInterval(Double(timeoutMS) / 1000)
        while true {
            let rc = sqlite3_exec(db, "PRAGMA journal_mode = WAL", nil, nil, nil)
            if rc == SQLITE_OK { return }
            guard rc == SQLITE_BUSY, Date() < deadline else { throw error() }
            usleep(UInt32.random(in: 2_000...20_000))
        }
    }

    deinit { close() }

    public func close() {
        sqlite3_close_v2(db)
        db = nil
    }

    // MARK: - SQL helpers

    private enum Value { case text(String?), int(Int64?), blob(Data) }

    private struct Row {
        let stmt: OpaquePointer
        func isNull(_ i: Int32) -> Bool { sqlite3_column_type(stmt, i) == SQLITE_NULL }
        func text(_ i: Int32) -> String { sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "" }
        func optionalText(_ i: Int32) -> String? { isNull(i) ? nil : text(i) }
        func int(_ i: Int32) -> Int64 { sqlite3_column_int64(stmt, i) }
        func time(_ i: Int32) -> UInt64 { UInt64(max(0, int(i))) }
        func blob(_ i: Int32) -> Data {
            guard let p = sqlite3_column_blob(stmt, i) else { return Data() }
            return Data(bytes: p, count: Int(sqlite3_column_bytes(stmt, i)))
        }
    }

    private func error() -> SessionStoreError { .sql(db.map { String(cString: sqlite3_errmsg($0)) } ?? "closed") }

    private func exec(_ sql: String) throws {
        guard db != nil, sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error() }
    }

    @discardableResult
    private func query<T>(_ sql: String, _ values: [Value] = [], _ map: (Row) throws -> T) throws -> [T] {
        var stmt: OpaquePointer?
        guard db != nil, sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw error() }
        defer { sqlite3_finalize(stmt) }
        for (n, v) in values.enumerated() {
            let i = Int32(n + 1)
            switch v {
            case .text(let s?): sqlite3_bind_text(stmt, i, s, -1, SQLITE_TRANSIENT)
            case .int(let x?): sqlite3_bind_int64(stmt, i, x)
            case .text(nil), .int(nil): sqlite3_bind_null(stmt, i)
            case .blob(let d):
                if d.isEmpty { sqlite3_bind_zeroblob(stmt, i, 0) } else {
                    _ = d.withUnsafeBytes { sqlite3_bind_blob64(stmt, i, $0.baseAddress, sqlite3_uint64($0.count), SQLITE_TRANSIENT) }
                }
            }
        }
        var out: [T] = []
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: out.append(try map(Row(stmt: stmt)))
            case SQLITE_DONE: return out
            default: throw error()
            }
        }
    }

    private func run(_ sql: String, _ values: [Value] = []) throws { try query(sql, values) { _ in } }

    private func transaction(_ body: () throws -> Void) throws {
        try exec("BEGIN IMMEDIATE")
        do {
            try body()
            try exec("COMMIT")
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    // MARK: - Schema

    private static let schema = """
    CREATE TABLE IF NOT EXISTS sessions (
      id TEXT PRIMARY KEY, started_at INTEGER NOT NULL, ended_at INTEGER, shell TEXT NOT NULL,
      cwd_initial TEXT NOT NULL, cwd_final TEXT, host TEXT NOT NULL,
      status TEXT NOT NULL,                       -- active|exited|crashed
      exit_code INTEGER, pinned INTEGER NOT NULL DEFAULT 0,
      title TEXT,                                 -- first command
      bytes_in INTEGER NOT NULL DEFAULT 0, bytes_out INTEGER NOT NULL DEFAULT 0
    );
    CREATE INDEX IF NOT EXISTS idx_sessions_started ON sessions(started_at DESC);
    CREATE TABLE IF NOT EXISTS events (
      session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
      seq INTEGER NOT NULL, ts INTEGER NOT NULL, direction TEXT NOT NULL,
      data BLOB NOT NULL,                         -- compressed raw bytes
      PRIMARY KEY (session_id, seq)
    );
    CREATE TABLE IF NOT EXISTS meta ( key TEXT PRIMARY KEY, value TEXT NOT NULL );
    """

    /// Version 2 indexes rendered text instead of raw escape codes, in a form that
    /// supports snippets and deletion (version 1 supported neither).
    private static let schemaV2 = """
    ALTER TABLE sessions ADD COLUMN lines INTEGER NOT NULL DEFAULT 0;
    ALTER TABLE sessions ADD COLUMN pid INTEGER;
    DROP TRIGGER IF EXISTS events_ai;
    DROP TRIGGER IF EXISTS events_ad;
    DROP TABLE IF EXISTS events_fts;
    CREATE TABLE session_text (
      id INTEGER PRIMARY KEY,
      session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
      is_screen INTEGER NOT NULL DEFAULT 0,       -- 1 = current screen, replaced on every update
      data TEXT NOT NULL
    );
    CREATE INDEX idx_session_text ON session_text(session_id, is_screen);
    CREATE VIRTUAL TABLE events_fts USING fts5(
      data, content='session_text', content_rowid='id', tokenize='unicode61 remove_diacritics 2'
    );
    CREATE TRIGGER session_text_ai AFTER INSERT ON session_text BEGIN
      INSERT INTO events_fts(rowid, data) VALUES (new.id, new.data);
    END;
    CREATE TRIGGER session_text_ad AFTER DELETE ON session_text BEGIN
      INSERT INTO events_fts(events_fts, rowid, data) VALUES ('delete', old.id, old.data);
    END;
    """

    private static let schemaV3 = """
    CREATE TABLE commands (
      session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
      seq INTEGER NOT NULL, started_at INTEGER NOT NULL, ended_at INTEGER, exit_code INTEGER,
      cwd TEXT NOT NULL, text TEXT NOT NULL,
      PRIMARY KEY (session_id, seq)
    );
    CREATE INDEX idx_commands_started ON commands(started_at DESC);
    """

    private func currentVersion() throws -> Int {
        let hasMeta = try !query("SELECT 1 FROM sqlite_master WHERE name='meta'", [], { _ in }).isEmpty
        return hasMeta ? Int(try metaValue("schema_version") ?? "") ?? 0 : 0
    }

    private func migrate() throws {
        let version = try currentVersion()
        if version > Self.schemaVersion { throw SessionStoreError.newerSchema(version) }
        if version == Self.schemaVersion { return }
        try transaction {
            // Another process may have migrated while we waited for the lock.
            let version = try currentVersion()
            if version < 2 { try migrateToVersion2() }
            if version < 3 { try exec(Self.schemaV3) }
            if version < Self.schemaVersion { try setMeta("schema_version", String(Self.schemaVersion)) }
        }
    }

    private func migrateToVersion2() throws {
        try exec(Self.schema)
        try exec(Self.schemaV2)
        // Version 1 could leave events behind without their session.
        try exec("DELETE FROM events WHERE session_id NOT IN (SELECT id FROM sessions)")
        for id in try query("SELECT DISTINCT session_id FROM events", [], { $0.text(0) }) {
            for (seq, raw) in try query("SELECT seq,data FROM events WHERE session_id=?", [.text(id)], { ($0.int(0), $0.blob(1)) }) {
                try run("UPDATE events SET data=? WHERE session_id=? AND seq=?", [.blob(try GzipCodec.compress(raw)), .text(id), .int(seq)])
            }
            try reindex(id)
        }
    }

    public func metaValue(_ key: String) throws -> String? {
        try query("SELECT value FROM meta WHERE key=?", [.text(key)]) { $0.text(0) }.first
    }
    public func setMeta(_ key: String, _ value: String) throws {
        try run("INSERT INTO meta(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", [.text(key), .text(value)])
    }

    // MARK: - Reading sessions

    private static let columns = "id,started_at,ended_at,shell,cwd_initial,cwd_final,host,status,exit_code,pinned,title,bytes_in,bytes_out,lines,pid"

    private func sessions(_ clause: String, _ values: [Value]) throws -> [Session] {
        try query("SELECT \(Self.columns) FROM sessions \(clause)", values) { r in
            Session(
                id: r.text(0), startedAt: r.time(1), endedAt: r.isNull(2) ? nil : r.time(2),
                shell: r.text(3), cwdInitial: r.text(4), cwdFinal: r.optionalText(5), host: r.text(6),
                status: SessionStatus(rawValue: r.text(7)) ?? .exited,
                exitCode: r.isNull(8) ? nil : Int32(truncatingIfNeeded: r.int(8)),
                pinned: r.int(9) != 0, title: r.optionalText(10), bytesIn: r.int(11), bytesOut: r.int(12),
                lines: r.int(13), pid: r.isNull(14) ? nil : Int32(truncatingIfNeeded: r.int(14)))
        }
    }

    public func session(id: String) throws -> Session? { try sessions("WHERE id=?", [.text(id)]).first }

    /// Finds a session by its full id or any unique part of its beginning or end.
    /// Ids created close together start alike, so the end is the convenient part to type.
    public func resolve(_ partial: String) throws -> Session {
        let key = partial.uppercased()
        if let exact = try session(id: partial) ?? session(id: key) { return exact }
        guard !key.isEmpty, key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { throw SessionStoreError.notFound(partial) }
        let found = try sessions("WHERE id LIKE ? OR id LIKE ? LIMIT 2", [.text(key + "%"), .text("%" + key)])
        if found.count > 1 { throw SessionStoreError.ambiguous(partial) }
        guard let one = found.first else { throw SessionStoreError.notFound(partial) }
        return one
    }

    public func recentSessions(limit: Int, pinnedOnly: Bool = false, from: UInt64 = 0, to: UInt64? = nil) throws -> [Session] {
        try sessions("WHERE started_at >= ? AND started_at < ? AND pinned >= ? ORDER BY started_at DESC, id DESC LIMIT ?", [
            .int(Int64(from)), .int(to.map { Int64($0) } ?? .max), .int(pinnedOnly ? 1 : 0), .int(Int64(max(0, limit))),
        ])
    }

    public func events(sessionID: String) throws -> [Event] {
        try query("SELECT seq,ts,direction,data FROM events WHERE session_id=? ORDER BY seq", [.text(sessionID)]) { r in
            let stored = r.blob(3)
            return Event(seq: Int(r.int(0)), ts: r.time(1), direction: EventDirection(rawValue: r.text(2)) ?? .out,
                         data: (try? GzipCodec.decompress(stored)) ?? stored)
        }
    }

    // MARK: - Writing sessions

    public func insertSession(_ s: Session) throws {
        let updates = Self.columns.split(separator: ",").dropFirst().filter { $0 != "pinned" }.map { "\($0)=excluded.\($0)" }
        try run("""
        INSERT INTO sessions(\(Self.columns)) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET \(updates.joined(separator: ","))
        """, [
            .text(s.id), .int(Int64(s.startedAt)), .int(s.endedAt.map { Int64($0) }), .text(s.shell), .text(s.cwdInitial),
            .text(s.cwdFinal), .text(s.host), .text(s.status.rawValue), .int(s.exitCode.map(Int64.init)), .int(s.pinned ? 1 : 0),
            .text(s.title), .int(s.bytesIn), .int(s.bytesOut), .int(s.lines), .int(s.pid.map(Int64.init)),
        ])
    }

    public func appendEvents(sessionID: String, events: [Event]) throws {
        for e in events {
            try run("INSERT OR IGNORE INTO events(session_id,seq,ts,direction,data) VALUES(?,?,?,?,?)", [
                .text(sessionID), .int(Int64(e.seq)), .int(Int64(e.ts)), .text(e.direction.rawValue), .blob(try GzipCodec.compress(e.data)),
            ])
        }
    }

    /// Saves one batch from a live recording. All of it is stored, or none of it.
    /// `screen` is the text that may still change; it replaces the previous one.
    public func record(_ session: Session, events: [Event], commands: [Command] = [], finishedText: [String], screen: [String]?) throws {
        try transaction {
            try insertSession(session)
            try appendEvents(sessionID: session.id, events: events)
            try save(commands)
            try addText(session.id, finishedText, isScreen: false)
            if let screen {
                try run("DELETE FROM session_text WHERE session_id=? AND is_screen=1", [.text(session.id)])
                try addText(session.id, screen, isScreen: true)
            }
        }
    }

    private func addText(_ id: String, _ lines: [String], isScreen: Bool) throws {
        let text = lines.joined(separator: "\n")
        guard text.contains(where: { !$0.isWhitespace }) else { return }
        try run("INSERT INTO session_text(session_id,is_screen,data) VALUES(?,?,?)", [.text(id), .int(isScreen ? 1 : 0), .text(text)])
    }

    /// Adds a session that was saved outside the database, then rebuilds its search text.
    public func importSession(_ session: Session, events: [Event], commands: [Command] = []) throws {
        try transaction {
            try insertSession(session)
            try appendEvents(sessionID: session.id, events: events)
            try save(commands)
            try reindex(session.id)
        }
    }

    private func save(_ commands: [Command]) throws {
        for c in commands {
            try run("""
            INSERT INTO commands(session_id,seq,started_at,ended_at,exit_code,cwd,text) VALUES(?,?,?,?,?,?,?)
            ON CONFLICT(session_id,seq) DO UPDATE SET ended_at=excluded.ended_at, exit_code=excluded.exit_code
            """, [.text(c.sessionID), .int(Int64(c.seq)), .int(Int64(c.startedAt)), .int(c.endedAt.map { Int64($0) }),
                  .int(c.exitCode.map(Int64.init)), .text(c.cwd), .text(c.text)])
        }
    }

    public func rebuildSearchText(sessionID: String) throws { try transaction { try reindex(sessionID) } }

    private func reindex(_ id: String) throws {
        try run("DELETE FROM session_text WHERE session_id=?", [.text(id)])
        let renderer = TerminalRenderer(includeFullScreenPrograms: true)
        for e in try events(sessionID: id) {
            renderer.feed(event: e)
            try addText(id, renderer.takeCommitted(), isScreen: false)
        }
        try addText(id, renderer.screenText(), isScreen: true)
    }

    public func setPinned(_ id: String, pinned: Bool) throws {
        try run("UPDATE sessions SET pinned=? WHERE id=?", [.int(pinned ? 1 : 0), .text(id)])
    }

    /// Closes sessions whose recorder is gone (terminal killed, power lost). Sessions
    /// that are simply long-running are left alone. Returns how many were closed.
    @discardableResult
    public func markDeadSessionsCrashed(isAlive: (Session) -> Bool = SessionStore.recorderIsAlive) throws -> Int {
        let dead = try sessions("WHERE status='active'", []).filter { !isAlive($0) }
        for s in dead {
            try run("""
            UPDATE sessions SET status='crashed',
              ended_at=COALESCE((SELECT MAX(ts) FROM events WHERE session_id=sessions.id), started_at)
            WHERE id=? AND status='active'
            """, [.text(s.id)])
        }
        return dead.count
    }

    public static func recorderIsAlive(_ s: Session) -> Bool {
        guard let pid = s.pid else {
            // Recorded by version 1, which did not store a pid.
            return UInt64(Date().timeIntervalSince1970 * 1000) < s.startedAt + 24 * 3600 * 1000
        }
        // A process started after the session did is an unrelated one reusing the pid.
        guard let started = ProcessInspector.startTime(of: pid) else { return false }
        return started <= s.startedAt / 1000 + 2
    }

    // MARK: - Retention

    /// Bytes in use. Pages freed by deletions do not count, though the file keeps them until `compact`.
    public func usedBytes() throws -> Int64 {
        try query("SELECT (page_count - freelist_count) * page_size FROM pragma_page_count(), pragma_freelist_count(), pragma_page_size()") { $0.int(0) }.first ?? 0
    }

    /// Sessions that retention may delete, oldest first: never pinned or still running ones.
    public func prunableSessionIDs(olderThan ms: UInt64? = nil, limit: Int = .max) throws -> [String] {
        try query("SELECT id FROM sessions WHERE pinned=0 AND status!='active' AND started_at < ? ORDER BY started_at LIMIT ?",
                  [.int(ms.map { Int64($0) } ?? .max), .int(Int64(limit))]) { $0.text(0) }
    }

    public func deleteSessions(ids: [String]) throws {
        guard !ids.isEmpty else { return }
        try transaction { for id in ids { try run("DELETE FROM sessions WHERE id=?", [.text(id)]) } }
    }

    /// Deletes sessions the user picked, pinned or not: all of them, or none if one is still
    /// running, because its recorder would write it back. They may be deleted for what they
    /// contain, so the text is also overwritten in the file and removed from the search index.
    public func erase(ids: [String]) throws {
        try exec("PRAGMA secure_delete = ON")
        try transaction {
            for id in ids {
                guard let s = try session(id: id) else { throw SessionStoreError.notFound(id) }
                guard s.status != .active else { throw SessionStoreError.running(id) }
                try run("DELETE FROM sessions WHERE id=?", [.text(id)])
            }
            // Until its parts are merged, the index keeps deleted words and only marks them.
            try exec("INSERT INTO events_fts(events_fts) VALUES('optimize')")
        }
        // Old pages stay in the write-ahead log until it is emptied. If a reader is in the way, a later write does it.
        try? exec("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    /// Returns freed space to the disk.
    public func compact() throws {
        try exec("INSERT INTO events_fts(events_fts) VALUES('optimize')")
        try exec("VACUUM")
        try exec("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    // MARK: - Search

    /// Commands containing every word of `query`, newest first. `directories` also covers the folders inside them.
    public func commands(matching query: String = "", failedOnly: Bool = false, directories: [String] = [], from: UInt64 = 0, limit: Int) throws -> [Command] {
        var clause = "WHERE started_at >= ?", values: [Value] = [.int(Int64(from))]
        for word in query.split(whereSeparator: \.isWhitespace) {
            clause += " AND text LIKE ? ESCAPE '\\'"
            let escaped = word.map { "\\%_".contains($0) ? "\\\($0)" : String($0) }.joined()
            values.append(.text("%\(escaped)%"))
        }
        if failedOnly { clause += " AND exit_code != 0" }
        if !directories.isEmpty {
            clause += " AND (" + directories.map { _ in "cwd = ? OR substr(cwd, 1, length(?)) = ?" }.joined(separator: " OR ") + ")"
            for d in directories {
                let inside = d.hasSuffix("/") ? d : d + "/"
                values += [.text(d), .text(inside), .text(inside)]
            }
        }
        values.append(.int(Int64(max(0, limit))))
        return try self.query("SELECT session_id,seq,started_at,ended_at,exit_code,cwd,text FROM commands \(clause) ORDER BY started_at DESC, session_id DESC, seq DESC LIMIT ?", values) { r in
            Command(sessionID: r.text(0), seq: Int(r.int(1)), startedAt: r.time(2), endedAt: r.isNull(3) ? nil : r.time(3),
                    exitCode: r.isNull(4) ? nil : Int32(truncatingIfNeeded: r.int(4)), cwd: r.text(5), text: r.text(6))
        }
    }

    /// Best matching passage per session, newest session first.
    func search(match: String, limit: Int) throws -> [SearchResult] {
        // snippet() cannot be combined with GROUP BY, so passages are de-duplicated here.
        var seen = Set<String>(), out: [SearchResult] = []
        var offset: Int64 = 0
        let page = 200
        while out.count < limit {
            let rows = try query("""
            SELECT s.id, snippet(events_fts, 0, '«', '»', '…', 12), s.started_at, s.title
            FROM events_fts JOIN session_text t ON t.id = events_fts.rowid JOIN sessions s ON s.id = t.session_id
            WHERE events_fts MATCH ? ORDER BY s.started_at DESC, s.id, t.id LIMIT \(page) OFFSET ?
            """, [.text(match), .int(offset)]) {
                SearchResult(sessionID: $0.text(0), snippet: $0.text(1), startedAt: $0.time(2), title: $0.optionalText(3))
            }
            for r in rows where out.count < limit && seen.insert(r.sessionID).inserted { out.append(r) }
            if rows.count < page { break }
            offset += Int64(page)
        }
        return out
    }
}

extension TerminalRenderer {
    func feed(event e: Event) {
        switch e.direction {
        case .out: feed(e.data)
        case .meta:
            if let m = try? JSONDecoder().decode(SessionMeta.self, from: e.data), let c = m.cols, let r = m.rows { resize(cols: c, rows: r) }
        case .in: break
        }
    }
}
