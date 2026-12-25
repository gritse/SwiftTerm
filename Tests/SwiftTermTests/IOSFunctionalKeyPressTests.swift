//
//  IOSFunctionalKeyPressTests.swift
//  SwiftTermTests
//
//  A host with keys of its own on screen presses a functional key with
//  `press(_:modifiers:)`. These hold what it sends to what a hardware
//  keyboard's key sends, in each of the modes a program can ask for, and pin
//  the sequences themselves.
//

#if os(iOS)
import UIKit
import Testing
@testable import SwiftTerm

@MainActor
@Suite(.serialized)
struct IOSFunctionalKeyPressTests {
    typealias Key = TerminalView.FunctionalKey

    // MARK: What a program asked for

    /// The modes of the keyboard a program can be in, with what turns each on.
    enum Mode: String, CaseIterable, CustomTestStringConvertible {
        case legacy = ""
        case applicationCursor = "\u{1b}[?1h"
        case disambiguate = "\u{1b}[>1u"
        case disambiguateWithEvents = "\u{1b}[>3u"
        case allKeys = "\u{1b}[>9u"
        case allKeysWithEvents = "\u{1b}[>11u"
        case everything = "\u{1b}[>31u"
        case disambiguateWithApplicationCursor = "\u{1b}[?1h\u{1b}[>1u"
        case legacyOnTheAlternateScreen = "\u{1b}[?1049h"

        var testDescription: String {
            String(describing: self)
        }
    }

    static let modifierSets: [KittyKeyboardModifiers] = [
        [], .shift, .alt, .ctrl,
        [.shift, .alt], [.shift, .ctrl], [.alt, .ctrl], [.shift, .alt, .ctrl],
    ]

    // MARK: The view and what it sends

    /// Keeps what the view sends the way typed input goes.
    private final class Typed: TerminalViewDelegate {
        var bytes: [UInt8] = []

        func take() -> [UInt8] {
            defer { bytes = [] }
            return bytes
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

    /// A view that counts what its terminal answers by itself, as a host does
    /// that tells an answer from what was typed.
    private final class AnswerCountingView: TerminalView {
        nonisolated(unsafe) var answers = 0

        nonisolated override func send(source: Terminal, data: ArraySlice<UInt8>) {
            answers += 1
            super.send(source: source, data: data)
        }
    }

    private func makeView(in mode: Mode) -> (TerminalView, Typed) {
        let view = TerminalView(frame: CGRect(x: 0, y: 0, width: 390, height: 300))
        let typed = Typed()
        view.terminalDelegate = typed
        view.layoutIfNeeded()
        view.feed(text: mode.rawValue)
        _ = typed.take()
        return (view, typed)
    }

    // MARK: A hardware keyboard's key

    /// A key as UIKit hands one of a hardware keyboard to the view.
    private final class HardwareKey: UIKey {
        private let code: UIKeyboardHIDUsage
        private let flags: UIKeyModifierFlags

        init(_ code: UIKeyboardHIDUsage, _ flags: UIKeyModifierFlags) {
            self.code = code
            self.flags = flags
            super.init()
        }

        required init?(coder: NSCoder) {
            nil
        }

        override var keyCode: UIKeyboardHIDUsage { code }
        override var modifierFlags: UIKeyModifierFlags { flags }
        override var characters: String { "" }
        override var charactersIgnoringModifiers: String { "" }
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

    /// The key codes of the keys UIKit hands the view as presses. Enter and
    /// Backspace are not among them: those reach the view as text.
    private static let hardwareCodes: [(Key, UIKeyboardHIDUsage)] = [
        (.escape, .keyboardEscape),
        (.tab, .keyboardTab),
        (.delete, .keyboardDeleteForward),
        (.up, .keyboardUpArrow),
        (.down, .keyboardDownArrow),
        (.left, .keyboardLeftArrow),
        (.right, .keyboardRightArrow),
        (.home, .keyboardHome),
        (.end, .keyboardEnd),
        (.pageUp, .keyboardPageUp),
        (.pageDown, .keyboardPageDown),
    ]

    private func hardwareFlags(_ modifiers: KittyKeyboardModifiers) -> UIKeyModifierFlags {
        var flags: UIKeyModifierFlags = []
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.alt) { flags.insert(.alternate) }
        if modifiers.contains(.ctrl) { flags.insert(.control) }
        return flags
    }

    /// What the press of a hardware keyboard's key sends, without what follows
    /// when the key is held or let go.
    private func hardwareBytes(_ code: UIKeyboardHIDUsage,
                               _ modifiers: KittyKeyboardModifiers,
                               in view: TerminalView,
                               _ typed: Typed) -> [UInt8] {
        let press = HardwarePress(HardwareKey(code, hardwareFlags(modifiers)))
        view.pressesBegan([press], with: nil)
        let bytes = typed.take()
        view.pressesEnded([press], with: nil)
        _ = typed.take()
        return bytes
    }

    private func text(_ bytes: [UInt8]) -> String {
        String(decoding: bytes, as: UTF8.self)
            .replacingOccurrences(of: "\u{1b}", with: "ESC ")
            .replacingOccurrences(of: "\u{7f}", with: "DEL")
            .replacingOccurrences(of: "\u{8}", with: "BS")
            .replacingOccurrences(of: "\t", with: "HT")
            .replacingOccurrences(of: "\r", with: "CR")
    }

    // MARK: Against the hardware path

    /// Every key a hardware keyboard hands the view as a press sends the same
    /// from `press(_:modifiers:)`, whatever the program asked for and whichever
    /// of shift, option and control are held: also a page key that only
    /// scrolls, which sends nothing either way.
    @Test(arguments: Mode.allCases)
    func aPressSendsWhatAHardwareKeySends(mode: Mode) {
        let (view, typed) = makeView(in: mode)

        for (key, code) in Self.hardwareCodes {
            for modifiers in Self.modifierSets {
                let hardware = hardwareBytes(code, modifiers, in: view, typed)
                let sent = view.press(key, modifiers: modifiers)
                let pressed = typed.take()

                #expect(pressed == hardware,
                        "\(key) with \(modifiers.rawValue): \(text(pressed)) for \(text(hardware))")
                #expect(sent == !pressed.isEmpty)
            }
        }
    }

