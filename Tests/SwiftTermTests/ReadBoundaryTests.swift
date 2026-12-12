import Testing
@testable import SwiftTerm

/// The same bytes give the same screen however the reads that bring them are
/// cut: each case is fed in one piece, cut in two at every point, and one byte
/// at a time.
final class ReadBoundaryTests {
    private func makeTerminal() -> Terminal {
        TerminalTestHarness.makeTerminal(cols: 20, rows: 4).terminal
    }

    /// The screen with its attributes, and the cursor.
    private func state(of terminal: Terminal) -> String {
        let cursor = terminal.getCursorLocation()
        return terminal.contentSnapshot(region: .all).ansiRepresentation()
            + "\n@\(cursor.x),\(cursor.y)"
    }

    private func state(feeding chunks: [ArraySlice<UInt8>]) -> String {
        let terminal = makeTerminal()
        for chunk in chunks {
            terminal.feed(buffer: chunk)
        }
        return state(of: terminal)
    }

    private func line(_ row: Int, of terminal: Terminal) -> String {
        terminal.getLine(row: row)?.translateToString(trimRight: true, skipNullCellsFollowingWide: true) ?? ""
    }

    /// Feeds `bytes` in one piece and checks the first line and cursor, then
    /// checks that every cut, and byte-by-byte feeding, gives the same state.
    private func expectSameAtEveryCut(_ bytes: [UInt8], line expected: String, cursorX: Int,
                                      sourceLocation: SourceLocation = #_sourceLocation) {
        let whole = makeTerminal()
        whole.feed(byteArray: bytes)
        #expect(line(0, of: whole) == expected, sourceLocation: sourceLocation)
        #expect(whole.getCursorLocation().x == cursorX, sourceLocation: sourceLocation)

        let reference = state(of: whole)
        for cut in 1..<bytes.count {
            let split = state(feeding: [bytes[..<cut], bytes[cut...]])
            #expect(split == reference, "cut at \(cut)", sourceLocation: sourceLocation)
        }
        let single = state(feeding: bytes.indices.map { bytes[$0...$0] })
        #expect(single == reference, "byte by byte", sourceLocation: sourceLocation)
    }

    private func bytes(_ parts: Any...) -> [UInt8] {
        var result: [UInt8] = []
        for part in parts {
            if let text = part as? String {
                result += Array(text.utf8)
            } else if let byte = part as? Int {
                result.append(UInt8(byte))
            }
        }
        return result
    }

    // MARK: DEL

    @Test func delInTextIsIgnored() {
        expectSameAtEveryCut(bytes("a", 0x7F, "b|"), line: "ab|", cursorX: 3)
        expectSameAtEveryCut(bytes("é", 0x7F, "b|"), line: "éb|", cursorX: 3)
        expectSameAtEveryCut(bytes("日", 0x7F, "b|"), line: "日b|", cursorX: 4)
        expectSameAtEveryCut(bytes(0x7F, 0x7F, "x", 0x7F), line: "x", cursorX: 1)
    }

    @Test func delInALongASCIIRunIsIgnored() {
        let text = String(repeating: "abcdefgh", count: 4)
        expectSameAtEveryCut(bytes(text.prefix(13).description, 0x7F, text.dropFirst(13).prefix(6).description),
                             line: String(text.prefix(19)), cursorX: 19)
    }

    // MARK: Malformed UTF-8

    @Test func leadByteBeforeASCIIShowsAReplacementAndKeepsTheASCII() {
        expectSameAtEveryCut(bytes("a", 0xC3, "b"), line: "a\u{FFFD}b", cursorX: 3)
        expectSameAtEveryCut(bytes("a", 0xE2, 0x9C, "b"), line: "a\u{FFFD}b", cursorX: 3)
        expectSameAtEveryCut(bytes("a", 0xF0, 0x9F, 0x98, "b"), line: "a\u{FFFD}b", cursorX: 3)
    }

    @Test func leadByteBeforeAnotherCharacterKeepsThatCharacter() {
        expectSameAtEveryCut(bytes("a", 0xC3, "é"), line: "a\u{FFFD}é", cursorX: 3)
        expectSameAtEveryCut(bytes("a", 0xE2, 0x9C, 0xE2, 0x9C, 0x93), line: "a\u{FFFD}✓", cursorX: 3)
    }

