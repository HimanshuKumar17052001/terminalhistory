import Foundation

/// Finds passwords, keys and tokens in one line of text. It works on well-known shapes, so it
/// cannot find everything. Where it is unsure, readable output wins over masking.
struct SecretScanner {
    /// Set between the BEGIN and END lines of a private key.
    private(set) var insideKey = false

    /// Byte ranges to hide. `title` accepts cut-off tokens, because shells shorten window titles.
    mutating func scan(_ s: [UInt8], endsLine: Bool = true, title: Bool = false) -> [Range<Int>] {
        var found: [Range<Int>] = []
        if insideKey {
            found = scanKeyLine(s, endsLine: endsLine)
            if insideKey { return found }
        }
        s.withUnsafeBufferPointer { b in
            var i = 0
            while i < b.count {
                let kind = Self.starts[Int(b[i])]
                if kind != 0, let r = Self.match(b, i, title: title) {
                    found.append(r)
                    i = max(i + 1, r.upperBound)
                } else { i += 1 }
            }
        }
        if endsLine, !title, Self.contains(s, "-----BEGIN "), Self.contains(s, "PRIVATE KEY-----"), !Self.contains(s, "-----END ") { insideKey = true }
        return found
    }

    static func mask(_ text: String) -> String {
        var scanner = SecretScanner()
        let lines = text.utf8.split(separator: 0x0a, omittingEmptySubsequences: false).map { line in
            var bytes = Array(line)
            for r in scanner.scan(bytes) { for i in r { bytes[i] = UInt8(ascii: "*") } }
            return String(decoding: bytes, as: UTF8.self)
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Private keys

    private mutating func scanKeyLine(_ s: [UInt8], endsLine: Bool) -> [Range<Int>] {
        if Self.contains(s, "-----END ") { insideKey = !endsLine; return [] }
        // Only the last word, so that line numbers from `cat -n` do not matter.
        guard let last = s.lastIndex(where: { $0 > 0x20 }) else { return [] }
        let first = (s[...last].lastIndex { $0 <= 0x20 } ?? -1) + 1
        if s[first...last].allSatisfy(Self.isBase64) { return [first..<last + 1] }
        if endsLine, !s.contains(UInt8(ascii: ":")) { insideKey = false }     // cut short, for example by `head`
        return []
    }

    // MARK: - Everything else

    /// Prefixes that providers give their tokens, and how many characters must follow.
    private static let prefixes: [(text: [UInt8], count: Int)] = [
        ("sk-", 20), ("sk_live_", 10), ("sk_test_", 10), ("rk_live_", 10), ("rk_test_", 10), ("whsec_", 20),
        ("ghp_", 20), ("gho_", 20), ("ghu_", 20), ("ghs_", 20), ("ghr_", 20), ("github_pat_", 20), ("glpat-", 16),
        ("xoxb-", 10), ("xoxp-", 10), ("xoxa-", 10), ("xoxr-", 10), ("xoxs-", 10), ("xapp-", 10),
        ("AKIA", 16), ("ASIA", 16), ("AIza", 30), ("ya29.", 20), ("npm_", 30), ("pypi-", 30), ("hf_", 30),
        ("dop_v1_", 30), ("shpat_", 20), ("lin_api_", 20), ("glsa_", 20), ("figd_", 20), ("SG.", 40), ("eyJ", 30),
    ].map { (Array($0.0.utf8), $0.1) }

    /// The ends of names whose value is a secret, without `_` and `-`.
    private static let names = ["password", "passwd", "passphrase", "secret", "token", "apikey", "accesskey", "privatekey",
                                "secretkey", "encryptionkey", "signingkey", "masterkey"].map { Array($0.utf8) }
    private static let placeholders: Set<String> = ["string", "value", "token", "text", "file", "path", "password", "secret", "stdin",
                                                    "null", "nil", "none", "true", "false", "undefined"]

    /// Bytes where a match may begin; all others are skipped quickly.
    private static let starts: [UInt8] = {
        var t = [UInt8](repeating: 0, count: 256)
        for p in prefixes { t[Int(p.text[0])] = 1 }
        for c in "=:-Bb".utf8 { t[Int(c)] = 1 }
        return t
    }()

    private static func match(_ b: UnsafeBufferPointer<UInt8>, _ i: Int, title: Bool) -> Range<Int>? {
        switch b[i] {
        case UInt8(ascii: "="), UInt8(ascii: ":"): return matchURL(b, i) ?? matchAssignment(b, i)
        case UInt8(ascii: "-"): return matchOption(b, i)
        default:
            guard i == 0 || !isAlnum(b[i - 1]) else { return nil }
            return matchPrefix(b, i, title: title) ?? matchBearer(b, i)
        }
    }

    /// `ghp_…`: the prefix stays readable, so that one can still tell what it was.
    private static func matchPrefix(_ b: UnsafeBufferPointer<UInt8>, _ i: Int, title: Bool) -> Range<Int>? {
        for p in prefixes where p.text[0] == b[i] && has(b, i, p.text) {
            let start = i + p.text.count
            var end = start, digit = false
            while end < b.count, isAlnum(b[end]) || b[end] == UInt8(ascii: "_") || b[end] == UInt8(ascii: "-") || b[end] == UInt8(ascii: ".") {
                if isDigit(b[end]) { digit = true }
                end += 1
            }
            // Real tokens are random and contain a digit; names like `sk-loading-spinner-large` do not.
            if end - start >= p.count ? digit : (title && end > start && end + 3 >= b.count) { return start..<end }
        }
        return nil
    }

    /// `Bearer …` and `Basic …`, as in an Authorization header.
    private static func matchBearer(_ b: UnsafeBufferPointer<UInt8>, _ i: Int) -> Range<Int>? {
        for (word, count) in [("bearer ", 16), ("basic ", 8)] where hasLowercased(b, i, word) {
            let start = i + word.utf8.count, end = wordEnd(b, start)
            if end - start >= count, (start..<end).contains(where: { isDigit(b[$0]) || b[$0] == UInt8(ascii: "=") }) { return start..<end }
        }
        return nil
    }

    /// `scheme://user:password@host`
    private static func matchURL(_ b: UnsafeBufferPointer<UInt8>, _ i: Int) -> Range<Int>? {
        guard b[i] == UInt8(ascii: ":"), i + 3 < b.count, b[i + 1] == UInt8(ascii: "/"), b[i + 2] == UInt8(ascii: "/") else { return nil }
        var colon: Int?, at: Int?, j = i + 3
        while j < b.count, b[j] > 0x20, b[j] != UInt8(ascii: "/"), b[j] != UInt8(ascii: "\""), b[j] != UInt8(ascii: "'") {
            if b[j] == UInt8(ascii: ":"), colon == nil { colon = j }
            if b[j] == UInt8(ascii: "@") { at = j }
            j += 1
        }
        guard let colon, let at, colon + 1 < at, b[colon + 1] != UInt8(ascii: "$") else { return nil }
        return colon + 1..<at
    }

    /// `NAME=value`, `name: value`, `"name": "value"`
    private static func matchAssignment(_ b: UnsafeBufferPointer<UInt8>, _ i: Int) -> Range<Int>? {
        var n = i
        while n > 0, b[n - 1] == 0x20 { n -= 1 }
        if n > 0, isQuote(b[n - 1]) { n -= 1 }
        guard endsWithSecretName(b, n) else { return nil }
        var start = i + 1
        if start < b.count, b[start] == UInt8(ascii: "=") || b[start] == UInt8(ascii: ":") { return nil }      // == and ::
        while start < b.count, b[start] == 0x20 { start += 1 }
        let tight = b[i] == UInt8(ascii: "=") && n == i && start == i + 1
        return value(b, start) { v, quoted in
            // Prose and source code are full of `token: something`, so those must look random.
            tight || quoted || (v.count >= 6 && v.contains(where: isDigit) && v.contains(where: isLetter) && !v.contains(UInt8(ascii: "(")))
        }
    }

    /// `--password value`
    private static func matchOption(_ b: UnsafeBufferPointer<UInt8>, _ i: Int) -> Range<Int>? {
        guard i + 2 < b.count, b[i + 1] == UInt8(ascii: "-"), isLetter(b[i + 2]), i == 0 || b[i - 1] <= 0x20 else { return nil }
        var end = i + 2
        while end < b.count, isAlnum(b[end]) || b[end] == UInt8(ascii: "-") || b[end] == UInt8(ascii: "_") { end += 1 }
        guard end < b.count, b[end] == 0x20, endsWithSecretName(b, end) else { return nil }
        return value(b, end + 1) { v, _ in
            // Help texts: `--token string   Bearer token`, `--password PASSWORD`, `--password <text>`
            v[v.startIndex] != UInt8(ascii: "-") && v[v.startIndex] != UInt8(ascii: "[")
                && !v.allSatisfy { (0x41...0x5a).contains($0) || $0 == UInt8(ascii: "_") }
        }
    }

    private static func value(_ b: UnsafeBufferPointer<UInt8>, _ from: Int, _ accept: (Slice<UnsafeBufferPointer<UInt8>>, Bool) -> Bool) -> Range<Int>? {
        guard from < b.count, b[from] > 0x20 else { return nil }
        var start = from, end = from
        let quoted = isQuote(b[from])
        if quoted {
            start += 1
            end = start
            while end < b.count, b[end] != b[from] { end += b[end] == UInt8(ascii: "\\") ? 2 : 1 }
            end = min(end, b.count)
        } else {
            while end < b.count, b[end] > 0x20, !isQuote(b[end]), !isEnd(b[end]) { end += 1 }
        }
        guard start < end else { return nil }
        // References and values that are already hidden.
        if b[start] == UInt8(ascii: "$") || b[start] == UInt8(ascii: "<") || b[start] == UInt8(ascii: "*") || b[start] == UInt8(ascii: "{") { return nil }
        let v = b[start..<end]
        if v.count <= 9, placeholders.contains(String(decoding: v, as: UTF8.self).lowercased()) { return nil }
        return accept(v, quoted) ? start..<end : nil
    }

    private static func endsWithSecretName(_ b: UnsafeBufferPointer<UInt8>, _ end: Int) -> Bool {
        guard end > 0, isLetter(b[end - 1]) else { return false }
        return names.contains { name in
            var j = end - 1, k = name.count - 1
            while j >= 0 {
                if lower(b[j]) == name[k] {
                    if k == 0 { return true }
                    k -= 1
                } else if b[j] != UInt8(ascii: "_") && b[j] != UInt8(ascii: "-") { return false }
                j -= 1
            }
            return false
        }
    }

    // MARK: - Bytes

    private static func has(_ b: UnsafeBufferPointer<UInt8>, _ i: Int, _ text: [UInt8]) -> Bool {
        guard i + text.count <= b.count else { return false }
        for k in 0..<text.count where b[i + k] != text[k] { return false }
        return true
    }
    private static func hasLowercased(_ b: UnsafeBufferPointer<UInt8>, _ i: Int, _ text: String) -> Bool {
        var j = i
        for c in text.utf8 { guard j < b.count, lower(b[j]) == c else { return false }; j += 1 }
        return true
    }
    private static func wordEnd(_ b: UnsafeBufferPointer<UInt8>, _ i: Int) -> Int {
        var j = i
        while j < b.count, b[j] > 0x20, !isQuote(b[j]) { j += 1 }
        return j
    }
    private static func contains(_ s: [UInt8], _ text: String) -> Bool {
        s.count >= text.utf8.count && s.contains(UInt8(ascii: "-")) && Data(s).range(of: Data(text.utf8)) != nil
    }
    private static func lower(_ c: UInt8) -> UInt8 { (0x41...0x5a).contains(c) ? c | 0x20 : c }
    private static func isLetter(_ c: UInt8) -> Bool { (0x61...0x7a).contains(c | 0x20) }
    private static func isDigit(_ c: UInt8) -> Bool { (0x30...0x39).contains(c) }
    private static func isAlnum(_ c: UInt8) -> Bool { isLetter(c) || isDigit(c) }
    private static func isQuote(_ c: UInt8) -> Bool { c == UInt8(ascii: "\"") || c == UInt8(ascii: "'") || c == UInt8(ascii: "`") }
    private static func isEnd(_ c: UInt8) -> Bool { c == UInt8(ascii: ";") || c == UInt8(ascii: "&") || c == UInt8(ascii: ",") || c == UInt8(ascii: "|") || c == UInt8(ascii: ")") }
    private static func isBase64(_ c: UInt8) -> Bool { isAlnum(c) || c == UInt8(ascii: "+") || c == UInt8(ascii: "/") || c == UInt8(ascii: "=") }
}