    /// Enter and Backspace of a hardware keyboard reach the view as text, a
    /// line feed and a deletion. Without a modifier the call goes that way.
    @Test(arguments: Mode.allCases)
    func enterAndBackspaceGoTheWayOfTheKeyboardsOwn(mode: Mode) {
        let (view, typed) = makeView(in: mode)

        view.insertText("\n")
        let enter = typed.take()
        #expect(view.press(.enter))
        #expect(typed.take() == enter)

        view.deleteBackward()
        let backspace = typed.take()
        #expect(view.press(.backspace))
        #expect(typed.take() == backspace)
        #expect(!enter.isEmpty && !backspace.isEmpty)
    }

    // MARK: The sequences

    /// A key with its modifiers, and what it is to send.
    struct Row: Sendable, CustomTestStringConvertible {
        let key: Key
        let modifiers: KittyKeyboardModifiers
        let expected: String

        init(_ key: Key, _ modifiers: KittyKeyboardModifiers, _ expected: String) {
            self.key = key
            self.modifiers = modifiers
            self.expected = expected
        }

        var testDescription: String {
            "\(key) with modifiers \(modifiers.rawValue)"
        }
    }

    private func expect(_ row: Row, in mode: Mode,
                        sourceLocation: SourceLocation = #_sourceLocation) {
        let (view, typed) = makeView(in: mode)

        #expect(view.press(row.key, modifiers: row.modifiers), sourceLocation: sourceLocation)
        #expect(text(typed.take()) == text(Array(row.expected.utf8)), sourceLocation: sourceLocation)
    }

    nonisolated static let legacyRows: [Row] = [
        Row(.escape, [], "\u{1b}"),
        Row(.escape, .alt, "\u{1b}\u{1b}"),
        Row(.tab, [], "\t"),
        Row(.tab, .shift, "\u{1b}[Z"),
        Row(.tab, .alt, "\u{1b}\t"),
        Row(.enter, [], "\r"),
        Row(.enter, .shift, "\r"),
        Row(.enter, .alt, "\u{1b}\r"),
        Row(.backspace, [], "\u{7f}"),
        Row(.backspace, .ctrl, "\u{8}"),
        Row(.backspace, .alt, "\u{1b}\u{7f}"),
        Row(.delete, [], "\u{1b}[3~"),
        Row(.delete, .shift, "\u{1b}[3;2~"),
        Row(.up, [], "\u{1b}[A"),
        Row(.down, [], "\u{1b}[B"),
        Row(.right, [], "\u{1b}[C"),
        Row(.left, [], "\u{1b}[D"),
        Row(.home, [], "\u{1b}[H"),
        Row(.end, [], "\u{1b}[F"),
        Row(.up, .shift, "\u{1b}[1;2A"),
        Row(.left, .alt, "\u{1b}[1;3D"),
        Row(.right, .ctrl, "\u{1b}[1;5C"),
        Row(.home, [.shift, .ctrl], "\u{1b}[1;6H"),
        Row(.end, [.shift, .alt, .ctrl], "\u{1b}[1;8F"),
        Row(.pageUp, .shift, "\u{1b}[5;2~"),
        Row(.pageDown, .ctrl, "\u{1b}[6;5~"),
    ]