    @Test func strayBytesEachShowAReplacement() {
        expectSameAtEveryCut(bytes("a", 0x80, "b"), line: "a\u{FFFD}b", cursorX: 3)
        expectSameAtEveryCut(bytes("a", 0xBF, 0xA9, "b"), line: "a\u{FFFD}\u{FFFD}b", cursorX: 4)
        expectSameAtEveryCut(bytes("a", 0xFF, 0xF8, "b"), line: "a\u{FFFD}\u{FFFD}b", cursorX: 4)
    }

    @Test func overlongSurrogateAndOutOfRangeFormsShowAReplacementPerByte() {
        // C0 AF: overlong "/". E0 80 80: overlong NUL. ED A0 80: a surrogate.
        // F4 90 80 80: above U+10FFFF. None has a valid prefix longer than its
        // lead byte, so each byte is a replacement of its own.
        expectSameAtEveryCut(bytes("a", 0xC0, 0xAF, "b"), line: "a\u{FFFD}\u{FFFD}b", cursorX: 4)
        expectSameAtEveryCut(bytes("a", 0xE0, 0x80, 0x80, "b"),
                             line: "a\u{FFFD}\u{FFFD}\u{FFFD}b", cursorX: 5)
        expectSameAtEveryCut(bytes("a", 0xED, 0xA0, 0x80, "b"),
                             line: "a\u{FFFD}\u{FFFD}\u{FFFD}b", cursorX: 5)
        expectSameAtEveryCut(bytes("a", 0xF4, 0x90, 0x80, 0x80, "b"),
                             line: "a\u{FFFD}\u{FFFD}\u{FFFD}\u{FFFD}b", cursorX: 6)
    }

    @Test func incompleteCharacterAtTheEndOfAReadWaitsForTheNext() {
        expectSameAtEveryCut(bytes("last", 0xC3, "next-ok"), line: "last\u{FFFD}next-ok", cursorX: 12)
        let terminal = makeTerminal()
        terminal.feed(byteArray: bytes("last", 0xC3))
        #expect(line(0, of: terminal) == "last")
        terminal.feed(byteArray: bytes(0xA9, "!"))
        #expect(line(0, of: terminal) == "lasté!")
    }

    @Test func controlEndsAnIncompleteCharacter() {
        let input = bytes("a", 0xE2, 0x9C, "\r\nb", 0xC3, "\u{1b}[1mc")
        let whole = makeTerminal()
        whole.feed(byteArray: input)
        #expect(line(0, of: whole) == "a\u{FFFD}")
        #expect(line(1, of: whole) == "b\u{FFFD}c")
        let reference = state(of: whole)
        for cut in 1..<input.count {
            #expect(state(feeding: [input[..<cut], input[cut...]]) == reference, "cut at \(cut)")
        }
    }

    @Test func wellFormedTextIsUnchangedAtEveryCut() {
        expectSameAtEveryCut(bytes("hé ✓日🎉e\u{301}"), line: "hé ✓日🎉e\u{301}", cursorX: 9)
    }

    // MARK: EM

    @Test func emIsAControlLikeTheOthers() {
        expectSameAtEveryCut(bytes("ab", 0x19, "cd"), line: "abcd", cursorX: 4)
        // It ends a character left incomplete, as any control does.
        expectSameAtEveryCut(bytes(0xE1, 0x80, 0x19, 0x80), line: "\u{FFFD}\u{FFFD}", cursorX: 2)
    }

    @Test func emInsideACommandDoesNotEndIt() {
        let (terminal, delegate) = TerminalTestHarness.makeTerminal(cols: 20, rows: 4)
        terminal.feed(byteArray: bytes("\u{1b}]2;ti", 0x19, "tle\u{07}x"))
        #expect(delegate.terminalTitles.last == "title")
        #expect(line(0, of: terminal) == "x")
    }

    // MARK: RIS

    @Test func sequenceAfterAResetReadsTheSameAtEveryCut() {
        let input = bytes("ab\u{1b}c\u{1b}[31mX\u{1b}]2;t\u{07}Y")
        let whole = makeTerminal()
        whole.feed(byteArray: input)
        #expect(line(0, of: whole) == "XY")
        let reference = state(of: whole)
        for cut in 1..<input.count {
            #expect(state(feeding: [input[..<cut], input[cut...]]) == reference, "cut at \(cut)")
        }
    }

    // MARK: Random streams

