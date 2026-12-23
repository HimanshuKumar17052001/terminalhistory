import Foundation
import Testing
@testable import THCore

@Suite struct ExportTests {
    @Test func castIsValidAsciinema() throws {
        let dir = TempDir(), store = try dir.store()
        var s = makeSession("S")
        s.title = "say \"hi\""
        let e = Array("é".utf8)     // split between two events
        func meta(_ c: Int, _ r: Int) throws -> Data { try JSONEncoder().encode(SessionMeta(kind: .size, cols: c, rows: r)) }
        try store.importSession(s, events: [
            Event(seq: 0, ts: s.startedAt, direction: .meta, data: try meta(120, 40)),
            Event(seq: 1, ts: s.startedAt + 500, direction: .out, data: Data("\u{1B}[31mhi\r\n".utf8) + [e[0]]),
            Event(seq: 2, ts: s.startedAt + 1500, direction: .out, data: Data([e[1]])),
            Event(seq: 3, ts: s.startedAt + 1600, direction: .in, data: Data("typed".utf8)),
            Event(seq: 4, ts: s.startedAt + 2000, direction: .meta, data: try meta(90, 20)),
        ])
        try Export(store: store).cast(sessionID: "S", to: dir.file("o.cast"))
        let lines = try String(contentsOf: dir.file("o.cast"), encoding: .utf8).split(separator: "\n").map { try JSONSerialization.jsonObject(with: Data($0.utf8)) }
        let header = try #require(lines[0] as? [String: Any])
        #expect(header["version"] as? Int == 2 && header["width"] as? Int == 120 && header["height"] as? Int == 40)
        #expect(header["title"] as? String == "say \"hi\"")
        let events = lines.dropFirst().compactMap { $0 as? [Any] }
        #expect(events.map { $0[2] as? String } == ["\u{1B}[31mhi\r\n", "é", "90x20"])
        #expect(events.map { $0[0] as? Double } == [0.5, 1.5, 2.0])
    }
    @Test func textIsWhatWasOnScreen() throws {
        let dir = TempDir(), store = try dir.store()
        try store.add(makeSession("S"), output: "$ l\u{8}ls\r\n", "\u{1B}[32mfile\u{1B}[0m\r\n")
        try Export(store: store).text(sessionID: "S", to: dir.file("o.txt"))
        #expect(try String(contentsOf: dir.file("o.txt"), encoding: .utf8).hasSuffix("$ ls\nfile\n"))
    }
    @Test func unknownSessionThrows() throws {
        let dir = TempDir(), store = try dir.store()
        #expect(throws: SessionStoreError.self) { try Export(store: store).text(sessionID: "X", to: dir.file("o")) }
    }
}