    /// What a program that asked for nothing is sent.
    @Test(arguments: IOSFunctionalKeyPressTests.legacyRows)
    func legacySequences(row: Row) {
        expect(row, in: .legacy)
    }

    nonisolated static let applicationCursorRows: [Row] = [
        Row(.up, [], "\u{1b}OA"),
        Row(.down, [], "\u{1b}OB"),
        Row(.right, [], "\u{1b}OC"),
        Row(.left, [], "\u{1b}OD"),
        Row(.home, [], "\u{1b}OH"),
        Row(.end, [], "\u{1b}OF"),
        Row(.up, .ctrl, "\u{1b}[1;5A"),
        Row(.pageUp, [], "\u{1b}[5~"),
        Row(.pageDown, [], "\u{1b}[6~"),
        Row(.escape, [], "\u{1b}"),
    ]

    /// The cursor keys' application mode changes the keys without a modifier,
    /// and has the page keys sent.
    @Test(arguments: IOSFunctionalKeyPressTests.applicationCursorRows)
    func applicationCursorSequences(row: Row) {
        expect(row, in: .applicationCursor)
    }

    nonisolated static let disambiguatedRows: [Row] = [
        Row(.escape, [], "\u{1b}[27u"),
        Row(.escape, .shift, "\u{1b}[27;2u"),
        Row(.tab, [], "\t"),
        Row(.tab, .shift, "\u{1b}[9;2u"),
        Row(.enter, [], "\r"),
        Row(.enter, .shift, "\u{1b}[13;2u"),
        Row(.enter, .ctrl, "\u{1b}[13;5u"),
        Row(.enter, .alt, "\u{1b}[13;3u"),
        Row(.backspace, [], "\u{7f}"),
        Row(.backspace, .ctrl, "\u{1b}[127;5u"),
        Row(.backspace, .alt, "\u{1b}[127;3u"),
        Row(.delete, [], "\u{1b}[3~"),
        Row(.up, [], "\u{1b}[A"),
        Row(.up, .alt, "\u{1b}[1;3A"),
        Row(.home, [], "\u{1b}[H"),
        Row(.pageUp, .shift, "\u{1b}[5;2~"),
    ]

    /// A program that asked to tell keys apart (`CSI > 1 u`) gets Escape as a
    /// key of its own, and Enter, Tab and Backspace with their modifiers.
    @Test(arguments: IOSFunctionalKeyPressTests.disambiguatedRows)
    func disambiguatedSequences(row: Row) {
        expect(row, in: .disambiguate)
    }

    nonisolated static let allKeysRows: [Row] = [
        Row(.escape, [], "\u{1b}[27u"),
        Row(.tab, [], "\u{1b}[9u"),
        Row(.tab, .shift, "\u{1b}[9;2u"),
        Row(.enter, [], "\u{1b}[13u"),
        Row(.enter, .shift, "\u{1b}[13;2u"),
        Row(.backspace, [], "\u{1b}[127u"),
        Row(.backspace, .ctrl, "\u{1b}[127;5u"),
        Row(.up, [], "\u{1b}[A"),
        Row(.delete, .ctrl, "\u{1b}[3;5~"),
    ]

    /// A program that asked for every key as an escape code (`CSI > 9 u`)
    /// gets Enter, Tab and Backspace so too, without a modifier.
    @Test(arguments: IOSFunctionalKeyPressTests.allKeysRows)
    func allKeysSequences(row: Row) {
        expect(row, in: .allKeys)
    }