    /// SplitMix64, so that every run makes the same streams.
    private struct Numbers: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
    }

    private static let parts: [[UInt8]] = [
        [0x1B], [0x1B, 0x63], [0x7F], [0x80], [0x9C], [0xA9], [0xBF], [0xC3], [0xE2, 0x9C], [0xF0, 0x9F],
        [0xFF], [0x07], [0x0A], [0x0D], [0x18], [0x00], [0x19], [0x1A], [0x0E], [0x0F],
        [0x1B, 0x9B], [0x1B, 0x90], [0x1B, 0x9D], [0x1B, 0x9F],
    ] + [
        "a", "b", "hello ", "é", "✓", "日", "🎉", "\u{301}", "[", "]", ";", "1", "3", "m", "c", "\\",
        "\u{1b}[31m", "\u{1b}[0m", "\u{1b}]2;title\u{07}", "\u{1b}[2J", "\u{1b}[3;4H", "\r\n", "\u{1b})0", "q",
    ].map { Array($0.utf8) }

    @Test(arguments: 1...40 as ClosedRange<UInt64>)
    func randomStreamsReadTheSameHoweverTheyAreCut(seed: UInt64) {
        var numbers = Numbers(state: seed)
        var stream: [UInt8] = []
        for _ in 1...120 {
            stream += Self.parts.randomElement(using: &numbers) ?? []
        }
        stream += Array("\u{18}end".utf8)

        let whole = makeTerminal()
        whole.feed(byteArray: stream)
        let reference = state(of: whole)

        var chunks: [ArraySlice<UInt8>] = []
        var rest = stream[...]
        while !rest.isEmpty {
            let chunk = rest.prefix(Int.random(in: 1...12, using: &numbers))
            chunks.append(chunk)
            rest = rest.dropFirst(chunk.count)
        }
        #expect(state(feeding: chunks) == reference)
    }

    // MARK: OSC 4

    @Test func paletteColorSurvivesAForegroundChangeInTheSameWrite() {
        let terminal = makeTerminal()
        terminal.feed(text: "\u{1b}]4;2;#ff0000\u{07}\u{1b}]10;#ffff00\u{07}")
        #expect(terminal.ansiColors[2] == Color(red8: 0xff, green8: 0, blue8: 0))
        #expect(terminal.foregroundColor == Color(red8: 0xff, green8: 0xff, blue8: 0))

        terminal.feed(text: "\u{1b}]4;3;#00ff00\u{07}\u{1b}]11;#101010\u{07}")
        #expect(terminal.ansiColors[2] == Color(red8: 0xff, green8: 0, blue8: 0))
        #expect(terminal.ansiColors[3] == Color(red8: 0, green8: 0xff, blue8: 0))

        // OSC 104 gives the color back: the default for the current colors.
        terminal.feed(text: "\u{1b}]104;2\u{07}")
        #expect(terminal.ansiColors[2] == terminal.defaultAnsiColors[2])
        #expect(terminal.ansiColors[2] != Color(red8: 0xff, green8: 0, blue8: 0))
    }

    @Test func colorSetToItsDefaultStaysWhenTheForegroundChanges() {
        let terminal = makeTerminal()
        let set = terminal.ansiColors[232]
        let other = terminal.ansiColors[233]
        terminal.feed(text: "\u{1b}]4;232;\(set.formatAsXcolor())\u{07}\u{1b}]10;#ffff00\u{07}")
        #expect(terminal.ansiColors[232] == set)
        #expect(terminal.ansiColors[233] == terminal.defaultAnsiColors[233])
        #expect(terminal.ansiColors[233] != other)
        #expect(terminal.isPaletteColorSetByProgram(index: 232))
        #expect(!terminal.isPaletteColorSetByProgram(index: 233))

        // A newly installed palette gives every color back.
        terminal.installPalette(colors: Array(terminal.installedColors))
        #expect(terminal.ansiColors == terminal.defaultAnsiColors)
        #expect(!terminal.isPaletteColorSetByProgram(index: 232))
    }

    @Test func foregroundChangeStillMovesTheColorsThatFollowIt() {
        let terminal = makeTerminal()
        let before = terminal.ansiColors
        terminal.feed(text: "\u{1b}]10;#ffff00\u{07}")
        #expect(terminal.ansiColors == terminal.defaultAnsiColors)
        #expect(terminal.ansiColors != before)
    }
}
