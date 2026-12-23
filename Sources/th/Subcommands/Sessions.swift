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
        for s in try store.recentSessions(limit: limit, pinnedOnly: p.isSet("pinned"), from: from, to: to) {
            let state = s.status == .active ? "active" : SessionFormat.duration(s)
            print("\(s.pinned ? "*" : " ") \(s.id)  \(time(s.startedAt))  \(state.padding(toLength: 7, withPad: " ", startingAt: 0)) \(SessionFormat.title(s))")
        }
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
