import Foundation

/// A small terminal emulator that turns raw output into the text a person saw.
/// Shells redraw the line on every key press, so removing escape codes alone
/// would leave "lls -ls -a" where the user typed "ls -a".
public final class TerminalRenderer {
    private struct Line {
        var cells: [UInt32] = []                // 0 = blank, wideTail = right half of a wide character
        var marks: [Int: [UInt32]] = [:]        // combining marks by column
        var wrapped = false                     // continues on the next line without a newline
    }
    private struct Screen {
        var lines: [Line] = [Line()]
        var row = 0, col = 0
        var savedRow = 0, savedCol = 0
        var pendingWrap = false
    }
    private static let wideTail: UInt32 = .max

    private var cols: Int, rows: Int
    private let indexesFullScreenPrograms: Bool
    private var main = Screen()
    private var alternate: Screen?
    private var alternateBeforeClear: [String] = []
    private var parser = ANSIParser()
    private var utf8: [UInt8] = []
    private var committed: [String] = []
    private var partial = ""                    // start of a wrapped line that has scrolled off

    /// - Parameter includeFullScreenPrograms: also emit the last screen of programs
    ///   like vim or k9s. Useful for search, noise in a text export.
    public init(cols: Int = 80, rows: Int = 24, includeFullScreenPrograms: Bool = false) {
        self.cols = max(2, cols)
        self.rows = max(2, rows)
        indexesFullScreenPrograms = includeFullScreenPrograms
    }

    public func resize(cols: Int, rows: Int) {
        self.cols = max(2, cols)
        self.rows = max(2, rows)
        while main.lines.count > self.rows { scrollOff() }
        main.pendingWrap = false
    }

    /// Lines that have scrolled off the screen since the last call and can no longer change.
    public func takeCommitted() -> [String] {
        defer { committed.removeAll() }
        return committed
    }

    /// Text still on the screen.
    public func screenText() -> [String] {
        var out: [String] = [], current = partial
        for line in main.lines {
            current += Self.string(line)
            if !line.wrapped { out.append(Self.trimmed(current)); current = "" }
        }
        if !current.isEmpty { out.append(Self.trimmed(current)) }
        while out.last?.isEmpty == true { out.removeLast() }
        return out
    }

    public func feed(_ data: Data) {
        parser.parse(data) { token in
            switch token {
            case .text(let bytes): put(bytes)
            case .control(let c): utf8.removeAll(); control(c)
            case .csi(let body): utf8.removeAll(); csi(CSI(body))
            case .esc(let body): utf8.removeAll(); escape(body)
            case .osc: break
            }
        }
    }

    // MARK: - Input

    private func withScreen(_ body: (inout Screen) -> Void) {
        if alternate != nil { body(&alternate!) } else { body(&main) }
    }

