import Foundation

/// Incremental splitter for terminal output. Sequences may span any number of `parse` calls.
struct ANSIParser {
    enum Token {
        case text([UInt8])      // printable bytes, UTF-8, possibly ending mid-character
        case control(UInt8)     // C0 control or DEL
        case csi([UInt8])       // bytes after ESC [, including the final byte
        case osc([UInt8])       // body of ESC ] … (truncated if very long)
        case esc([UInt8])       // other escapes: bytes after ESC, including the final byte
    }

    private enum State { case ground, esc, csi, osc, string, stringEsc(osc: Bool) }
    private var state = State.ground
    private var pending: [UInt8] = []
    private static let maxPending = 8 * 1024

    mutating func parse(_ data: Data, _ emit: (Token) -> Void) {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            var i = 0
            while i < raw.count {
                let b = raw[i]
                switch state {
                case .ground:
                    if b >= 0x20 && b != 0x7f {
                        var j = i + 1
                        while j < raw.count, raw[j] >= 0x20, raw[j] != 0x7f { j += 1 }
                        emit(.text(Array(raw[i..<j])))
                        i = j
                        continue
                    }
                    if b == 0x1b { begin(.esc) } else { emit(.control(b)) }
                case .esc:
                    switch b {
                    case 0x5b where pending.isEmpty: begin(.csi)
                    case 0x5d where pending.isEmpty: begin(.osc)
                    case 0x50 where pending.isEmpty, 0x58 where pending.isEmpty,
                         0x5e where pending.isEmpty, 0x5f where pending.isEmpty: begin(.string)
                    case 0x1b: begin(.esc)
                    case 0x18, 0x1a: state = .ground
                    case 0x20...0x2f: append(b)
                    case 0x30...0x7e: append(b); state = .ground; emit(.esc(pending))
                    default: emit(.control(b))
                    }
                case .csi:
                    switch b {
                    case 0x1b: begin(.esc)
                    case 0x18, 0x1a: state = .ground
                    case 0x20...0x3f: append(b)
                    case 0x40...0x7e: append(b); state = .ground; emit(.csi(pending))
                    case 0x80...0xff: state = .ground; continue   // malformed: treat as text
                    default: emit(.control(b))
                    }
                case .osc, .string:
                    let isOSC: Bool
                    if case .osc = state { isOSC = true } else { isOSC = false }
                    switch b {
                    case 0x07 where isOSC: state = .ground; emit(.osc(pending))
                    case 0x1b: state = .stringEsc(osc: isOSC)
                    case 0x18, 0x1a: state = .ground
                    default: if isOSC { append(b) }
                    }
                case .stringEsc(let isOSC):
                    if isOSC { emit(.osc(pending)) }
                    if b == 0x5c { state = .ground } else { begin(.esc); continue }
                }
                i += 1
            }
        }
    }

    private mutating func begin(_ s: State) { state = s; pending.removeAll(keepingCapacity: true) }
    private mutating func append(_ b: UInt8) { if pending.count < Self.maxPending { pending.append(b) } }
}

/// Splits a CSI body such as `?1;2h` into its private marker, numbers and final byte.
struct CSI {
    let marker: UInt8?
    let params: [Int]
    let hasIntermediates: Bool
    let final: UInt8

    init(_ body: [UInt8]) {
        final = body.last ?? 0
        var rest = body.dropLast()
        if let f = rest.first, (0x3c...0x3f).contains(f) { marker = f; rest = rest.dropFirst() } else { marker = nil }
        hasIntermediates = rest.contains { $0 < 0x30 }
        params = rest.split(separator: UInt8(ascii: ";"), omittingEmptySubsequences: false).map { part in
            part.reduce(0) { n, c in (0x30...0x39).contains(c) ? min(n * 10 + Int(c - 0x30), 100_000) : n }
        }
    }

    /// Parameter `i`, with 0 and missing both meaning `fallback`.
    func param(_ i: Int, _ fallback: Int = 1) -> Int {
        i < params.count && params[i] > 0 ? params[i] : fallback
    }

    /// Whether this enters (true) or leaves (false) the alternate screen; nil if it does neither.
    var alternateScreen: Bool? {
        guard marker == UInt8(ascii: "?"), params.contains(where: { $0 == 47 || $0 == 1047 || $0 == 1049 }) else { return nil }
        if final == UInt8(ascii: "h") { return true }
        if final == UInt8(ascii: "l") { return false }
        return nil
    }
}

/// Makes recorded output safe to print again. Colours, text and cursor movement
/// stay. Everything that would change or question the *new* terminal is dropped:
/// queries (their answers would be typed into the fresh shell), mouse and paste
/// modes, titles, clipboard access, scrollback clearing, and full-screen programs.
struct ReplaySanitizer {
    private var parser = ANSIParser()
    private var inAlternate = false
    private static let allowedCSI = Set("mKJHfABCDEFGdXP@LM".utf8)

    mutating func process(_ data: Data) -> Data {
        var out = Data(capacity: data.count)
        var alternate = inAlternate
        parser.parse(data) { token in
            if case .csi(let body) = token, let entering = CSI(body).alternateScreen {
                alternate = entering
                return
            }
            if alternate { return }
            switch token {
            case .text(let t): out.append(contentsOf: t)
            case .control(let c): if (0x08...0x0f).contains(c) { out.append(c) }
            case .csi(let body):
                let csi = CSI(body)
                guard csi.marker == nil, !csi.hasIntermediates, Self.allowedCSI.contains(csi.final) else { return }
                if csi.final == UInt8(ascii: "J") && csi.param(0, 0) == 3 { return }
                out.append(contentsOf: [0x1b, 0x5b] + body)
            case .osc(let body):
                if body.starts(with: Array("8;".utf8)) { out.append(contentsOf: [0x1b, 0x5d] + body + [0x1b, 0x5c]) }
            case .esc(let body):
                switch body.first {
                case UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "7"), UInt8(ascii: "8"), UInt8(ascii: "M"):
                    out.append(contentsOf: [0x1b] + body)
                default: break
                }
            }
        }
        inAlternate = alternate
        return out
    }
}
