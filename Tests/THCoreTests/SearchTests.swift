import Foundation
import Testing
@testable import THCore

@Suite struct SearchTests {
    @Test func findsRenderedTextOncePerSession() throws {
        let dir = TempDir(), store = try dir.store()
        try store.add(makeSession("S1"), output: "\u{1B}[32mhel", "lo\u{1B}[0m world\r\nhello again\r\n")
        try store.add(makeSession("S2", startedAt: 1_700_000_100_000), output: "hello from two")
        let r = try Search(store: store).query("hello", limit: 10)
        #expect(r.map(\.sessionID) == ["S2", "S1"])
        #expect(r[1].snippet.contains("«hello» world"))
        #expect(try Search(store: store).query("hello", limit: 1).count == 1)
        #expect(try Search(store: store).query("wor", limit: 10).count == 1)
    }
    @Test(arguments: ["foo-bar", "\"quoted", "a:b", "(x", "NOT", "*", "--", "", "col : \" OR", "'"])
    func punctuationIsNotSyntax(_ q: String) throws {
        let dir = TempDir(), store = try dir.store()
        try store.add(makeSession("S"), output: "run foo-bar now")
        let r = try Search(store: store).query(q, limit: 5)
        #expect(r.count == (q == "foo-bar" ? 1 : 0))
    }
}
