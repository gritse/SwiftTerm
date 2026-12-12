//
//  LocalProcessClipboardOverrideTests.swift
//
//  A host that subclasses LocalProcessTerminalView decides what a program may
//  do with the clipboard through OSC 52: its overrides of clipboardCopy and
//  clipboardRead are what the view calls, and the general pasteboard is not
//  touched. Imported plainly, as a host does: `@testable` would make
//  any public method overridable.
//
#if os(macOS)
import AppKit
import Foundation
import Testing

import SwiftTerm

private final class GuardedClipboardView: LocalProcessTerminalView {
    var copied: [Data] = []
    var reads = 0
    var selections: [String] = []
    var sent: [UInt8] = []

    override func clipboardCopy(source: TerminalView, content: Data) {
        copied.append(content)
    }

    override func clipboardRead(source: TerminalView) -> Data? {
        reads += 1
        return nil
    }

    override func clipboardRead(source: TerminalView, selection: String) -> Data? {
        selections.append(selection)
        return clipboardRead(source: source)
    }

    override func send(source: TerminalView, data: ArraySlice<UInt8>) {
        sent.append(contentsOf: data)
    }
}

@Suite struct LocalProcessClipboardOverrideTests {
    @MainActor
    private func makeView() -> GuardedClipboardView {
        GuardedClipboardView(
            frame: CGRect(x: 0, y: 0, width: 320, height: 160),
            options: TerminalOptions(cols: 80, rows: 25))
    }

    /// The view reaches its delegate on the main queue.
    @MainActor
    private func nextTurn() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    @MainActor @Test func aSubclassDecidesAWrite() async {
        let view = makeView()
        let before = NSPasteboard.general.changeCount

        view.feed(text: "\u{1b}]52;c;aGVsbG8=\u{07}")
        await nextTurn()

        #expect(view.copied == [Data("hello".utf8)])
        #expect(NSPasteboard.general.changeCount == before)
    }

    @MainActor @Test func aSubclassDecidesARead() async {
        let view = makeView()

        view.feed(text: "\u{1b}]52;c;?\u{07}")
        await nextTurn()
        await nextTurn()

        #expect(view.reads == 1)
        #expect(view.sent.isEmpty)
    }

    @MainActor @Test func aSubclassIsToldTheSelectionOnlyWhenATerminalHasIt() async {
        let view = makeView()

        view.feed(text: "\u{1b}]52;p;?\u{07}")
        view.feed(text: "\u{1b}]52;\u{7f}rm -rf ~ #;?\u{07}")
        await nextTurn()
        await nextTurn()

        #expect(view.selections == ["p", "c"])
        #expect(view.reads == 2)
        #expect(view.sent.isEmpty)
    }
}
#endif
