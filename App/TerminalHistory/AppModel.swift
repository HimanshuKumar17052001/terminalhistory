import AppKit
import THCore

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published private(set) var days: [(name: String, sessions: [Session])] = []
    @Published private(set) var pinned: [Session] = []
    @Published private(set) var pendingCount = 0
    @Published var problem: String?
    @Published var config = Config() {
        didSet {
            guard config != oldValue else { return }
            do { try config.save() } catch { problem = "Settings were not saved: \(error.localizedDescription)" }
        }
    }

    /// All database work happens here, one task at a time, away from the interface.
    private nonisolated static let work = DispatchQueue(label: "app.store", qos: .userInitiated)
    private var timer: Timer?

    private init() {
        refresh()
        prune()
        // The timer checks hourly because a sleeping Mac would stretch a 24-hour one.
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            Task { @MainActor in AppModel.shared.prune() }
        }
    }

    /// Runs `body` with the database and delivers its result, or shows the error.
    private func withStore<T>(_ body: @escaping (SessionStore) throws -> T, then: @escaping @MainActor (T) -> Void) {
        Self.work.async {
            let result = Result { () throws -> T in
                let store = try SessionStore(url: AppSupport.storeURL())
                defer { store.close() }
                return try body(store)
            }
            Task { @MainActor in
                switch result {
                case .success(let value): then(value)
                case .failure(let error):
                    self.problem = "\(error)"
                    Log.error("app: \(error)")
                }
            }
        }
    }

    func reloadConfig() {
        // The `th config` command may have changed it.
        let onDisk = Config()
        if onDisk != config { config = onDisk }
    }

    func refresh() {
        withStore({ store in
            let waiting = Maintenance.recover(store)
            return (try store.recentSessions(limit: 200), try store.recentSessions(limit: 200, pinnedOnly: true), waiting)
        }, then: { recent, pinned, waiting in
            var days: [(name: String, sessions: [Session])] = []
            for s in recent {
                let day = SessionFormat.day(s)
                if days.last?.name == day { days[days.count - 1].sessions.append(s) } else { days.append((day, [s])) }
            }
            self.days = days
            self.pinned = pinned
            self.pendingCount = waiting
        })
    }

    func togglePin(_ s: Session) {
        withStore({ try $0.setPinned(s.id, pinned: !s.pinned) }, then: { self.refresh() })
    }

    func delete(_ s: Session) {
        problem = nil
        withStore({ try $0.erase(ids: [s.id]) }, then: { self.refresh() })
    }

    func replay(id: String) {
        problem = nil
        let config = Config()
        withStore({ store in
            try ReplayScript.launch(session: try store.resolve(id), store: store, config: config)
        }, then: {})
    }

    func search(_ query: String, then: @escaping @MainActor ([SearchResult]) -> Void) {
        withStore({ try Search(store: $0).query(query, limit: 50) }, then: then)
    }

    func commands(_ query: String, failedOnly: Bool, then: @escaping @MainActor ([Command]) -> Void) {
        withStore({ try $0.commands(matching: query, failedOnly: failedOnly, limit: 100) }, then: then)
    }

    /// Applies retention. Without `report` it does so at most once a day.
    func prune(report: (@MainActor (String) -> Void)? = nil) {
        let policy = Config().retention, always = report != nil
        withStore({ store -> RetentionResult? in
            let last = Double(try store.metaValue("last_retention_run") ?? "") ?? 0
            guard always || Date().timeIntervalSince1970 - last >= 86_400 else { return nil }
            return try Retention(store: store, policy: policy).prune()
        }, then: { result in
            guard let result else { return }
            let size = ByteCountFormatter.string(fromByteCount: result.remainingBytes, countStyle: .file)
            report?("Deleted \(result.deleted.count) \(result.deleted.count == 1 ? "session" : "sessions"). \(size) in use.")
            self.refresh()
        })
    }
}
