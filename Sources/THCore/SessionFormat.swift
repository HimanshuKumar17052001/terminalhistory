import Foundation

/// How sessions are described, in the menu and on the command line.
public enum SessionFormat {
    public static func title(_ s: Session) -> String {
        if let t = s.title, !t.isEmpty { return t }
        return "(\((s.shell as NSString).lastPathComponent), no command)"
    }
    public static func duration(_ s: Session, now: Date = Date()) -> String {
        let end = s.endedAt ?? UInt64(now.timeIntervalSince1970 * 1000)
        let seconds = end > s.startedAt ? (end - s.startedAt) / 1000 : 0
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        return seconds < 86_400 ? "\(seconds / 3600)h \(seconds % 3600 / 60)m" : "\(seconds / 86_400)d \(seconds % 86_400 / 3600)h"
    }
    public static func lines(_ n: Int64) -> String {
        let count = n < 1000 ? "\(n)" : n < 10_000 ? String(format: "%.1fk", Double(n) / 1000) : "\(n / 1000)k"
        return "\(count) \(n == 1 ? "line" : "lines")"
    }
    public static func day(_ s: Session, calendar: Calendar = .current) -> String {
        let date = Date(timeIntervalSince1970: Double(s.startedAt) / 1000)
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year())
    }
}
