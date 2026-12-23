import Foundation
import Testing
@testable import THCore

@Suite struct RendererTests {
    private func render(_ chunks: String..., cols: Int = 80, rows: Int = 24, full: Bool = false) -> [String] {
        let r = TerminalRenderer(cols: cols, rows: rows, includeFullScreenPrograms: full)
        chunks.forEach { r.feed(Data($0.utf8)) }
        return r.takeCommitted() + r.screenText()
    }

    @Test func appliesLineEditing() {
        #expect(render("lx\u{8} \u{8}s\r\n") == ["ls"])
        #expect(render("progress 10%\rprogress 99%\r\n") == ["progress 99%"])
        #expect(render("abcdef\u{1B}[3D\u{1B}[K\r\n") == ["abc"])
        #expect(render("ls\u{1B}[90m -la\u{1B}[39m\u{1B}[4D\u{1B}[K\r\n") == ["ls"])
    }
    @Test func joinsWrappedLinesAndHidesZshEndOfLineMark() {
        #expect(render("abcdefgh\r\nx", cols: 5) == ["abcdefgh", "x"])
        #expect(render("\u{1B}[7m%\u{1B}[27m" + String(repeating: " ", count: 9) + "\r \r$ ", cols: 10) == ["$"])
    }
    @Test func survivesSequencesSplitAnywhere() {
        let text = "\u{1B}[1;31mréd 日本\u{1B}[0m\u{1B}]0;title\u{7} ok\r\nnext"
        let whole = render(text)
        #expect(whole == ["réd 日本 ok", "next"])
        let r = TerminalRenderer()
        for b in Data(text.utf8) { r.feed(Data([b])) }
        #expect(r.screenText() == whole)
    }
    /// Whole chunks take a faster path than single bytes; both must give the same text.
    @Test func chunkSizeDoesNotMatter() {
        let pool = ["abc", "0123456789", " ", "\r\n", "\r", "\u{8}", "\t", "é", "日", "e\u{301}", "\u{1B}[3D", "\u{1B}[K", "\u{1B}[2A", "\u{1B}[5G", "\u{1B}[31m"]
        for _ in 0..<200 {
            let data = Data((0..<120).map { _ in pool.randomElement()! }.joined().utf8), cols = Int.random(in: 2...24)
            let whole = TerminalRenderer(cols: cols, rows: 6), single = TerminalRenderer(cols: cols, rows: 6)
            whole.feed(data)
            for b in data { single.feed(Data([b])) }
            #expect(whole.takeCommitted() + whole.screenText() == single.takeCommitted() + single.screenText())
        }
    }
    @Test func keepsWhatClearWipes() {
        #expect(render("before\r\n\u{1B}[H\u{1B}[2J\u{1B}[3Jafter") == ["before", "after"])
    }
    @Test func fullScreenProgramsOnlyForSearch() {
        let vim = "a\r\n\u{1B}[?1049h\u{1B}[2J\u{1B}[Hinside\u{1B}[?1049lb"
        #expect(render(vim) == ["a", "b"])
        #expect(render(vim, full: true).contains("inside"))
        let tmux = "\u{1B}[?1049hpane\u{1B}[H\u{1B}[2J\u{1B}[?1049l"
        #expect(render(tmux, full: true).contains("pane"))
    }
    @Test func scrollsLongOutput() {
        let lines = (0..<500).map { "line \($0)" }
        #expect(render(lines.joined(separator: "\r\n"), rows: 10) == lines)
    }
    /// A crash here would close the user's terminal.
    @Test func survivesGarbage() {
        var g = SystemRandomNumberGenerator()
        let pool = Array("\u{1B}[];?0123456789HJKPX@ABCDEFGdmhlM78\r\n\u{8}\tab%".utf8) + [0xc3, 0xe2, 0xf0, 0x9f, 0x80, 0xff]
        for _ in 0..<300 {
            let r = TerminalRenderer(cols: Int.random(in: 0...20), rows: Int.random(in: 0...6), includeFullScreenPrograms: true)
            var s = ReplaySanitizer()
            for _ in 0..<8 {
                let d = Data((0..<200).map { _ in pool.randomElement(using: &g)! })
                r.feed(d)
                _ = s.process(d)
                r.resize(cols: Int.random(in: 0...20), rows: Int.random(in: 0...6))
            }
            r.feed(Data("\u{1B}[?1049h\u{1B}[999999999999;99999999H\u{1B}[99999999@x\u{1B}[99999999P\u{1B}[?1049l".utf8))
            _ = r.takeCommitted() + r.screenText()
        }
    }
}
