//
//  IOSHardwareReturnTests.swift
//  SwiftTermTests
//
//  A hardware keyboard's Return reaches the view as text, a line feed, after
//  the press that UIKit hands it first. These pin that what was held with the
//  key arrives with it where a program asked for the kitty keyboard protocol,
//  as `press(.enter, modifiers:)` sends it, and that without the protocol, and
//  without a modifier, Return is what it was. And that the press lasts as long
//  as the key is down and no longer: a key that is held repeats as itself, and
//  nothing of it is left for a line feed that comes from elsewhere afterwards.
//

#if os(iOS)
import UIKit
import Testing
@testable import SwiftTerm

@MainActor
@Suite(.serialized)
struct IOSHardwareReturnTests {
    /// Keeps what the view sends the way typed input goes.
    private final class Typed: TerminalViewDelegate {
        var bytes: [UInt8] = []

        func take() -> String {
            defer { bytes = [] }
            return String(decoding: bytes, as: UTF8.self)
        }

        func send(source: TerminalView, data: ArraySlice<UInt8>) {
            bytes += data
        }
        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
        func setTerminalTitle(source: TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        func scrolled(source: TerminalView, position: Double) {}
        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
        func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
    }

    /// A key as UIKit hands one of a hardware keyboard to the view.
    private final class HardwareKey: UIKey {
        private let code: UIKeyboardHIDUsage
        private let flags: UIKeyModifierFlags
        private let typed: String

        init(_ code: UIKeyboardHIDUsage, _ flags: UIKeyModifierFlags, typing typed: String = "\r") {
            self.code = code
            self.flags = flags
            self.typed = typed
            super.init()
        }

        required init?(coder: NSCoder) {
            nil
        }

        override var keyCode: UIKeyboardHIDUsage { code }
        override var modifierFlags: UIKeyModifierFlags { flags }
        override var characters: String { typed }
        override var charactersIgnoringModifiers: String { typed.lowercased() }
    }

    private final class HardwarePress: UIPress {
        private let pressed: UIKey

        init(_ key: UIKey) {
            pressed = key
            super.init()
        }

        override var key: UIKey? { pressed }
        override var phase: UIPress.Phase { .began }
        override var type: UIPress.PressType { .select }
    }

    private func makeView(asking mode: String) -> (TerminalView, Typed) {
        let view = TerminalView(frame: CGRect(x: 0, y: 0, width: 390, height: 300))
        let typed = Typed()
        view.terminalDelegate = typed
        view.layoutIfNeeded()
        view.feed(text: mode)
        _ = typed.take()
        return (view, typed)
    }

    /// Return on a hardware keyboard, with what is held: the press, and then
    /// the line feed UIKit inserts for it.
    private func hardwareReturn(_ flags: UIKeyModifierFlags, in view: TerminalView, _ typed: Typed) -> String {
        let press = HardwarePress(HardwareKey(.keyboardReturnOrEnter, flags))
        view.pressesBegan([press], with: nil)
        view.insertText("\n")
        let sent = typed.take()
        view.pressesEnded([press], with: nil)
        _ = typed.take()
        return sent
    }

    private nonisolated static let disambiguate = "\u{1b}[>1u"
    private nonisolated static let allKeys = "\u{1b}[>9u"

    /// Shift-Return is the key the protocol says, whichever of its flags the
    /// program set: what `press(.enter, modifiers: .shift)` sends.
    @Test(arguments: [disambiguate, allKeys])
    func shiftReturnIsEncodedWhereAProgramAskedForTheProtocol(mode: String) {
        let (view, typed) = makeView(asking: mode)
        let (other, fromTheCall) = makeView(asking: mode)

        other.press(.enter, modifiers: .shift)

        #expect(hardwareReturn(.shift, in: view, typed) == "\u{1b}[13;2u")
        #expect(fromTheCall.take() == "\u{1b}[13;2u")
    }

    /// Return alone is what it was: a carriage return where the program asked
    /// to tell keys apart, the key's code where it asked for every key.
    @Test func returnAloneIsUnchanged() {
        let (view, typed) = makeView(asking: Self.disambiguate)
        #expect(hardwareReturn([], in: view, typed) == "\r")

        let (all, typedAll) = makeView(asking: Self.allKeys)
        #expect(hardwareReturn([], in: all, typedAll) == "\u{1b}[13u")
    }

    /// Caps Lock is no modifier of Return: with it on, Return stays Return.
    @Test func capsLockDoesNotMakeReturnAnotherKey() {
        let (view, typed) = makeView(asking: Self.disambiguate)
        #expect(hardwareReturn(.alphaShift, in: view, typed) == "\r")
    }

    /// Without the protocol, Shift-Return is a plain Return, as before.
    @Test func withoutTheProtocolShiftReturnIsAPlainReturn() {
        let (view, typed) = makeView(asking: "")
        #expect(hardwareReturn(.shift, in: view, typed) == "\r")
    }

