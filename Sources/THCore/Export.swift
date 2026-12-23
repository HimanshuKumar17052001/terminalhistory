import Foundation

public enum ExportFormat: String, CaseIterable { case cast, txt }

public final class Export {
    private let store: SessionStore
    public init(store: SessionStore) { self.store = store }

    /// asciinema v2: a JSON header, then one JSON array per event.
    public func cast(sessionID: String, to url: URL) throws {
        guard let s = try store.session(id: sessionID) else { throw SessionStoreError.notFound(sessionID) }
        let events = try store.events(sessionID: sessionID)
        let sizes = events.compactMap { e in e.direction == .meta ? try? JSONDecoder().decode(SessionMeta.self, from: e.data) : nil }
        let first = sizes.first { $0.kind == .size }
        var lines = [try json([
            "version": 2, "width": first?.cols ?? 80, "height": first?.rows ?? 24, "timestamp": Int(s.startedAt / 1000),
            "title": s.title ?? "terminalhistory", "env": ["SHELL": s.shell, "TERM": "xterm-256color"],
        ] as [String: Any])]
        var carry = Data()
        var sizeSeen = false
        for e in events {
            let t = NSDecimalNumber(string: String(format: "%.3f", Double(e.ts > s.startedAt ? e.ts - s.startedAt : 0) / 1000))
            switch e.direction {
            case .out:
                // A character may be split between two events; JSON strings need it whole.
                let (text, rest) = Self.decodeUTF8(carry + e.data)
                carry = rest
                if !text.isEmpty { lines.append(try json([t, "o", text])) }
            case .meta:
                guard let m = try? JSONDecoder().decode(SessionMeta.self, from: e.data), let c = m.cols, let r = m.rows else { continue }
                if sizeSeen { lines.append(try json([t, "r", "\(c)x\(r)"])) }
                sizeSeen = true
            case .in: break
            }
        }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url, options: .atomic)
    }

    /// Plain text as it appeared on screen, without colours or full-screen programs.
    public func text(sessionID: String, to url: URL) throws {
        guard let s = try store.session(id: sessionID) else { throw SessionStoreError.notFound(sessionID) }
        let started = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: Double(s.startedAt) / 1000))
        var lines = ["Session \(s.id)", "Started: \(started)  Shell: \(s.shell)  Directory: \(s.cwdInitial)", String(repeating: "-", count: 60)]
        let renderer = TerminalRenderer()
        for e in try store.events(sessionID: sessionID) {
            renderer.feed(event: e)
            lines += renderer.takeCommitted()
        }
        lines += renderer.screenText()
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url, options: .atomic)
    }

    private func json(_ value: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes, .sortedKeys]), as: UTF8.self)
    }

    static func decodeUTF8(_ data: Data) -> (String, Data) {
        let bytes = [UInt8](data)
        var cut = bytes.count
        for back in 1...3 where back <= bytes.count {
            let b = bytes[bytes.count - back]
            if b & 0xc0 == 0x80 { continue }
            let need = b >= 0xf0 ? 4 : b >= 0xe0 ? 3 : b >= 0xc0 ? 2 : 1
            if need > back { cut = bytes.count - back }
            break
        }
        return (String(decoding: bytes[..<cut], as: UTF8.self), Data(bytes[cut...]))
    }
}
