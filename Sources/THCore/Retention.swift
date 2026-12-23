import Foundation

public struct RetentionPolicy: Equatable, Codable, Sendable {
    public var maxAgeDays: Int
    public var maxBytes: Int64
    public init(maxAgeDays: Int, maxBytes: Int64) {
        self.maxAgeDays = maxAgeDays
        self.maxBytes = maxBytes
    }
    public static let `default` = RetentionPolicy(maxAgeDays: 90, maxBytes: 5 * 1024 * 1024 * 1024)
}

public struct RetentionResult: Equatable {
    public var deleted: [String]
    public var remainingBytes: Int64
}

public final class Retention {
    private let store: SessionStore
    private let policy: RetentionPolicy
    public init(store: SessionStore, policy: RetentionPolicy) {
        self.store = store
        self.policy = policy
    }

    /// Deletes sessions that are too old, then the oldest ones until the size limit is met.
    public func prune(now: Date = Date()) throws -> RetentionResult {
        let cutoff = now.timeIntervalSince1970 * 1000 - Double(max(1, policy.maxAgeDays)) * 86_400_000
        var deleted = try store.prunableSessionIDs(olderThan: UInt64(max(0, cutoff)))
        try store.deleteSessions(ids: deleted)
        while try store.usedBytes() > policy.maxBytes, let oldest = try store.prunableSessionIDs(limit: 1).first {
            try store.deleteSessions(ids: [oldest])
            deleted.append(oldest)
        }
        if !deleted.isEmpty {
            // Fails harmlessly while a recording is being written; the next run will do it.
            try? store.compact()
        }
        try store.setMeta("last_retention_run", String(Int(now.timeIntervalSince1970)))
        return RetentionResult(deleted: deleted, remainingBytes: try store.usedBytes())
    }
}
