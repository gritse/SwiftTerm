import Foundation
import Testing
@testable import SwiftTerm

/// `Terminal.restorableState()` and `Terminal.restore(_:)`: the character
/// sets, the pending wrap, and each screen's margins, tab stops, saved cursor
/// and kitty keyboard flags.
final class RestorableStateTests {

    /// The text of a row, with cells nothing was written to shown as spaces.
    private func row(_ terminal: Terminal, _ y: Int = 0) -> String {
        let text = terminal.getLine(row: y)?.translateToString(trimRight: true) ?? ""
        return String(text.map { $0 == "\u{0}" ? " " : $0 })
            .replacingOccurrences(of: " +$", with: "", options: .regularExpression)
    }

    private func cursor(_ terminal: Terminal) -> String {
        let location = terminal.getCursorLocation()
        return "\(location.x),\(location.y)"
    }

    /// A terminal of the same size that was given another one's state.
    private func restored(from terminal: Terminal) -> Terminal {
        let (copy, _) = TerminalTestHarness.makeTerminal(cols: terminal.cols, rows: terminal.rows)
        copy.restore(terminal.restorableState())
        return copy
    }

    // MARK: Reading

    @Test func newTerminalHasTheDefaults() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 20, rows: 5)
        let state = terminal.restorableState()

        #expect(state.characterSets == TerminalRestorableState.CharacterSets())
        #expect(!state.pendingWrap)
        for screen in [state.normal, state.alternate] {
            #expect(screen.tabStops == [0, 8, 16])
            #expect(screen.scrollTop == 0)
            #expect(screen.scrollBottom == 4)
            #expect(screen.marginLeft == 0)
            #expect(screen.marginRight == 19)
            #expect(screen.keyboardFlags == [])
            #expect(screen.keyboardFlagStack.isEmpty)
            #expect(screen.savedCursor.x == 0 && screen.savedCursor.y == 0)
        }
    }

    @Test func characterSetsAreReadAsTheirDesignators() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 20, rows: 5)
        terminal.feed(text: "\u{1b}(0\u{1b})A\u{1b}*B\u{1b}+2\u{0e}")
        let sets = terminal.restorableState().characterSets

        // `2` designates the same table as `0`, and reads as `0`.
        #expect(sets.designations == [UInt8(ascii: "0"), UInt8(ascii: "A"), nil, UInt8(ascii: "0")])
        #expect(sets.invoked == 1)
        #expect(sets.active == UInt8(ascii: "A"))
    }

    /// DECRC brings back the set in use without changing the designations.
    @Test func setInUseCanDifferFromTheOneInvoked() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 20, rows: 5)
        terminal.feed(text: "\u{1b}(0\u{1b}7\u{1b}(B\u{1b}8")
        let state = terminal.restorableState()

        #expect(state.characterSets.designations[0] == nil)
        #expect(state.characterSets.active == UInt8(ascii: "0"))
        #expect(state.normal.savedCursor.characterSet == UInt8(ascii: "0"))
    }

    @Test func tabStopsAProgramSetAreRead() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 30, rows: 5)
        terminal.feed(text: "\u{1b}[3g\u{1b}[1;11H\u{1b}H\u{1b}[1;21H\u{1b}H")

        #expect(terminal.restorableState().normal.tabStops == [10, 20])
        #expect(terminal.restorableState().alternate.tabStops == [0, 8, 16, 24])
    }

    @Test func pendingWrapIsReadAfterALastColumnWriteAndNotAfterAMoveThere() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 10, rows: 5)
        terminal.feed(text: String(repeating: "x", count: 10))
        #expect(terminal.restorableState().pendingWrap)

        terminal.feed(text: "\u{1b}[1;10H")
        #expect(cursor(terminal) == "9,0")
        #expect(!terminal.restorableState().pendingWrap)
    }

    @Test func kittyKeyboardStackIsReadForEachScreen() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 20, rows: 5)
        terminal.feed(text: "\u{1b}[=2;1u\u{1b}[>1u\u{1b}[>5u\u{1b}[?1049h\u{1b}[>8u")
        let state = terminal.restorableState()

        #expect(state.normal.keyboardFlagStack == [KittyKeyboardFlags(rawValue: 2), KittyKeyboardFlags(rawValue: 1)])
        #expect(state.normal.keyboardFlags == KittyKeyboardFlags(rawValue: 5))
        #expect(state.alternate.keyboardFlagStack == [[]])
        #expect(state.alternate.keyboardFlags == KittyKeyboardFlags(rawValue: 8))
    }

    /// The screen behind a full-screen program keeps its margins and what
    /// DECSC saved there, and both can be read while it is not shown.
    @Test func screenThatIsNotShownIsRead() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 20, rows: 10)
        terminal.feed(text: "\u{1b}[2;8r\u{1b}[?6h\u{1b}(0\u{1b}[31m\u{1b}[3;4H\u{1b}7\u{1b}[?6l\u{1b}[0m\u{1b}(B\u{1b}[?1047h")
        let normal = terminal.restorableState().normal

        #expect(terminal.isCurrentBufferAlternate)
        #expect(normal.scrollTop == 1)
        #expect(normal.scrollBottom == 7)
        #expect(normal.savedCursor.x == 3)
        #expect(normal.savedCursor.y == 3)
        #expect(normal.savedCursor.originMode)
        #expect(normal.savedCursor.characterSet == UInt8(ascii: "0"))
        #expect(normal.savedCursor.attribute != terminal.restorableState().alternate.savedCursor.attribute)
    }

    // MARK: Restoring

    @Test func restoredStateReadsBackTheSame() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 30, rows: 10)
        terminal.feed(text: "\u{1b}[3g\u{1b}[1;11H\u{1b}H\u{1b})0\u{0e}\u{1b}[>3u\u{1b}[2;9r\u{1b}[?69h\u{1b}[3;25s")
        terminal.feed(text: "\u{1b}[33;1m\u{1b}[?6h\u{1b}[2;2H\u{1b}7\u{1b}[?6l\u{1b}[?1049h\u{1b}[>1u\u{1b}[4;6r\u{1b}7")
        terminal.feed(text: "\u{1b}[?1049l\u{1b}[5;1H" + String(repeating: "x", count: 30))

        let copy = restored(from: terminal)

        #expect(copy.restorableState() == terminal.restorableState())
    }

    @Test func restoredCharacterSetsMapAsTheyDid() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 20, rows: 5)
        terminal.feed(text: "\u{1b}(0")
        let copy = restored(from: terminal)

        terminal.feed(text: "lqqk")
        copy.feed(text: "lqqk")

        #expect(row(copy) == "┌──┐")
        #expect(row(copy) == row(terminal))
    }

    @Test func restoredTabStopsAreWhereTabsGo() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 30, rows: 5)
        terminal.feed(text: "\u{1b}[3g\u{1b}[1;11H\u{1b}H\u{1b}[1;21H\u{1b}H\u{1b}[H")
        let copy = restored(from: terminal)

        terminal.feed(text: "a\tb\tc")
        copy.feed(text: "a\tb\tc")

        #expect(row(copy) == "a         b         c")
        #expect(row(copy) == row(terminal))
    }

    @Test func restoredPendingWrapWrapsTheNextCharacter() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 10, rows: 5)
        terminal.feed(text: String(repeating: "x", count: 10))
        let (copy, _) = TerminalTestHarness.makeTerminal(cols: 10, rows: 5)

        // The cells are not part of the state: write the same row first.
        copy.feed(text: String(repeating: "x", count: 9) + "\u{1b}[1;10Hx\u{1b}[1;10H")
        #expect(!copy.restorableState().pendingWrap)
        copy.restore(terminal.restorableState())

        terminal.feed(text: "Y")
        copy.feed(text: "Y")

        #expect(cursor(copy) == "1,1")
        #expect(row(copy, 1) == "Y")
        #expect(cursor(copy) == cursor(terminal))
    }

    @Test func restoredKittyStackPopsAsItDid() {
        let (terminal, delegate) = TerminalTestHarness.makeTerminal(cols: 20, rows: 5)
        terminal.feed(text: "\u{1b}[>1u\u{1b}[>5u")
        let (copy, copyDelegate) = TerminalTestHarness.makeTerminal(cols: 20, rows: 5)
        copy.restore(terminal.restorableState())

        terminal.feed(text: "\u{1b}[<u\u{1b}[?u")
        copy.feed(text: "\u{1b}[<u\u{1b}[?u")

        #expect(copyDelegate.sentData.last.map { String(decoding: $0, as: UTF8.self) } == "\u{1b}[?1u")
        #expect(copyDelegate.sentData.last == delegate.sentData.last)
    }

    @Test func restoredHiddenScreenComesBackWhenTheProgramLeaves() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 20, rows: 10)
        terminal.feed(text: "\u{1b}[3;8r\u{1b}[31m\u{1b}[4;6H\u{1b}[?1049h\u{1b}[0m\u{1b}[H")
        let (copy, _) = TerminalTestHarness.makeTerminal(cols: 20, rows: 10)
        copy.feed(text: "\u{1b}[?1047h")
        copy.restore(terminal.restorableState())

        terminal.feed(text: "\u{1b}[?1049lx")
        copy.feed(text: "\u{1b}[?1049lx")

        #expect(cursor(copy) == "6,3")
        #expect(cursor(copy) == cursor(terminal))
        #expect(copy.restorableState() == terminal.restorableState())
    }

    /// Places and margins that do not fit the screen are brought inside it.
    @Test func restoreKeepsPlacesInsideTheScreen() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 40, rows: 20)
        terminal.feed(text: "\u{1b}[5;18r\u{1b}[15;35H\u{1b}7\u{1b}[1;39H\u{1b}H")
        let (small, _) = TerminalTestHarness.makeTerminal(cols: 20, rows: 10)
        small.restore(terminal.restorableState())
        let normal = small.restorableState().normal

        #expect(normal.scrollTop == 4)
        #expect(normal.scrollBottom == 9)
        #expect(normal.marginRight == 19)
        #expect(normal.savedCursor.x == 19)
        #expect(normal.savedCursor.y == 9)
        #expect(normal.tabStops.allSatisfy { $0 < 20 })
    }
}