    /// The kitty keyboard protocol has no application mode of the cursor
    /// keys: a program that asked for both is sent the keys the protocol's way.
    @Test func theProtocolComesBeforeTheCursorKeysMode() {
        expect(Row(.up, [], "\u{1b}[A"), in: .disambiguateWithApplicationCursor)
        expect(Row(.home, [], "\u{1b}[H"), in: .disambiguateWithApplicationCursor)
        expect(Row(.left, .shift, "\u{1b}[1;2D"), in: .disambiguateWithApplicationCursor)
        expect(Row(.pageUp, [], "\u{1b}[5~"), in: .disambiguateWithApplicationCursor)
    }

    /// A program that asked for the types of events is sent a press that
    /// names no type, which is a press, and the same bytes as without.
    @Test(arguments: Key.allCases)
    func aPressNamesNoEventType(key: Key) {
        for (plain, withEvents) in [(Mode.disambiguate, Mode.disambiguateWithEvents),
                                    (.allKeys, .allKeysWithEvents)] {
            let (view, typed) = makeView(in: plain)
            let (viewWithEvents, typedWithEvents) = makeView(in: withEvents)

            // Shift, so that a page key is sent and does not scroll.
            view.press(key, modifiers: .shift)
            viewWithEvents.press(key, modifiers: .shift)

            let bytes = typed.take()
            #expect(!bytes.isEmpty)
            #expect(typedWithEvents.take() == bytes)
            #expect(!text(bytes).contains(":"))
        }
    }

    // MARK: One press

    /// Nothing follows a press: no repeat, as of a key that is held, and no
    /// release, also for a program that asked for them. A hardware key that
    /// stays down repeats after 0.4 s.
    @Test func aPressIsNotHeldOrLetGo() async throws {
        let (view, typed) = makeView(in: .allKeysWithEvents)

        view.press(.up)
        view.press(.escape, modifiers: .ctrl)
        #expect(text(typed.take()) == "ESC [AESC [27;5u")

        try await Task.sleep(for: .milliseconds(700))
        #expect(typed.take().isEmpty)
    }

    // MARK: Held modifiers

    /// `ctrl` and meta that are held for one key count for this key, and are
    /// used up by it, as by a key that types. The view's own `ctrl` is the one
    /// that counts in a view without the library's row of keys, as a host
    /// with keys of its own has it.
    @Test func heldModifiersCountAndAreUsedUp() {
        let (view, typed) = makeView(in: .legacy)
        view.inputAccessoryView = nil

        view.controlModifier = true
        view.press(.right)
        #expect(text(typed.take()) == "ESC [1;5C")
        #expect(!view.controlModifier)

        view.metaModifier = true
        view.press(.left, modifiers: .shift)
        #expect(text(typed.take()) == "ESC [1;4D")
        #expect(!view.metaModifier)

        view.controlModifier = true
        view.metaModifier = true
        view.press(.enter)
        #expect(text(typed.take()) == "ESC CR")
        #expect(!view.controlModifier)
        #expect(!view.metaModifier)

        view.press(.right)
        #expect(text(typed.take()) == "ESC [C")
    }

    /// The `ctrl` of the library's row of keys is the one that counts while
    /// the view has that row, as for a key that types, and is let go too.
    @Test func theKeyRowsControlCounts() throws {
        let (view, typed) = makeView(in: .disambiguate)
        let row = try #require(view.inputAccessoryView as? TerminalAccessory)

        row.controlModifier = true
        view.press(.escape)

        #expect(text(typed.take()) == "ESC [27;5u")
        #expect(!row.controlModifier)
        #expect(!view.controlModifier)
    }

    /// Option is what the caller says it is: `alt` counts also where the
    /// Option key of a keyboard is left to type characters.
    @Test func altCountsWhateverOptionIs() {
        let (view, typed) = makeView(in: .legacy)
        view.optionAsMetaKey = false

        view.press(.left, modifiers: .alt)

        #expect(text(typed.take()) == "ESC [1;3D")
    }

    /// A program that did not ask for the kitty keyboard protocol has no
    /// sequence for a key with another modifier than shift, alt and ctrl.
    @Test func aLegacyKeyHasThreeModifiers() {
        let (legacy, typedLegacy) = makeView(in: .legacy)
        let (kitty, typedKitty) = makeView(in: .disambiguate)

        #expect(!legacy.press(.up, modifiers: .super))
        #expect(typedLegacy.take().isEmpty)
        #expect(kitty.press(.up, modifiers: .super))
        #expect(text(typedKitty.take()) == "ESC [1;9A")
    }

