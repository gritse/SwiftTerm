//
//  IOSComposedTextTests.swift
//  SwiftTermTests
//
//  While the input system composes a text, as an input method does for
//  Chinese or Japanese and the accent key does for a letter, the program has
//  none of it yet. These pin that the view shows it all the same, at the
//  cursor and underlined, over the cells and never in them, and that it is
//  gone when the composition ends, whichever way it ends.
//

#if os(iOS) || os(visionOS)
import UIKit
import Testing
@testable import SwiftTerm

@MainActor
@Suite(.serialized)
struct IOSComposedTextTests {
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

    private func makeView(showing screen: String = "$ ", width: CGFloat = 390) -> (TerminalView, Typed) {
        let view = TerminalView(frame: CGRect(x: 0, y: 0, width: width, height: 300))
        let typed = Typed()
        view.terminalDelegate = typed
        view.layoutIfNeeded()
        view.feed(text: screen)
        _ = typed.take()
        return (view, typed)
    }

    private func compose(_ text: String, in view: TerminalView) {
        view.setMarkedText(text, selectedRange: NSRange(location: (text as NSString).length, length: 0))
    }

    /// What the terminal's own cells hold.
    private func cells(of view: TerminalView) -> String {
        let terminal: Terminal = view.terminal
        return String(decoding: terminal.getBufferAsData(), as: UTF8.self)
    }

    @Test func whatIsComposedIsShownAtTheCursorUnderlined() throws {
        let (view, typed) = makeView()
        let before = cells(of: view)
        let cursor = try #require(view.liveCaretRect())

        #expect(view.composedTextLabel == nil)

        compose("ni", in: view)

        let label = try #require(view.composedTextLabel)
        let shown = try #require(label.attributedText)

        #expect(shown.string == "ni")
        #expect(shown.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int == NSUnderlineStyle.single.rawValue)
        #expect(label.superview === view)
        // A view's frame is kept by its center and size, so the last bit may differ.
        #expect(abs(label.frame.minX - cursor.minX) < 0.01, "the label is at \(label.frame), the cursor at \(cursor)")
        #expect(abs(label.frame.minY - cursor.minY) < 0.01, "the label is at \(label.frame), the cursor at \(cursor)")
        #expect(label.frame.height == view.cellDimension.height)
        #expect(label.frame.width > 0)
        #expect(!label.isAccessibilityElement)

        // The program has none of it, and no cell changed.
        #expect(typed.take().isEmpty)
        #expect(cells(of: view) == before)
    }

    @Test func itFollowsWhatIsComposed() throws {
        let (view, _) = makeView()

        compose("n", in: view)
        #expect(view.composedTextLabel?.attributedText?.string == "n")

        compose("ni", in: view)
        #expect(view.composedTextLabel?.attributedText?.string == "ni")

        compose("你", in: view)
        #expect(view.composedTextLabel?.attributedText?.string == "你")
        #expect(view.subviews.filter { $0 is UILabel }.count == 1)
    }

    /// The composition ends by a commit: the text is typed, and the label gone.
    @Test func itIsGoneWhenTheTextIsCommitted() {
        let (view, typed) = makeView()

        compose("ni", in: view)
        view.insertText("你")

        #expect(view.composedTextLabel == nil)
        #expect(!view.subviews.contains { $0 is UILabel })
        #expect(typed.take() == "你")
    }

    /// Or by the host or the input system ending it as it stands.
    @Test func itIsGoneWhenTheCompositionIsEnded() {
        let (view, typed) = makeView()

        compose("a", in: view)
        view.unmarkText()

        #expect(view.composedTextLabel == nil)
        #expect(typed.take() == "a")
    }

