import Foundation

public enum Maintenance {
    /// Merges recordings that had to be saved to files and closes sessions whose recorder
    /// died. Returns how many files are still waiting.
    @discardableResult
    public static func recover(_ store: SessionStore, pending: PendingLog = PendingLog()) -> Int {
        do { try store.markDeadSessionsCrashed() } catch { Log.error("could not check for dead sessions: \(error)") }
        return pending.merge(into: store)
    }
}