    /// The locks are no modifiers of a legacy sequence, and the key is sent
    /// as without them. A page key with the locks, `hyper` or `meta` alone
    /// is one without a modifier, and scrolls; with `super` it is a key that
    /// a legacy program has no sequence for.
    @Test func locksDoNotCountForALegacyKey() {
        let (view, typed) = makeView(in: .legacy)

        #expect(view.press(.up, modifiers: [.capsLock, .numLock]))
        #expect(view.press(.delete, modifiers: [.shift, .capsLock]))
        #expect(text(typed.take()) == "ESC [AESC [3;2~")

        for line in 0..<200 {
            view.feed(text: "line \(line)\r\n")
        }
        let bottom = view.terminal.buffer.yDisp
        for modifiers in [KittyKeyboardModifiers.capsLock, .numLock, .hyper, .meta] {
            #expect(!view.press(.pageUp, modifiers: modifiers))
            #expect(view.terminal.buffer.yDisp < bottom)
            #expect(!view.press(.pageDown, modifiers: modifiers))
            #expect(view.terminal.buffer.yDisp == bottom)
        }
        #expect(!view.press(.pageUp, modifiers: .super))
        #expect(view.terminal.buffer.yDisp == bottom)
        #expect(typed.take().isEmpty)
    }

    // MARK: While a text is composed

    /// While the input system composes a text, a hardware keyboard's key
    /// goes to it and not to the program. A key pressed here cannot go there,
    /// so it does nothing: nothing is sent, least of all a deletion for each
    /// character the program never had, nothing held is used up, and the
    /// composition stays. Once the host ended it, the key counts.
    @Test(arguments: [Mode.legacy, .disambiguate, .allKeys],
          [Key.backspace, .enter, .escape, .up])
    func aKeyDoesNothingWhileATextIsComposed(mode: Mode, key: Key) throws {
        let (view, typed) = makeView(in: mode)
        view.inputAccessoryView = nil
        view.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0))
        _ = typed.take()
        view.controlModifier = true
        view.metaModifier = true

        #expect(!view.press(key))
        #expect(!view.press(key, modifiers: .shift))

        #expect(typed.take().isEmpty)
        let marked = try #require(view.markedTextRange)
        #expect(view.text(in: marked) == "nihao")
        #expect(view.controlModifier)
        #expect(view.metaModifier)

        view.controlModifier = false
        view.metaModifier = false
        view.unmarkText()
        #expect(view.markedTextRange == nil)
        #expect(String(decoding: typed.take(), as: UTF8.self) == "nihao")

        #expect(view.press(key))
        #expect(!typed.take().isEmpty)
    }

    // MARK: The page keys

    /// A page key without a modifier scrolls what the view shows of the main
    /// screen and sends nothing, as a hardware keyboard's; on the alternate
    /// screen, which has nothing to scroll, it is sent.
    @Test func aPlainPageKeyScrollsTheMainScreen() {
        let (view, typed) = makeView(in: .legacy)
        for line in 0..<200 {
            view.feed(text: "line \(line)\r\n")
        }
        let bottom = view.terminal.buffer.yDisp

        #expect(!view.press(.pageUp))
        #expect(typed.take().isEmpty)
        #expect(view.terminal.buffer.yDisp < bottom)

        #expect(!view.press(.pageDown))
        #expect(typed.take().isEmpty)
        #expect(view.terminal.buffer.yDisp == bottom)

        view.feed(text: "\u{1b}[?1049h")
        #expect(view.press(.pageUp))
        #expect(view.press(.pageDown))
        #expect(text(typed.take()) == "ESC [5~ESC [6~")
    }

    // MARK: The way out

    /// What a key sends goes the way typed input goes, and never as the
    /// terminal's own answer, which a host may treat as no typing.
    @Test func aKeyIsTypedAndNoAnswer() {
        let view = AnswerCountingView(frame: CGRect(x: 0, y: 0, width: 390, height: 300))
        let typed = Typed()
        view.terminalDelegate = typed
        view.feed(text: Mode.disambiguate.rawValue)

        // A question, so that the count is known to count.
        view.feed(text: "\u{1b}[c")
        #expect(view.answers == 1)
        _ = typed.take()

        for key in Key.allCases {
            view.press(key, modifiers: .shift)
        }

        #expect(!typed.take().isEmpty)
        #expect(view.answers == 1)
    }
}
#endif
