import Darwin
import Foundation

/// Append-only files that hold recordings the database refused, one per session.
/// They are merged into the database as soon as it can be written again.
public struct PendingLog {
    private struct Entry: Codable {
        var session: Session
        var events: [Event]
        var commands: [Command]?    // missing in files from before version 0.3
    }
    public let directory: URL
    public init(directory: URL = AppSupport.pendingDirectory()) { self.directory = directory }

    func append(_ session: Session, events: [Event], commands: [Command] = []) throws {
        AppSupport.createPrivateDirectory(directory)
        var line = try JSONEncoder().encode(Entry(session: session, events: events, commands: commands))
        line.append(0x0a)
        let fd = open(directory.appendingPathComponent("\(session.id).jsonl").path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        guard PTYCapturer.writeAll(fd, line) else { throw POSIXError(.EIO) }
    }

    public func files() -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return all.filter { $0.pathExtension == "jsonl" }
    }

    /// Merges finished files and returns how many are still waiting.
    @discardableResult
    public func merge(into store: SessionStore) -> Int {
        for file in files() {
            guard let data = try? Data(contentsOf: file) else { continue }
            // The last line may be cut short if the machine lost power while writing it.
            let entries = data.split(separator: 0x0a).compactMap { try? JSONDecoder().decode(Entry.self, from: $0) }
            guard let last = entries.last else { continue }
            if last.session.status == .active && SessionStore.recorderIsAlive(last.session) { continue }
            do {
                try store.importSession(last.session, events: entries.flatMap(\.events), commands: entries.flatMap { $0.commands ?? [] })
                try FileManager.default.removeItem(at: file)
            } catch {
                Log.error("could not merge \(file.lastPathComponent): \(error)")
            }
        }
        return files().count
    }
}
