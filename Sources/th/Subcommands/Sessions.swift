import Darwin
import Foundation
import THCore

extension Subcommands {
    static func list(_ p: ArgumentParser) throws {
        var from: UInt64 = 0, to: UInt64?
        if let day = p.flags["day"] {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd"
            f.isLenient = false
            guard let start = f.date(from: day), let end = Calendar.current.date(byAdding: .day, value: 1, to: start), start.timeIntervalSince1970 >= 0 else {
                throw UsageError(usage: "--day needs a date like 2026-06-25")
            }
            from = UInt64(start.timeIntervalSince1970 * 1000)
            to = UInt64(end.timeIntervalSince1970 * 1000)
        }
        let limit = try limit(p, 50)
        let store = try openStore()
        for s in try store.recentSessions(limit: limit, pinnedOnly: p.isSet("pinned"), from: from, to: to) { print(row(s)) }
    }

    private static func row(_ s: Session) -> String {
        let state = s.status == .active ? "active" : SessionFormat.duration(s)
        return "\(s.pinned ? "*" : " ") \(s.id)  \(time(s.startedAt))  \(state.padding(toLength: 7, withPad: " ", startingAt: 0)) \(SessionFormat.title(s))"
    }

    static func search(_ p: ArgumentParser) throws {
        guard !p.positional.isEmpty else { throw UsageError(usage: "usage: th search <words> [--limit N]") }
        let limit = try limit(p, 20)
        let found = try Search(store: try openStore()).query(p.positional.joined(separator: " "), limit: limit)
        for r in found {
            print("\(r.sessionID)  \(time(r.startedAt))  \(r.title ?? "")")
            print("    \(r.snippet.split(whereSeparator: \.isWhitespace).joined(separator: " "))")
        }
        if found.isEmpty { printError("nothing found") }
    }

    static func commands(_ p: ArgumentParser) throws {
        let limit = try limit(p, 50)
        // Counted back from now. More days than there are since 1970 means all of them.
        let from = try number(p, "days").map { UInt64(max(0, Date().timeIntervalSince1970 - Double($0) * 86_400) * 1000) } ?? 0
        var directories: [String] = []
        if let d = p.flags["dir"] {
            // The shell may have reported the folder with or without its symlinks resolved.
            let given = (d as NSString).expandingTildeInPath, here = ProcessInfo.processInfo.environment["PWD"] ?? FileManager.default.currentDirectoryPath
            let path = URL(fileURLWithPath: given, relativeTo: URL(fileURLWithPath: here, isDirectory: true)).standardized.path
            directories = [path]
            if let real = realpath(path, nil) { directories.append(String(cString: real)); free(real) }
        }
        let found = try openStore().commands(matching: p.positional.joined(separator: " "), failedOnly: p.isSet("failed"), directories: directories, from: from, limit: limit)
        for c in found {
            let state = c.exitCode.map { $0 == 0 ? "ok" : "exit \($0)" } ?? "-"
            let columns = [(state, 8), (SessionFormat.duration(c) ?? "-", 7)].map { $0.0.padding(toLength: $0.1, withPad: " ", startingAt: 0) }.joined(separator: " ")
            print("\(c.sessionID.suffix(6))  \(time(c.startedAt))  \(columns) \(SessionFormat.oneLine(c))   # \((c.cwd as NSString).abbreviatingWithTildeInPath)")
        }
        if found.isEmpty { printError("nothing found") }
    }

    static func view(_ p: ArgumentParser) throws {
        let store = try openStore()
        let s = try session(p, store, usage: "th view <id>")
        var data = try SessionReplayer(store: store).output(for: s.id)
        if isatty(STDOUT_FILENO) != 0 { data = SessionReplayer.unrecorded(data) }
        FileHandle.standardOutput.write(data)
    }

    static func replay(_ p: ArgumentParser) throws {
        let store = try openStore()
        try ReplayScript.launch(session: try session(p, store, usage: "th replay <id>"), store: store)
    }

    static func pin(_ p: ArgumentParser, _ pinned: Bool) throws {
        let store = try openStore()
        let s = try session(p, store, usage: "th \(pinned ? "pin" : "unpin") <id>")
        try store.setPinned(s.id, pinned: pinned)
        print("\(pinned ? "pinned" : "unpinned") \(s.id)")
    }

    static func delete(_ p: ArgumentParser) throws -> Int32 {
        guard !p.positional.isEmpty else { throw UsageError(usage: "usage: th delete <id>... [--yes]") }
        let store = try openStore()
        var picked: [Session] = []
        for id in p.positional {
            let s = try store.resolve(id)
            guard s.status != .active else { throw SessionStoreError.running(s.id) }
            if !picked.contains(where: { $0.id == s.id }) { picked.append(s) }
        }
        if !p.isSet("yes", "y") {
            guard isatty(STDIN_FILENO) != 0 else { throw UsageError(usage: "pass --yes to delete without a question") }
            for s in picked { print(row(s)) }
            guard confirm("Delete \(picked.count == 1 ? "this session" : "these \(picked.count) sessions") for good?") else { return 1 }
        }
        try store.erase(ids: picked.map(\.id))
        for s in picked { print("deleted \(s.id)") }
        return 0
    }

    static func export(_ p: ArgumentParser) throws {
        let usage = "th export <id> --format cast|txt --out <path>"
        guard let format = p.flags["format"].flatMap(ExportFormat.init), let out = p.flags["out"] else { throw UsageError(usage: "usage: \(usage)") }
        let store = try openStore()
        let s = try session(p, store, usage: usage)
        let url = URL(fileURLWithPath: (out as NSString).expandingTildeInPath)
        switch format {
        case .cast: try Export(store: store).cast(sessionID: s.id, to: url)
        case .txt: try Export(store: store).text(sessionID: s.id, to: url)
        }
        print("wrote \(url.path)")
    }

    private static func time(_ ms: UInt64) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }
}