    private func put(_ bytes: [UInt8]) {
        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            if utf8.isEmpty && b < 0x80 {
                i = putASCII(bytes, from: i)
                continue
            }
            i += 1
            if b & 0xc0 != 0x80 { utf8.removeAll() }
            if b < 0x80 { put(scalar: UInt32(b)); continue }
            utf8.append(b)
            let lead = utf8[0]
            let need = lead >= 0xf0 ? 4 : lead >= 0xe0 ? 3 : lead >= 0xc0 ? 2 : 1
            guard utf8.count >= need else { continue }
            if need > 1, let s = String(bytes: utf8, encoding: .utf8)?.unicodeScalars.first { put(scalar: s.value) }
            utf8.removeAll()
        }
    }

    /// Writes plain characters up to the end of the line in one step, because nearly all
    /// output is ASCII. Returns the index of the first byte not written.
    private func putASCII(_ bytes: [UInt8], from start: Int) -> Int {
        var end = start
        withScreen { s in
            guard !s.pendingWrap else { return }
            let limit = min(bytes.count, start + cols - s.col)
            while end < limit, bytes[end] < 0x80 { end += 1 }
            let n = end - start, col = s.col, row = s.row
            Self.pad(&s.lines[row], to: col + n)
            s.lines[row].cells.withUnsafeMutableBufferPointer { cells in
                for k in 0..<n { cells[col + k] = UInt32(bytes[start + k]) }
            }
            if !s.lines[row].marks.isEmpty { for k in 0..<n { s.lines[row].marks[col + k] = nil } }
            if col + n >= cols { s.col = cols - 1; s.pendingWrap = true } else { s.col = col + n }
        }
        if end == start { put(scalar: UInt32(bytes[start])); return start + 1 }
        return end
    }

    private func put(scalar: UInt32) {
        let width = Self.width(scalar)
        if width == 0 {
            withScreen { s in
                let at = s.pendingWrap ? s.col : s.col - 1
                if at >= 0 { s.lines[s.row].marks[at, default: []].append(scalar) }
            }
            return
        }
        var wrap = false
        withScreen { s in
            if s.pendingWrap || s.col + width > cols { s.lines[s.row].wrapped = true; wrap = true }
        }
        if wrap { lineFeed(); withScreen { $0.col = 0; $0.pendingWrap = false } }
        withScreen { s in
            Self.pad(&s.lines[s.row], to: s.col + width)
            s.lines[s.row].cells[s.col] = scalar
            if width == 2 { s.lines[s.row].cells[s.col + 1] = Self.wideTail }
            if !s.lines[s.row].marks.isEmpty { s.lines[s.row].marks[s.col] = nil }
            if s.col + width >= cols { s.col = cols - 1; s.pendingWrap = true } else { s.col += width }
        }
    }

    private func control(_ c: UInt8) {
        switch c {
        case 0x08: withScreen { $0.col = max(0, $0.col - 1); $0.pendingWrap = false }
        case 0x09: withScreen { $0.col = min(cols - 1, ($0.col / 8 + 1) * 8); $0.pendingWrap = false }
        case 0x0a, 0x0b, 0x0c: withScreen { $0.lines[$0.row].wrapped = false }; lineFeed()
        case 0x0d: withScreen { $0.col = 0; $0.pendingWrap = false }
        default: break
        }
    }

    private func escape(_ body: [UInt8]) {
        switch body {
        case [UInt8(ascii: "7")]: withScreen { $0.savedRow = $0.row; $0.savedCol = $0.col }
        case [UInt8(ascii: "8")]: withScreen { s in move(&s, row: s.savedRow, col: s.savedCol) }
        case [UInt8(ascii: "M")]: withScreen { s in move(&s, row: s.row - 1, col: s.col) }
        case [UInt8(ascii: "D")]: lineFeed()
        case [UInt8(ascii: "E")]: control(0x0a); control(0x0d)
        default: break
        }
    }

    private func csi(_ c: CSI) {
        if let entering = c.alternateScreen {
            if entering, alternate == nil { alternate = Screen() }
            if !entering { leaveAlternate() }
            return
        }
        guard c.marker == nil, !c.hasIntermediates else { return }
        if c.final == UInt8(ascii: "J"), c.param(0, 0) == 2, alternate == nil {
            // Keep what `clear` wipes: it is history, not garbage.
            let (row, col) = (main.row, main.col)
            let used = main.lines.lastIndex { $0.cells.contains { $0 != 0 && $0 != 0x20 } }
            for _ in 0..<(used.map { $0 + 1 } ?? 0) { scrollOff() }
            main.lines = [Line()]
            main.row = 0
            move(&main, row: row, col: col)
            return
        }
        if c.final == UInt8(ascii: "J"), let a = alternate, c.param(0, 0) == 2 || (c.param(0, 0) == 0 && a.row == 0 && a.col == 0) {
            // tmux and others wipe their screen just before leaving it.
            let text = Self.nonBlank(a)
            if !text.isEmpty { alternateBeforeClear = text }
        }
        withScreen { s in
            let n = c.param(0)
            switch c.final {
            case UInt8(ascii: "A"): move(&s, row: s.row - n, col: s.col)
            case UInt8(ascii: "B"): move(&s, row: s.row + n, col: s.col)
            case UInt8(ascii: "C"): move(&s, row: s.row, col: s.col + n)
            case UInt8(ascii: "D"): move(&s, row: s.row, col: s.col - n)
            case UInt8(ascii: "E"): move(&s, row: s.row + n, col: 0)
            case UInt8(ascii: "F"): move(&s, row: s.row - n, col: 0)
            case UInt8(ascii: "G"): move(&s, row: s.row, col: n - 1)
            case UInt8(ascii: "d"): move(&s, row: n - 1, col: s.col)
            case UInt8(ascii: "H"), UInt8(ascii: "f"): move(&s, row: n - 1, col: c.param(1) - 1)
            case UInt8(ascii: "K"): erase(&s.lines[s.row], mode: c.param(0, 0), col: s.col)
            case UInt8(ascii: "J"):
                let mode = c.param(0, 0)
                erase(&s.lines[s.row], mode: mode, col: s.col)
                if mode == 0 || mode == 2 { for r in (s.row + 1)..<max(s.row + 1, s.lines.count) { s.lines[r] = Line() } }
                if mode == 1 || mode == 2 { for r in 0..<s.row { s.lines[r] = Line() } }
            case UInt8(ascii: "P"):
                let line = s.lines[s.row].cells
                if s.col < line.count { s.lines[s.row].cells.removeSubrange(s.col..<min(line.count, s.col + n)) }
            case UInt8(ascii: "@"):
                if s.col < s.lines[s.row].cells.count {
                    s.lines[s.row].cells.insert(contentsOf: [UInt32](repeating: 0, count: min(n, cols)), at: s.col)
                    if s.lines[s.row].cells.count > cols { s.lines[s.row].cells.removeLast(s.lines[s.row].cells.count - cols) }
                }
            case UInt8(ascii: "X"):
                for i in s.col..<max(s.col, min(s.lines[s.row].cells.count, s.col + n)) { s.lines[s.row].cells[i] = 0 }
            default: break
            }
        }
    }

    // MARK: - Screen

    private func move(_ s: inout Screen, row: Int, col: Int) {
        s.row = min(max(0, row), rows - 1)
        s.col = min(max(0, col), cols - 1)
        s.pendingWrap = false
        while s.lines.count <= s.row { s.lines.append(Line()) }
    }

    private func erase(_ line: inout Line, mode: Int, col: Int) {
        switch mode {
        case 0:
            if col < line.cells.count { line.cells.removeSubrange(col...) }
            line.marks = line.marks.filter { $0.key < col }
            line.wrapped = false
        case 1:
            for i in 0..<min(line.cells.count, col + 1) { line.cells[i] = 0 }
            line.marks = line.marks.filter { $0.key > col }
        default: line = Line()
        }
    }

    private func lineFeed() {
        withScreen { $0.pendingWrap = false }
        if alternate != nil {
            withScreen { s in
                if s.row + 1 >= rows { s.lines.removeFirst(); s.lines.append(Line()) } else { move(&s, row: s.row + 1, col: s.col) }
            }
        } else {
            main.row += 1
            if main.row >= main.lines.count { main.lines.append(Line()) }
            while main.lines.count > rows { scrollOff() }
        }
    }

    /// Moves the top line of the main screen into the finished text.
    private func scrollOff() {
        guard !main.lines.isEmpty else { return }
        let line = main.lines.removeFirst()
        main.row = max(0, main.row - 1)
        if main.lines.isEmpty { main.lines = [Line()] }
        partial += Self.string(line)
        if !line.wrapped || partial.utf8.count > 64 * 1024 { committed.append(Self.trimmed(partial)); partial = "" }
    }

    private func leaveAlternate() {
        guard let screen = alternate else { return }
        alternate = nil
        guard indexesFullScreenPrograms else { return }
        let text = Self.nonBlank(screen)
        committed += text.isEmpty ? alternateBeforeClear : text
        alternateBeforeClear = []
    }

    private static func nonBlank(_ screen: Screen) -> [String] {
        screen.lines.map { trimmed(string($0)) }.filter { !$0.isEmpty }
    }

    private static func pad(_ line: inout Line, to count: Int) {
        if line.cells.count < count { line.cells.append(contentsOf: repeatElement(0, count: count - line.cells.count)) }
    }

    private static func string(_ line: Line) -> String {
        if line.marks.isEmpty && line.cells.allSatisfy({ $0 < 0x80 }) {
            return String(decoding: line.cells.lazy.map { $0 == 0 ? 0x20 : UInt8(truncatingIfNeeded: $0) }, as: UTF8.self)
        }
        var s = String.UnicodeScalarView()
        for (i, c) in line.cells.enumerated() where c != wideTail {
            s.append(c == 0 ? " " : Unicode.Scalar(c) ?? " ")
            if !line.marks.isEmpty { line.marks[i]?.forEach { if let m = Unicode.Scalar($0) { s.append(m) } } }
        }
        return String(s)
    }

    private static func trimmed(_ s: String) -> String {
        guard let end = s.unicodeScalars.lastIndex(where: { $0 != " " }) else { return "" }
        return String(s[...end])
    }

    private static func width(_ c: UInt32) -> Int {
        if c < 0x300 { return 1 }
        switch c {
        case 0x300...0x36f, 0x200b...0x200f, 0x20d0...0x20ff, 0xfe00...0xfe0f, 0xfe20...0xfe2f, 0x1f3fb...0x1f3ff, 0xe0100...0xe01ef:
            return 0
        case 0x1100...0x115f, 0x2e80...0x303e, 0x3041...0xa4cf, 0xac00...0xd7a3, 0xf900...0xfaff, 0xfe30...0xfe6f,
             0xff00...0xff60, 0xffe0...0xffe6, 0x1f300...0x1f64f, 0x1f680...0x1f6ff, 0x1f900...0x1f9ff, 0x20000...0x3fffd:
            return 2
        default: return 1
        }
    }
}
