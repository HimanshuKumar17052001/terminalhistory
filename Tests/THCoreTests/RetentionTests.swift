import Foundation
import Testing
@testable import THCore

@Suite struct RetentionTests {
    private let day: UInt64 = 86_400_000

    @Test func prunesByAgeButKeepsPinnedAndRunning() throws {
        let dir = TempDir(), store = try dir.store(), old = nowMS() - 100 * day
        try store.add(makeSession("OLD", startedAt: old), output: "findme")
        try store.add(makeSession("PIN", startedAt: old, pinned: true))
        try store.add(makeSession("RUN", startedAt: old, status: .active, pid: getpid()))
        try store.add(makeSession("NEW", startedAt: nowMS()))
        let r = try Retention(store: store, policy: RetentionPolicy(maxAgeDays: 30, maxBytes: .max)).prune()
        #expect(r.deleted == ["OLD"])
        #expect(try store.events(sessionID: "OLD").isEmpty)
        #expect(try Search(store: store).query("findme", limit: 5).isEmpty)
        #expect(try Set(store.recentSessions(limit: 9).map(\.id)) == ["PIN", "RUN", "NEW"])
        #expect(try store.metaValue("last_retention_run") != nil)
    }
    @Test func sizeLimitDeletesOldestFirstAndThenStops() throws {
        let dir = TempDir(), store = try dir.store()
        for i in 0..<6 {
            let noise = Data((0..<300_000).map { _ in UInt8.random(in: 0...255) })
            try store.insertSession(makeSession("S\(i)", startedAt: nowMS() + UInt64(i)))
            try store.appendEvents(sessionID: "S\(i)", events: [Event(seq: 0, ts: 1, direction: .out, data: noise)])
        }
        let r = try Retention(store: store, policy: RetentionPolicy(maxAgeDays: 90, maxBytes: 1_100_000)).prune()
        #expect(r.deleted == ["S0", "S1", "S2"])
        #expect(r.remainingBytes <= 1_100_000)
        let size = try FileManager.default.attributesOfItem(atPath: store.url.path)[.size] as? Int
        #expect(size! < 1_300_000)
    }
}
