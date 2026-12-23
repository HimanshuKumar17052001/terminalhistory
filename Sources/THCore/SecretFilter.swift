import Foundation

/// Hides secrets in a recording before it is saved, by overwriting them with `*`. The length stays
/// the same, so a replay still lines up.
///
/// A secret is seldom in one piece: it is typed key by key, redrawn by the shell, coloured, and cut
/// at any byte. So events wait here until the line they belong to is complete.
struct SecretFilter {
    private var output = LineTracker(isInput: false)
    private var input = LineTracker(isInput: true)
    /// Waiting events, with the position of their first byte in their direction's stream.
    private var waiting: [(event: Event, start: Int)] = []

    mutating func add(_ event: Event) {
        switch event.direction {
        case .out:
            waiting.append((event, output.position))
            output.feed(event.data)
        case .in:
            waiting.append((event, input.position))
            input.feed(event.data)
        case .meta:
            waiting.append((event, 0))
            if let cols = (try? JSONDecoder().decode(SessionMeta.self, from: event.data))?.cols { output.columns = cols }
        }
    }

    /// Returns the events that are ready to be saved, in order. `all` also returns the unfinished line.
    mutating func take(all: Bool = false) -> [Event] {
        if all { output.release(); input.release() }
        output.releaseIfTooLong()
        input.releaseIfTooLong()
        hide(output.takeHidden(), .out)
        hide(input.takeHidden(), .in)

        var ready: [Event] = [], done = 0
        for (event, start) in waiting {
            let safe = event.direction == .meta ? .max : (event.direction == .out ? output : input).lineStart
            if start + event.data.count <= safe {
                ready.append(event)
                done += 1
                continue
            }
            if safe > start {
                // The unfinished line begins inside this event.
                var head = event, tail = event
                head.data = Data(event.data.prefix(safe - start))
                tail.data = Data(event.data.dropFirst(safe - start))
                ready.append(head)
                waiting[done] = (tail, safe)
            }
            break
        }
        waiting.removeFirst(done)
        return ready
    }

    private mutating func hide(_ positions: [Int], _ direction: EventDirection) {
        guard !positions.isEmpty else { return }
        let sorted = positions.sorted()
        var p = 0
        for i in waiting.indices where waiting[i].event.direction == direction {
            let start = waiting[i].start, end = start + waiting[i].event.data.count
            while p < sorted.count, sorted[p] < start { p += 1 }
            guard p < sorted.count else { return }
            guard sorted[p] < end else { continue }
            var bytes = [UInt8](waiting[i].event.data)
            while p < sorted.count, sorted[p] < end { bytes[sorted[p] - start] = UInt8(ascii: "*"); p += 1 }
            waiting[i].event.data = Data(bytes)
        }
    }
}

/// Follows what one line looks like on screen, and which bytes of the stream drew each character.
/// When a character turns out to belong to a secret, every byte that ever drew it is hidden.
struct LineTracker {
    private enum State { case ground, esc, csi, osc, string, stringEsc(osc: Bool), charset }
    private static let maxLine = 64 * 1024, maxWaiting = 1024 * 1024, overlap = 1024

    /// Bytes seen so far, and where the unfinished line began.
    private(set) var position = 0
    private(set) var lineStart = 0
    var columns = 0

    private let isInput: Bool
    private var state = State.ground
    private var sequence: [UInt8] = []
    private var sequenceStart = 0
    private var scanner = SecretScanner()
    private var hidden: [Int] = []

    private var cells: [UInt8] = []
    private var positions: [Int] = []                       // the byte that drew each cell; -1 for none
    private var older: [(cell: Int, position: Int)] = []    // bytes drawn over since, and the rest of long characters
    private var column = 0
    private var changed = false                             // since the last scan
    private var movedBack = false

    init(isInput: Bool) { self.isInput = isInput }

    mutating func takeHidden() -> [Int] {
        defer { hidden = [] }
        return hidden
    }

    /// Gives up waiting for the end of the line. Its text stays, to recognise what may follow.
    mutating func release() {
        scan(endsLine: false)
        for i in positions.indices { positions[i] = -1 }
        older.removeAll()
        lineStart = position
    }

    /// A progress bar can rewrite one line for hours.
    mutating func releaseIfTooLong() {
        if position - lineStart > Self.maxWaiting { release() }
    }

