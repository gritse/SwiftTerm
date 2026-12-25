//
//  IOSFitGridToBoundsTests.swift
//  SwiftTermTests
//
//  An iOS view takes its columns and rows from its bounds only when a layout
//  finds another size. These pin the way back for a view that was given
//  another grid in between: `fitGridToBounds()`, which leaves the modes of
//  the running program alone and says what it did to the delegate.
//

#if os(iOS) || os(visionOS)
import UIKit
import Testing
@testable import SwiftTerm

@MainActor
@Suite(.serialized)
struct IOSFitGridToBoundsTests {
    private struct Grid: Equatable {
        var cols: Int
        var rows: Int
    }

    private final class SizeRecorder: TerminalViewDelegate {
        var sizes: [Grid] = []

        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
            sizes.append(Grid(cols: newCols, rows: newRows))
        }
        func setTerminalTitle(source: TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        func send(source: TerminalView, data: ArraySlice<UInt8>) {}
        func scrolled(source: TerminalView, position: Double) {}
        func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
        func bell(source: TerminalView) {}
        func clipboardCopy(source: TerminalView, content: Data) {}
        func clipboardRead(source: TerminalView) -> Data? { nil }
        func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    }

    private let frame = CGRect(x: 0, y: 0, width: 390, height: 300)

    /// The grid of a session that was shown in a larger window elsewhere.
    private let painted = Grid(cols: 120, rows: 40)

    /// What a full-screen program sets, of which `resize(cols:rows:)` takes
    /// back the cursor keys' mode, the keypad's mode, the hidden cursor, the
    /// insert mode and the palette entry.
    private let programModes = "\u{1b}[?1049h"      // alternate screen
        + "\u{1b}[?2004h"                           // bracketed paste
        + "\u{1b}[?1002h"                           // mouse, also moves with a button down
        + "\u{1b}[?1h"                              // application cursor keys
        + "\u{1b}="                                 // application keypad
        + "\u{1b}[?25l"                             // hidden cursor
        + "\u{1b}[4h"                               // insert mode
        + "\u{1b}]4;1;rgb:12/34/56\u{1b}\\"         // palette entry 1

    private func makeView() -> (TerminalView, SizeRecorder) {
        let view = TerminalView(frame: frame)
        let recorder = SizeRecorder()
        view.terminalDelegate = recorder
        view.layoutIfNeeded()
        recorder.sizes = []
        return (view, recorder)
    }

    private func grid(of view: TerminalView) -> Grid {
        let size = view.terminalDimensions
        return Grid(cols: size.cols, rows: size.rows)
    }

    /// The grid a view of `size` has: whole cells, as a layout counts them.
    private func ownGrid(of view: TerminalView, size: CGSize) -> Grid {
        Grid(cols: Int(size.width / view.cellDimension.width),
             rows: Int(size.height / view.cellDimension.height))
    }

    /// Shows a session as a host does that paints it in the session's size:
    /// the size first, which resets the terminal, and then the bytes.
    private func paint(_ view: TerminalView, _ recorder: SizeRecorder) {
        view.resize(cols: painted.cols, rows: painted.rows)
        view.feed(text: programModes + "painted")
        recorder.sizes = []
    }

