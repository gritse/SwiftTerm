#if os(iOS) || os(macOS)
//
//  KittyImageAtPointTests.swift
//
//  Which Kitty image a point of the view shows, and that the host gets it with
//  the pixels the program sent: the right way up, not scaled, with its alpha.
//
import CoreGraphics
import Foundation
import Testing
#if os(iOS)
import UIKit
#else
import AppKit
#endif

@testable import SwiftTerm

@MainActor
@Suite(.serialized)
struct KittyImageAtPointTests {
    private static let esc = "\u{1b}"

    // MARK: - The pictures

    /// Straight-alpha RGBA rows from the top: red and green above, blue and a
    /// half transparent yellow below, each shade marked with the picture's id.
    private func pixels(id: UInt8, width: Int = 32, height: Int = 24) -> [UInt8] {
        var bytes = [UInt8]()
        for row in 0..<height {
            for column in 0..<width {
                switch (row < height / 2, column < width / 2) {
                case (true, true): bytes += [255, 0, id, 255]
                case (true, false): bytes += [0, 255, id, 255]
                case (false, true): bytes += [0, id, 255, 255]
                case (false, false): bytes += [255, 255, id, 128]
                }
            }
        }
        return bytes
    }

    private func makeView() -> TerminalView {
        let view = TerminalView(frame: CGRect(x: 0, y: 0, width: 480, height: 400))
        view.frame.size.height = view.cellDimension.height * 24
        return view
    }

    private func send(_ view: TerminalView, _ control: String, _ payload: [UInt8] = []) {
        let text = Array(Data(payload).base64EncodedString())
        let chunks = stride(from: 0, to: max(text.count, 1), by: 4096).map { String(text[$0..<min($0 + 4096, text.count)]) }
        for (index, chunk) in chunks.enumerated() {
            let more = index < chunks.count - 1 ? 1 : 0
            view.feed(text: "\(Self.esc)_G\(index == 0 ? control + "," : "")m=\(more);\(chunk)\(Self.esc)\\")
        }
    }

    /// Sends a picture and shows it in placeholder cells, as Claude Code does.
    private func showInCells(_ view: TerminalView, id: UInt8, column: Int, row: Int, columns: Int, rows: Int, width: Int = 32, height: Int = 24) {
        send(view, "a=T,U=1,q=2,f=32,s=\(width),v=\(height),i=\(id),p=1,c=\(columns),r=\(rows)", pixels(id: id, width: width, height: height))
        let marks = ["\u{0305}", "\u{030D}", "\u{030E}", "\u{0310}", "\u{0312}", "\u{033D}", "\u{033E}", "\u{033F}"]
        for line in 0..<rows {
            view.feed(text: "\(Self.esc)[\(row + line + 1);\(column + 1)H\(Self.esc)[38;2;0;0;\(id)m")
            view.feed(text: (0..<columns).map { "\u{10EEEE}" + marks[line] + marks[$0] }.joined() + "\(Self.esc)[0m")
        }
    }

    /// Sends a picture and places it at a position.
    private func place(_ view: TerminalView, id: UInt8, column: Int, row: Int, columns: Int, rows: Int, more: String = "") {
        view.feed(text: "\(Self.esc)[\(row + 1);\(column + 1)H")
        send(view, "a=T,q=2,f=32,s=32,v=24,i=\(id),c=\(columns),r=\(rows),C=1\(more)", pixels(id: id))
    }

    // MARK: - What is found

    /// The image at the middle of a cell of what the view shows.
    private func image(_ view: TerminalView, _ column: Int, _ row: Int) -> CGImage? {
        let cell: CGSize = view.cellDimension
        let x = (CGFloat(column) + 0.5) * cell.width
        let y = (CGFloat(row) + 0.5) * cell.height
        #if os(iOS)
        let terminal: Terminal = view.terminal
        return view.kittyImage(at: CGPoint(x: x, y: y + CGFloat(terminal.displayBuffer.yDisp) * cell.height))
        #else
        return view.kittyImage(at: CGPoint(x: x, y: view.bounds.height - y))
        #endif
    }