    mutating func feed(_ data: Data) {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let base = position
            var i = 0
            while i < raw.count {
                let b = raw[i]
                position = base + i
                if case .ground = state, b >= 0x20, b != 0x7f {
                    var j = i + 1
                    while j < raw.count, raw[j] >= 0x20, raw[j] != 0x7f { j += 1 }
                    put(raw, i..<j, base)
                    i = j
                    continue
                }
                step(b)
                i += 1
            }
            position = base + raw.count
        }
    }

    // MARK: - Text

    private mutating func put(_ raw: UnsafeRawBufferPointer, _ range: Range<Int>, _ base: Int) {
        var i = range.lowerBound
        while i < range.upperBound {
            if column == cells.count {
                // The usual case: plain text at the end of the line.
                var j = i
                let limit = min(range.upperBound, i + Self.maxLine)
                while j < limit, raw[j] < 0x80 { j += 1 }
                if j > i {
                    cells.append(contentsOf: raw[i..<j])
                    positions.append(contentsOf: (base + i)..<(base + j))
                    column += j - i
                    changed = true
                    i = j
                    if cells.count >= Self.maxLine { cutLongLine(next: base + i) }
                    continue
                }
            }
            let b = raw[i], here = base + i
            if b & 0xc0 == 0x80 {
                older.append((max(0, column - 1), here))
                i += 1
                continue
            }
            var width = 1
            if b >= 0xe0 {
                let count = b >= 0xf0 ? 4 : 3
                if i + count <= range.upperBound, let c = String(decoding: raw[i..<i + count], as: UTF8.self).unicodeScalars.first {
                    width = TerminalRenderer.width(c.value)
                }
                if width == 0 { older.append((max(0, column - 1), here)); i += 1; continue }
            }
            for k in 0..<width { write(k == 0 ? b : 0x80, k == 0 ? here : -1) }
            i += 1
        }
    }

    private mutating func write(_ b: UInt8, _ here: Int) {
        while cells.count < column { cells.append(0x20); positions.append(-1) }
        if column < cells.count {
            beforeOverwriting()
            if positions[column] >= 0 { older.append((column, positions[column])) }
            if cells[column] != b { cells[column] = b; changed = true }
            positions[column] = here
        } else {
            cells.append(b)
            positions.append(here)
            changed = true
        }
        column += 1
    }

    /// The line is about to look different, so look at it as it is now.
    private mutating func beforeOverwriting() {
        if movedBack { scan(endsLine: false) }
        movedBack = false
    }

    private mutating func scan(endsLine: Bool) {
        guard changed || endsLine else { return }
        changed = false
        guard !cells.isEmpty else { return }
        for r in scanner.scan(cells, endsLine: endsLine) {
            for c in r where positions[c] >= 0 { hidden.append(positions[c]) }
            for o in older where o.position >= 0 && r.contains(o.cell) { hidden.append(o.position) }
        }
    }

    private mutating func endLine(next: Int) {
        scan(endsLine: true)
        cells.removeAll(keepingCapacity: true)
        positions.removeAll(keepingCapacity: true)
        older.removeAll(keepingCapacity: true)
        column = 0
        changed = false
        movedBack = false
        lineStart = next
    }

    /// Keeps the end of a very long line, in case a secret has only just begun there.
    private mutating func cutLongLine(next: Int) {
        scan(endsLine: false)
        let drop = cells.count - Self.overlap
        cells.removeFirst(drop)
        positions.removeFirst(drop)
        older = older.filter { $0.cell >= drop }.map { ($0.cell - drop, $0.position) }
        column = cells.count
        lineStart = min(positions.first { $0 >= 0 } ?? next, older.map(\.position).min() ?? next)
    }

    // MARK: - Control characters and sequences

    private mutating func step(_ b: UInt8) {
        switch state {
        case .ground:
            if b == 0x1b { state = .esc } else { control(b) }
        case .esc:
            switch b {
            case 0x5b: begin(.csi)
            case 0x5d: begin(.osc)
            case 0x50, 0x58, 0x5e, 0x5f: state = .string
            case 0x20...0x2f: state = .charset
            case 0x1b: break
            case 0x44, 0x45, 0x4d, 0x63: state = .ground; endLine(next: position + 1)     // moves to another line, or resets
            default: state = .ground
            }
        case .charset:
            if b == 0x1b { state = .esc } else if !(0x20...0x2f).contains(b) { state = .ground }
        case .csi:
            switch b {
            case 0x1b: state = .esc
            case 0x18, 0x1a: state = .ground
            case 0x20...0x3f: if sequence.count < 64 { sequence.append(b) }
            case 0x40...0x7e: sequence.append(b); state = .ground; csi(CSI(sequence))
            default: if b < 0x20 { control(b) } else { state = .ground }
            }
        case .osc, .string:
            let isOSC: Bool
            if case .osc = state { isOSC = true } else { isOSC = false }
            switch b {
            case 0x07 where isOSC: state = .ground; scanTitle()
            case 0x1b: state = .stringEsc(osc: isOSC)
            case 0x18, 0x1a: state = .ground
            default: if isOSC, sequence.count < Self.maxLine { sequence.append(b) }
            }
        case .stringEsc(let isOSC):
            if isOSC { scanTitle() }
            state = .ground
            if b != 0x5c { state = .esc; step(b) }
        }
    }

    private mutating func begin(_ s: State) {
        state = s
        sequence.removeAll(keepingCapacity: true)
        sequenceStart = position + 1
    }

    /// Shells put the running command in the window title.
    private mutating func scanTitle() {
        var titles = SecretScanner()
        for r in titles.scan(sequence, title: true) { hidden.append(contentsOf: r.map { sequenceStart + $0 }) }
    }

    private mutating func control(_ b: UInt8) {
        if isInput {
            switch b {
            case 0x0d, 0x0a, 0x03, 0x04, 0x15: endLine(next: position + 1)
            case 0x7f, 0x08:
                moveBack(to: column - 1)
                erase(from: column)
            default: break
            }
            return
        }
        switch b {
        case 0x0a, 0x0b, 0x0c: endLine(next: position + 1)
        case 0x0d: moveBack(to: rowStart)
        case 0x08: moveBack(to: column - 1)
        case 0x09:
            let next = (column / 8 + 1) * 8
            while column < next { if column < cells.count { column += 1 } else { write(0x20, -1) } }
        default: break
        }
    }

    /// Start of the current screen row. A line wider than the window continues on the next row.
    private var rowStart: Int { columns > 0 && column > 0 ? (column - 1) / columns * columns : 0 }

    private mutating func moveBack(to c: Int) {
        column = max(0, c)
        movedBack = true
    }

    private mutating func erase(from: Int) {
        guard from < cells.count else { return }
        beforeOverwriting()
        for i in from..<cells.count where positions[i] >= 0 { older.append((i, positions[i])) }
        cells.removeSubrange(from...)
        positions.removeSubrange(from...)
        changed = true
    }

    private mutating func csi(_ c: CSI) {
        guard !isInput, c.marker == nil, !c.hasIntermediates else {
            if !isInput, c.alternateScreen != nil { endLine(next: position + 1) }
            return
        }
        let n = c.param(0)
        switch c.final {
        case UInt8(ascii: "C"): column += min(n, 1000); movedBack = true
        case UInt8(ascii: "D"): moveBack(to: column - n)
        case UInt8(ascii: "G"), UInt8(ascii: "`"): moveBack(to: rowStart + min(n, 1000) - 1)
        case UInt8(ascii: "A") where columns > 0 && column - n * columns >= 0: moveBack(to: column - n * columns)
        case UInt8(ascii: "B") where columns > 0 && column + n * columns <= cells.count: column += n * columns; movedBack = true
        case UInt8(ascii: "K"):
            switch c.param(0, 0) {
            case 0: erase(from: column)
            case 1:
                beforeOverwriting()
                for i in 0..<min(column + 1, cells.count) { blank(i) }
            default:
                beforeOverwriting()
                for i in cells.indices { blank(i) }
            }
        case UInt8(ascii: "J") where c.param(0, 0) == 0: erase(from: column)
        case UInt8(ascii: "X"):
            beforeOverwriting()
            for i in column..<max(column, min(column + n, cells.count)) { blank(i) }
        case UInt8(ascii: "P") where column < cells.count:
            movedBack = true
            beforeOverwriting()
            let end = min(column + n, cells.count)
            for i in column..<end where positions[i] >= 0 { older.append((i, positions[i])) }
            cells.removeSubrange(column..<end)
            positions.removeSubrange(column..<end)
            changed = true
        case UInt8(ascii: "@") where column < cells.count:
            movedBack = true
            beforeOverwriting()
            cells.insert(contentsOf: repeatElement(0x20, count: min(n, 1000)), at: column)
            positions.insert(contentsOf: repeatElement(-1, count: min(n, 1000)), at: column)
            changed = true
        case UInt8(ascii: "A"), UInt8(ascii: "B"), UInt8(ascii: "E"), UInt8(ascii: "F"), UInt8(ascii: "H"), UInt8(ascii: "f"), UInt8(ascii: "d"),
             UInt8(ascii: "J"), UInt8(ascii: "L"), UInt8(ascii: "M"), UInt8(ascii: "S"), UInt8(ascii: "T"):
            endLine(next: position + 1)
        default: break      // colours and the like
        }
    }

    private mutating func blank(_ i: Int) {
        if positions[i] >= 0 { older.append((i, positions[i])) }
        cells[i] = 0x20
        positions[i] = -1
        changed = true
    }
}