    private func expectProgramModes(of view: TerminalView,
                                    sourceLocation: SourceLocation = #_sourceLocation) {
        let terminal: Terminal = view.terminal
        #expect(terminal.isCurrentBufferAlternate, sourceLocation: sourceLocation)
        #expect(terminal.bracketedPasteMode, sourceLocation: sourceLocation)
        #expect(terminal.mouseMode == .buttonEventTracking, sourceLocation: sourceLocation)
        #expect(terminal.applicationCursor, sourceLocation: sourceLocation)
        #expect(terminal.applicationKeypad, sourceLocation: sourceLocation)
        #expect(terminal.cursorHidden, sourceLocation: sourceLocation)
        #expect(terminal.insertMode, sourceLocation: sourceLocation)
        #expect(terminal.ansiColors[1] != terminal.defaultAnsiColors[1],
                sourceLocation: sourceLocation)
    }

    /// The fault this call is for: the view was laid out, a paint gave it the
    /// session's grid, and no layout gives it its own again while its bounds
    /// stay. The call does, tells the delegate once, before it returns, and
    /// leaves the program's modes as they were.
    @Test func aViewPaintedInAnotherSizeTakesItsOwnGridAgain() {
        let (view, recorder) = makeView()
        let own = ownGrid(of: view, size: frame.size)
        #expect(grid(of: view) == own)
        #expect(own != painted)

        paint(view, recorder)
        view.setNeedsLayout()
        view.layoutIfNeeded()
        #expect(grid(of: view) == painted)
        #expect(recorder.sizes.isEmpty)

        let changed = view.fitGridToBounds()

        #expect(changed)
        #expect(grid(of: view) == own)
        #expect(recorder.sizes == [own])
        expectProgramModes(of: view)
    }

    /// A view that has the grid of its bounds is left alone, and its delegate
    /// hears nothing.
    @Test func aViewWithItsOwnGridIsLeftAlone() {
        let (view, recorder) = makeView()
        let own = grid(of: view)
        view.feed(text: programModes)

        #expect(!view.fitGridToBounds())
        #expect(grid(of: view) == own)
        #expect(recorder.sizes.isEmpty)

        paint(view, recorder)
        #expect(view.fitGridToBounds())
        recorder.sizes = []
        #expect(!view.fitGridToBounds())
        #expect(recorder.sizes.isEmpty)
        expectProgramModes(of: view)
    }

    /// How many frames the view drew: those of its frame driver, or with the
    /// Metal surface those its renderer finished.
    private func drawnFrames(of view: TerminalView, metal: Bool) -> Int {
        metal ? view.renderOwner.completedMetalRenders : view.diagnostics.frames
    }

    /// Waits until the view drew a frame more than `count`, for two seconds
    /// at most, and says whether it did.
    private func drawsAFrame(_ view: TerminalView, metal: Bool, after count: Int) async -> Bool {
        for _ in 0..<200 {
            if drawnFrames(of: view, metal: metal) > count { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return drawnFrames(of: view, metal: metal) > count
    }

    /// The same in a window, where the frame driver runs, and with the Metal
    /// surface when there is one: the grid is drawn again after the call.
    @Test(arguments: [false, true])
    func aViewInAWindowTakesItsOwnGridAgain(metal: Bool) async throws {
        guard !metal || MetalTerminalRenderer.shaderLibraryIsAvailable else { return }
        let window = UIWindow(frame: frame)
        window.isHidden = false
        let (view, recorder) = makeView()
        window.addSubview(view)
        view.layoutIfNeeded()
        defer {
            #expect(view.updateUiClosed())
            view.removeFromSuperview()
            window.isHidden = true
        }
        if metal {
            try view.setUseMetal(true)
        }
        let own = grid(of: view)
        recorder.sizes = []

        // The paint's own frame is over before the call, so that a frame
        // after it is the call's.
        let beforeThePaint = drawnFrames(of: view, metal: metal)
        paint(view, recorder)
        #expect(await drawsAFrame(view, metal: metal, after: beforeThePaint))
        try await Task.sleep(for: .milliseconds(200))

        let beforeTheCall = drawnFrames(of: view, metal: metal)
        #expect(view.fitGridToBounds())

        #expect(grid(of: view) == own)
        #expect(recorder.sizes == [own])
        expectProgramModes(of: view)
        #expect(await drawsAFrame(view, metal: metal, after: beforeTheCall))
    }

    /// Bounds that changed are counted as they are now, also before the
    /// layout that would count them, and that layout tells the delegate
    /// nothing a second time.
    @Test func boundsThatWereNotLaidOutYetAreCounted() {
        let (view, recorder) = makeView()
        paint(view, recorder)

        let rotated = CGSize(width: 300, height: 390)
        view.frame.size = rotated
        let own = ownGrid(of: view, size: rotated)
        #expect(view.fitGridToBounds())
        #expect(grid(of: view) == own)
        #expect(recorder.sizes == [own])

        view.layoutIfNeeded()
        #expect(grid(of: view) == own)
        #expect(recorder.sizes == [own])
        expectProgramModes(of: view)
    }

    /// Bounds that hold no whole cell one way or the other are no size to
    /// show a terminal in: a view laid out off the screen can have no height.
    /// The terminal would take its smallest grid for them and cut what the
    /// program drew down to it. So the view keeps the grid it was given, with
    /// what is on it, and its delegate hears nothing, however often it is
    /// asked.
    @Test(arguments: [
        CGSize.zero,
        CGSize(width: 390, height: 0),
        CGSize(width: 0, height: 300),
        CGSize(width: 3, height: 3),
    ])
    func boundsWithoutAWholeCellKeepTheGrid(size: CGSize) {
        let (view, recorder) = makeView()
        paint(view, recorder)
        view.bounds.size = size

        for _ in 0..<3 {
            #expect(!view.fitGridToBounds())
        }

        #expect(grid(of: view) == painted)
        #expect(recorder.sizes.isEmpty)
        expectProgramModes(of: view)
        let firstRow = view.terminalContentSnapshot(region: .all, buffer: .alt)?.rows.first?.text
        #expect(firstRow?.hasPrefix("painted") == true)
    }

    /// A view that was never given a size keeps the grid it was made with.
    @Test func aViewWithoutASizeKeepsItsGrid() {
        let view = TerminalView(frame: .zero)
        let recorder = SizeRecorder()
        view.terminalDelegate = recorder
        view.resize(cols: painted.cols, rows: painted.rows)
        recorder.sizes = []

        #expect(!view.fitGridToBounds())
        #expect(grid(of: view) == painted)
        #expect(recorder.sizes.isEmpty)
    }

    /// A closed view is not resized.
    @Test func aClosedViewKeepsItsGrid() {
        let (view, recorder) = makeView()
        paint(view, recorder)
        #expect(view.updateUiClosed())

        #expect(!view.fitGridToBounds())
        #expect(grid(of: view) == painted)
        #expect(recorder.sizes.isEmpty)
    }
}
#endif
