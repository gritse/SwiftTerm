//
//  IOSScrollbackEraseTests.swift
//  SwiftTermTests
//
//  An iOS view takes its content size and its offset from the terminal when a
//  frame finds that the terminal scrolled. Erasing the scrollback (ED 3)
//  scrolls no line: these pin that the view hears of it all the same, and has
//  the geometry of the one screen that is left. A view that did not showed an
//  empty screen after `clear`, with its offset beyond the lines there were.
//

#if os(iOS) || os(visionOS)
import UIKit
import Testing
@testable import SwiftTerm

@MainActor
@Suite(.serialized)
struct IOSScrollbackEraseTests {
    private func makeView() -> TerminalView {
        let view = TerminalView(frame: CGRect(x: 0, y: 0, width: 320, height: 160))
        view.layoutIfNeeded()
        return view
    }

    /// What a frame does on the main thread when the terminal scrolled.
    private func applyScroll(to view: TerminalView) -> Bool {
        guard view.consumeScrolledDirty() else { return false }
        view.updateScroller()
        return true
    }

    @Test func erasingTheScrollbackGivesTheViewTheGeometryOfOneScreen() {
        let view = makeView()
        let screen = CGFloat(view.withTerminal { $0.rows }) * view.cellDimension.height

        for index in 0..<120 { view.feed(text: "line \(index)\r\n") }
        #expect(applyScroll(to: view))
        #expect(view.contentSize.height > screen)
        #expect(view.contentOffset.y > 0)

        // `clear`, in a feed of its own, as when its output arrives a frame
        // after the Return that started it was echoed.
        view.feed(text: "\u{1b}[3J\u{1b}[H\u{1b}[2J$ ")

        #expect(applyScroll(to: view))
        #expect(view.contentSize.height == screen)
        #expect(view.contentOffset.y == 0)
        #expect(view.withTerminal { $0.displayBuffer.yDisp } == 0)
    }

    @Test func erasingAnEmptyScrollbackScrollsNothing() {
        let view = makeView()

        view.feed(text: "one\r\ntwo")
        _ = applyScroll(to: view)
        view.feed(text: "\u{1b}[3J\u{1b}[H\u{1b}[2J$ ")

        #expect(!applyScroll(to: view))
        #expect(view.contentOffset.y == 0)
    }
}
#endif
