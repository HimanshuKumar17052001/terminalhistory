import Foundation

/// How sessions are described, in the menu and on the command line.
public enum SessionFormat {
    public static func title(_ s: Session) -> String {
        if let t = s.title, !t.isEmpty { return t }
        return "(\((s.shell as NSString).lastPathComponent), no command)"
    }
    public static func duration(_ s: Session, now: Date = Date()) -> String {
        duration(from: s.startedAt, to: s.endedAt ?? UInt64(now.timeIntervalSince1970 * 1000))
    }
    /// Nil if the end of the command was not seen.
    public static func duration(_ c: Command) -> String? { c.endedAt.map { duration(from: c.startedAt, to: $0) } }

    private static func duration(from start: UInt64, to end: UInt64) -> String {
        let seconds = end > start ? (end - start) / 1000 : 0
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        return seconds < 86_400 ? "\(seconds / 3600)h \(seconds % 3600 / 60)m" : "\(seconds / 86_400)d \(seconds % 86_400 / 3600)h"
    }
    /// The command on one line, without characters that would act on the terminal it is printed in.
    public static func oneLine(_ c: Command) -> String {
        let visible = c.text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: " ⏎ ").replacingOccurrences(of: "\t", with: " ")
        return String(String.UnicodeScalarView(visible.unicodeScalars.filter { $0.properties.generalCategory != .control }))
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