    /// Or dropped: an empty marked text, as when the candidate is cancelled.
    @Test func itIsGoneWithoutATraceWhenTheCompositionIsDropped() {
        let (view, typed) = makeView()
        let before = cells(of: view)

        compose("ni", in: view)
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))

        #expect(view.composedTextLabel == nil)
        #expect(!view.subviews.contains { $0 is UILabel })

        compose("ni", in: view)
        view.setMarkedText(nil, selectedRange: NSRange(location: 0, length: 0))

        #expect(view.composedTextLabel == nil)
        #expect(typed.take().isEmpty)
        #expect(cells(of: view) == before)
    }

    /// A program that prints meanwhile moves the cursor: what is composed goes
    /// with it, with the frame that shows the output, and does not stay on a row
    /// of that output. Also when the screen scrolls under it.
    @Test func itStaysAtTheCursorWhileAProgramPrints() throws {
        let (view, typed) = makeView()
        let rows = view.withTerminal { $0.rows }

        compose("ni", in: view)

        let label = try #require(view.composedTextLabel)
        let first = try #require(view.liveCaretRect())

        view.feed(text: "one\r\ntwo\r\n$ ")
        view.applyFrameSideEffects(MainFrameEffects(rangeChanged: nil, notifyAccessibility: false, scrollPosition: 0))

        var cursor = try #require(view.liveCaretRect())

        #expect(cursor.minY > first.minY)
        #expect(abs(label.frame.minY - cursor.minY) < 0.01, "the label is at \(label.frame), the cursor at \(cursor)")
        #expect(abs(label.frame.minX - cursor.minX) < 0.01, "the label is at \(label.frame), the cursor at \(cursor)")

        view.feed(text: String(repeating: "more\r\n", count: rows * 2))
        view.applyFrameSideEffects(MainFrameEffects(rangeChanged: nil, notifyAccessibility: false, scrollPosition: 0))
        cursor = try #require(view.liveCaretRect())

        #expect(abs(label.frame.minY - cursor.minY) < 0.01, "the label is at \(label.frame), the cursor at \(cursor)")
        #expect(abs(label.frame.minX - cursor.minX) < 0.01, "the label is at \(label.frame), the cursor at \(cursor)")
        #expect(view.composedTextLabel === label)
        #expect(label.attributedText?.string == "ni")
        #expect(typed.take().isEmpty)
    }

    /// A host that gives the view another font or other colors in the middle of
    /// a word, as when the system's appearance changes: the word takes them with
    /// the next frame, at the cursor in cells of the new size.
    @Test func itTakesTheViewsFontAndColorsInTheMiddleOfAWord() throws {
        let (view, typed) = makeView()

        compose("ni", in: view)

        let label = try #require(view.composedTextLabel)

        view.nativeForegroundColor = UIColor(red: 0.9, green: 0.8, blue: 0.1, alpha: 1)
        view.nativeBackgroundColor = UIColor(red: 0.1, green: 0.1, blue: 0.3, alpha: 1)
        view.font = UIFont.monospacedSystemFont(ofSize: 21, weight: .regular)
        view.layoutIfNeeded()
        view.applyFrameSideEffects(MainFrameEffects(rangeChanged: nil, notifyAccessibility: false, scrollPosition: 0))

        let shown = try #require(label.attributedText)
        let cursor = try #require(view.liveCaretRect())

        #expect(view.composedTextLabel === label)
        #expect(shown.string == "ni")
        #expect(shown.attribute(.font, at: 0, effectiveRange: nil) as? UIFont == view.fontSet.normal)
        #expect(shown.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor == view.nativeForegroundColor)
        #expect(shown.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int == NSUnderlineStyle.single.rawValue)
        #expect(label.backgroundColor == view.nativeBackgroundColor)
        #expect(label.frame.height == view.cellDimension.height)
        #expect(abs(label.frame.minX - cursor.minX) < 0.01, "the label is at \(label.frame), the cursor at \(cursor)")
        #expect(abs(label.frame.minY - cursor.minY) < 0.01, "the label is at \(label.frame), the cursor at \(cursor)")
        #expect(typed.take().isEmpty)
    }

    /// At the right edge the word is moved left until it ends there, and stays
    /// in the row of the cursor; one wider than the view is cut.
    @Test func atTheEdgeItStaysInTheViewAndInItsRow() throws {
        // A view that is no whole number of cells wide, as most are.
        let (view, _) = makeView(width: 397)
        let cols = view.withTerminal { $0.cols }

        view.feed(text: "\u{1b}[3;\(cols)H")

        let cursor = try #require(view.liveCaretRect())

        compose("nihao", in: view)

        var label = try #require(view.composedTextLabel)

        #expect(abs(label.frame.minY - cursor.minY) < 0.01)
        #expect(label.frame.maxX <= view.bounds.maxX + 0.01)
        #expect(label.frame.minX >= view.bounds.minX)
        #expect(label.frame.minX < cursor.minX)

        // From where a cell begins, so that the letter before it is whole.
        let cells = label.frame.minX / view.cellDimension.width

        #expect(abs(cells - cells.rounded()) < 0.01, "the label begins at \(label.frame.minX), a cell is \(view.cellDimension.width) wide")

        compose(String(repeating: "w", count: cols * 2), in: view)
        label = try #require(view.composedTextLabel)

        #expect(abs(label.frame.minX - view.bounds.minX) < 0.01)
        #expect(abs(label.frame.width - view.bounds.width) < 0.01)
        #expect(abs(label.frame.minY - cursor.minY) < 0.01)
    }
}
#endif
