import Foundation
@testable import THCore

/// A directory that is removed when the test is done with it.
final class TempDir {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("th-test-\(UUID().uuidString)", isDirectory: true)
    private static let quietLog: Void = {
        Log.directory = FileManager.default.temporaryDirectory.appendingPathComponent("th-test-logs", isDirectory: true)
    }()
    init() { _ = Self.quietLog; try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
    func file(_ name: String) -> URL { url.appendingPathComponent(name) }
    func store() throws -> SessionStore { try SessionStore(url: file("store.sqlite")) }
}

func makeSession(_ id: String, startedAt: UInt64 = 1_700_000_000_000, status: SessionStatus = .exited, pinned: Bool = false, pid: Int32? = nil) -> Session {
    Session(id: id, startedAt: startedAt, shell: "/bin/zsh", cwdInitial: "/", host: "h", status: status,
            pinned: pinned, title: nil, bytesIn: 0, bytesOut: 0, pid: pid)
}

extension SessionStore {
    func add(_ session: Session, output: String...) throws {
        try importSession(session, events: output.enumerated().map {
            Event(seq: $0.offset, ts: session.startedAt + UInt64($0.offset) * 1000, direction: .out, data: Data($0.element.utf8))
        })
    }
}

func nowMS() -> UInt64 { UInt64(Date().timeIntervalSince1970 * 1000) }