    /// The bytes of an image, which has to have the layout they were sent in.
    private func bytes(_ image: CGImage) throws -> [UInt8] {
        #expect(image.alphaInfo == .last)
        let data = try #require(image.dataProvider?.data as Data?)
        return (0..<image.height).flatMap { row in
            data[(row * image.bytesPerRow)..<(row * image.bytesPerRow + image.width * 4)]
        }
    }

    private func expect(_ id: UInt8?, in view: TerminalView, _ column: Int, _ row: Int, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let found = image(view, column, row)
        guard let id else {
            #expect(found == nil, sourceLocation: sourceLocation)
            return
        }
        let bytes = try bytes(#require(found, sourceLocation: sourceLocation))
        #expect(bytes == pixels(id: id), "picture \(id)", sourceLocation: sourceLocation)
    }

    // MARK: - Tests

    @Test func aPictureInPlaceholderCellsIsFoundInEachOfThemWithItsOwnPixels() throws {
        let view = makeView()
        showInCells(view, id: 5, column: 3, row: 2, columns: 8, rows: 4)

        for (column, row) in [(3, 2), (10, 2), (3, 5), (10, 5), (6, 3)] {
            try expect(5, in: view, column, row)
        }
        for (column, row) in [(2, 3), (11, 3), (6, 1), (6, 6)] {
            try expect(nil, in: view, column, row)
        }
    }

    /// As Claude Code sends the larger picture after a click on the thumbnail.
    @Test func aPictureSentAgainUnderItsIDIsTheNewOne() throws {
        let view = makeView()
        showInCells(view, id: 5, column: 0, row: 0, columns: 4, rows: 2)
        showInCells(view, id: 5, column: 0, row: 0, columns: 8, rows: 8, width: 64, height: 48)

        let found = try #require(image(view, 4, 4))
        #expect(found.width == 64 && found.height == 48)
        #expect(try bytes(found) == pixels(id: 5, width: 64, height: 48))
    }

    @Test func aPlacedPictureIsFoundInEachOfItsCells() throws {
        let view = makeView()
        place(view, id: 6, column: 4, row: 3, columns: 5, rows: 2)

        for (column, row) in [(4, 3), (8, 3), (4, 4), (8, 4)] {
            try expect(6, in: view, column, row)
        }
        for (column, row) in [(3, 3), (9, 3), (5, 2), (5, 5)] {
            try expect(nil, in: view, column, row)
        }
    }

    @Test func thePartThatIsShownIsTheOneThatIsFound() throws {
        let view = makeView()
        place(view, id: 6, column: 0, row: 0, columns: 4, rows: 2, more: ",x=16,y=12,w=16,h=12")

        let found = try #require(image(view, 1, 1))
        #expect(found.width == 16 && found.height == 12)
        #expect(try bytes(found) == Array(repeating: [255, 255, 6, 128], count: 16 * 12).flatMap { $0 })
    }

    @Test func theTopmostPictureWins() throws {
        let view = makeView()
        place(view, id: 1, column: 0, row: 0, columns: 6, rows: 4, more: ",z=2")
        place(view, id: 2, column: 2, row: 0, columns: 6, rows: 4, more: ",z=1")
        place(view, id: 3, column: 4, row: 0, columns: 6, rows: 4, more: ",z=2")

        try expect(1, in: view, 3, 1)
        try expect(3, in: view, 5, 1)
        try expect(3, in: view, 7, 1)
    }

    /// Placeholder cells are drawn with the text, which images can be above and below.
    @Test(arguments: [(-1, UInt8(5)), (0, UInt8(6))])
    func aPlacedPictureIsAbovePlaceholderCellsUnlessItIsBelowTheText(zIndex: Int, id: UInt8) throws {
        let view = makeView()
        showInCells(view, id: 5, column: 0, row: 0, columns: 6, rows: 4)
        place(view, id: 6, column: 0, row: 0, columns: 6, rows: 4, more: ",z=\(zIndex)")

        try expect(id, in: view, 2, 1)
    }

    /// The program writes two pictures first in the row, and the Hebrew after them has
    /// the row start at the right edge: their cells are drawn there from right to left,
    /// and nothing at the left. Both are wide, so that each covers all of its cells.
    @Test func picturesInARowFromRightToLeftAreFoundWhereTheyAreDrawn() throws {
        let view = makeView()
        showInCells(view, id: 5, column: 0, row: 0, columns: 3, rows: 1, width: 64, height: 16)
        showInCells(view, id: 6, column: 3, row: 0, columns: 3, rows: 1, width: 64, height: 16)
        view.feed(text: "\u{05E9}\u{05DC}\u{05D5}\u{05DD}")

        let columns = view.terminalDimensions.cols
        let cells = view.withTerminal { terminal in
            view.buildAttributedStringLocked(row: 0, line: terminal.buffer.lines[0], cols: columns)
        }.kittyPlaceholders
        let drawn = Dictionary(uniqueKeysWithValues: cells.map { ($0.col, $0.imageId) })
        let last = columns - 1
        try #require(drawn == [last: 5, last - 1: 5, last - 2: 5, last - 3: 6, last - 4: 6, last - 5: 6])

        // The third byte of the first pixel is the picture's id.
        let found = try (0..<columns).map { try image(view, $0, 0).map { UInt32(try bytes($0)[2]) } }
        #expect(found == (0..<columns).map { drawn[$0] })
    }

    /// A placed picture is not text, and stays where it was placed in such a row.
    @Test func aPlacedPictureStaysAtItsColumnsInARowFromRightToLeft() throws {
        let view = makeView()
        place(view, id: 6, column: 0, row: 0, columns: 4, rows: 1)
        view.feed(text: "\u{05E9}\u{05DC}\u{05D5}\u{05DD}")

        try expect(6, in: view, 0, 0)
        try expect(6, in: view, 3, 0)
        try expect(nil, in: view, view.terminalDimensions.cols - 1, 0)
    }

    @Test func picturesInTheScrollbackAreFoundWhereTheViewShowsThem() throws {
        let view = makeView()
        let terminal: Terminal = view.terminal
        showInCells(view, id: 5, column: 0, row: 1, columns: 6, rows: 4)
        place(view, id: 6, column: 10, row: 1, columns: 6, rows: 4)
        view.feed(text: "\(Self.esc)[\(terminal.rows);1H" + String(repeating: "\r\n", count: terminal.rows * 2))
        try expect(nil, in: view, 2, 2)
        try expect(nil, in: view, 12, 2)

        view.scroll(toPosition: 0)
        try #require(terminal.displayBuffer.yDisp == 0)
        for column in [2, 12] {
            try expect(column == 2 ? 5 : 6, in: view, column, 2)
            try expect(nil, in: view, column, 5)
        }
    }

    /// Whole, also when only its last row is on the screen.
    @Test func aPictureThatIsScrolledHalfOutIsWhole() throws {
        let view = makeView()
        let terminal: Terminal = view.terminal
        showInCells(view, id: 5, column: 0, row: 0, columns: 6, rows: 4)
        place(view, id: 6, column: 10, row: 0, columns: 6, rows: 4)
        view.feed(text: "\(Self.esc)[\(terminal.rows);1H\n\n\n")

        try expect(5, in: view, 2, 0)
        try expect(6, in: view, 12, 0)
        try expect(nil, in: view, 2, 1)
        try expect(nil, in: view, 12, 1)
    }

    @Test func aPointBesideTheCellsHasNoPicture() {
        let view = makeView()
        let terminal: Terminal = view.terminal
        place(view, id: 6, column: 0, row: 0, columns: terminal.cols, rows: terminal.rows)

        #expect(image(view, 0, 0) != nil)
        #expect(image(view, terminal.cols - 1, terminal.rows - 1) != nil)
        #expect(image(view, -1, 0) == nil)
        #expect(image(view, terminal.cols, 0) == nil)
        #expect(image(view, 0, terminal.rows) == nil)
        #expect(view.kittyImage(at: CGPoint(x: CGFloat.nan, y: .nan)) == nil)
    }

    @Test func textAloneHasNoPicture() {
        let view = makeView()
        view.feed(text: "hello")

        #expect(image(view, 0, 0) == nil)
    }
}
#endif