    /// A line feed that no press of Return brought, as the software keyboard's,
    /// is a plain Return: with no key before it, after another key that was
    /// pressed with Shift, and after a Shift-Return that was typed and let go.
    @Test func theSoftwareKeyboardsReturnIsUnchanged() {
        let (view, typed) = makeView(asking: Self.disambiguate)

        view.insertText("\n")
        #expect(typed.take() == "\r")

        let letter = HardwarePress(HardwareKey(.keyboardA, .shift, typing: "A"))

        view.pressesBegan([letter], with: nil)
        view.insertText("A")
        view.pressesEnded([letter], with: nil)
        #expect(typed.take() == "A")

        view.insertText("\n")
        #expect(typed.take() == "\r")

        #expect(hardwareReturn(.shift, in: view, typed) == "\u{1b}[13;2u")

        view.insertText("\n")
        #expect(typed.take() == "\r")
    }

    /// A key that is held repeats: UIKit inserts its line feed again and again,
    /// with no other press. Each is the key that went down, also once Shift is
    /// up before Return is, so that a Shift-Return held too long is never a new
    /// line and then a line that is sent. With the key up it is over.
    @Test func aShiftReturnThatIsHeldRepeatsAsItself() {
        let (view, typed) = makeView(asking: Self.disambiguate)
        let shift = HardwarePress(HardwareKey(.keyboardLeftShift, .shift, typing: ""))
        let press = HardwarePress(HardwareKey(.keyboardReturnOrEnter, .shift))

        view.pressesBegan([shift], with: nil)
        view.pressesBegan([press], with: nil)
        view.insertText("\n")
        view.insertText("\n")
        #expect(typed.take() == "\u{1b}[13;2u\u{1b}[13;2u")

        view.pressesEnded([shift], with: nil)
        view.insertText("\n")
        #expect(typed.take() == "\u{1b}[13;2u")

        view.pressesEnded([press], with: nil)
        _ = typed.take()
        view.insertText("\n")
        #expect(typed.take() == "\r")
    }

    /// A plain Return that is held repeats as plain Returns.
    @Test func aReturnThatIsHeldRepeatsAsReturn() {
        let (view, typed) = makeView(asking: Self.disambiguate)
        let press = HardwarePress(HardwareKey(.keyboardReturnOrEnter, []))

        view.pressesBegan([press], with: nil)
        view.insertText("\n")
        view.insertText("\n")
        #expect(typed.take() == "\r\r")

        view.pressesEnded([press], with: nil)
    }

    /// A quick tap: UIKit inserts a press's text a moment after it says the
    /// press, which can be after the key is up again. That one line feed is
    /// still the key's, and the next is not.
    @Test func aReturnLetGoBeforeItsLineFeedIsStillItself() {
        let (view, typed) = makeView(asking: Self.disambiguate)
        let press = HardwarePress(HardwareKey(.keyboardReturnOrEnter, .shift))

        view.pressesBegan([press], with: nil)
        view.pressesEnded([press], with: nil)
        _ = typed.take()
        view.insertText("\n")
        #expect(typed.take() == "\u{1b}[13;2u")

        view.insertText("\n")
        #expect(typed.take() == "\r")
    }

    /// A press of Shift-Return that brought no line feed, as one UIKit took for
    /// something else, is forgotten soon after the key is up: a line feed that
    /// comes later from elsewhere is a plain Return.
    @Test func aPressThatBroughtNoLineFeedIsForgotten() async {
        let (view, typed) = makeView(asking: Self.disambiguate)
        let press = HardwarePress(HardwareKey(.keyboardReturnOrEnter, .shift))

        view.hardwareReturnGrace = 0.05
        view.pressesBegan([press], with: nil)
        view.pressesEnded([press], with: nil)
        _ = typed.take()
        try? await Task.sleep(for: .milliseconds(300))

        view.insertText("\n")
        #expect(typed.take() == "\r")
    }

    /// Another key ends the Return key's repeats, as only the last key repeats:
    /// also where no word of the Return key's release came.
    @Test func anotherKeyEndsTheReturnKeysRepeats() {
        let (view, typed) = makeView(asking: Self.disambiguate)
        let press = HardwarePress(HardwareKey(.keyboardReturnOrEnter, .shift))
        let letter = HardwarePress(HardwareKey(.keyboardA, [], typing: "a"))

        view.pressesBegan([press], with: nil)
        view.insertText("\n")
        #expect(typed.take() == "\u{1b}[13;2u")

        view.pressesBegan([letter], with: nil)
        view.insertText("a")
        view.pressesEnded([letter], with: nil)
        #expect(typed.take() == "a")

        view.insertText("\n")
        #expect(typed.take() == "\r")
    }
}
#endif
