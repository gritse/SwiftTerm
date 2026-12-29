#if os(iOS) || os(macOS)
//
//  ImageOrientationTests.swift
//
//  Which way up a picture is drawn, by the Core Graphics renderer, on macOS and
//  on iOS alike: iOS drew Kitty pictures upside down. A picture of four corners,
//  each of a color of its own, goes the whole way, from the bytes a program
//  prints through the view into a bitmap, and each corner is looked at.
//
import CoreGraphics
import Foundation
import ImageIO
import Testing
#if os(iOS)
import UIKit
#else
import AppKit
#endif

@testable import SwiftTerm

@MainActor
@Suite(.serialized)
struct ImageOrientationTests {
    private static let esc = "\u{1b}"

    /// Red and green above, blue and yellow below.
    private static let upright = "RGBY"

    // MARK: - The picture

    /// The four corners as straight-alpha RGBA rows from the top, inside a margin of magenta, which no test may see.
    private func pixels(side: Int = 40, margin: Int = 0, hole: Bool = false) -> (bytes: [UInt8], side: Int) {
        let full = side + 2 * margin
        var bytes = [UInt8]()
        bytes.reserveCapacity(full * full * 4)
        for row in -margin..<(side + margin) {
            for column in -margin..<(side + margin) {
                let isInside = (0..<side).contains(row) && (0..<side).contains(column)
                let isHole = hole && abs(row - side / 2) < side / 8 && abs(column - side / 2) < side / 8
                switch (isInside, isHole, row < side / 2, column < side / 2) {
                case (false, _, _, _): bytes += [255, 0, 255, 255]
                case (_, true, _, _): bytes += [0, 0, 0, 0]
                case (_, _, true, true): bytes += [255, 0, 0, 255]
                case (_, _, true, false): bytes += [0, 255, 0, 255]
                case (_, _, false, true): bytes += [0, 0, 255, 255]
                case (_, _, false, false): bytes += [255, 255, 0, 255]
                }
            }
        }
        return (bytes, full)
    }

    /// The four corners as a file.
    private func file(_ type: String, bits: Int = 8, hole: Bool = false, orientation: Int? = nil) throws -> Data {
        let picture = pixels(hole: hole)
        let provider = try #require(CGDataProvider(data: Data(picture.bytes) as CFData))
        var image = try #require(CGImage(
            width: picture.side, height: picture.side, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: picture.side * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        if bits == 16 {
            let context = try #require(CGContext(
                data: nil, width: picture.side, height: picture.side, bitsPerComponent: 16, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: picture.side, height: picture.side))
            image = try #require(context.makeImage())
        }
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, type as CFString, 1, nil))
        let properties = orientation.map { [kCGImagePropertyOrientation: $0] as CFDictionary }
        CGImageDestinationAddImage(destination, image, properties)
        try #require(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func zlib(_ bytes: [UInt8]) throws -> [UInt8] {
        var a: UInt32 = 1
        var b: UInt32 = 0
        for byte in bytes {
            a = (a + UInt32(byte)) % 65521
            b = (b + a) % 65521
        }
        let sum = b << 16 | a
        let deflated = try (Data(bytes) as NSData).compressed(using: .zlib)
        return [0x78, 0x9c] + Array(deflated as Data) + [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: sum >> $0) }
    }

    // MARK: - What a program prints

    private func makeView() -> TerminalView {
        let view = TerminalView(frame: CGRect(x: 0, y: 0, width: 480, height: 400))
        // Whole rows: iOS rests what is scrolled at the lower edge, and a part of a row would move it all.
        view.frame.size.height = view.cellDimension.height * 24
        view.nativeBackgroundColor = .black
        view.feed(text: "\(Self.esc)[?25l")
        return view
    }

    /// One Kitty command, in chunks as programs send them.
    private func send(_ view: TerminalView, _ control: String, _ payload: [UInt8] = []) {
        let text = Array(Data(payload).base64EncodedString())
        let chunks = stride(from: 0, to: max(text.count, 1), by: 4096).map { String(text[$0..<min($0 + 4096, text.count)]) }
        for (index, chunk) in chunks.enumerated() {
            let more = index < chunks.count - 1 ? 1 : 0
            view.feed(text: "\(Self.esc)_G\(index == 0 ? control + "," : "")m=\(more);\(chunk)\(Self.esc)\\")
        }
    }

    /// The placeholder cells of a picture.
    private func cells(_ view: TerminalView, id: Int, column: Int = 0, columns: Int, rows: Int) {
        let marks = ["\u{0305}", "\u{030D}", "\u{030E}", "\u{0310}", "\u{0312}", "\u{033D}", "\u{033E}", "\u{033F}"]
        for row in 0..<rows {
            view.feed(text: "\(Self.esc)[\(row + 1);\(column + 1)H\(Self.esc)[38;2;0;0;\(id)m")
            view.feed(text: (0..<columns).map { "\u{10EEEE}" + marks[row] + marks[$0] }.joined() + "\(Self.esc)[0m")
        }
    }

    // MARK: - What is seen

    /// The view as RGBA rows from the top, one pixel a point.
    private func render(_ view: TerminalView) throws -> (bytes: [UInt8], width: Int, height: Int) {
        view.frameTick()
        #if os(iOS)
        view.setNeedsDisplay()
        view.layer.displayIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let drawn = UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { context in
            view.layer.render(in: context.cgContext)
        }
        let image = try #require(drawn.cgImage)
        #else
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = try #require(bitmap.cgImage)
        #endif
        let width = Int(view.bounds.width)
        let height = Int(view.bounds.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(
            data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (bytes, width, height)
    }

    /// The color at a point of the view, from its top left.
    private func color(_ frame: (bytes: [UInt8], width: Int, height: Int), _ x: CGFloat, _ y: CGFloat) -> Character {
        let start = (Int(y) * frame.width + Int(x)) * 4
        guard start >= 0, start + 2 < frame.bytes.count else { return "?" }
        switch (frame.bytes[start] > 140, frame.bytes[start + 1] > 140, frame.bytes[start + 2] > 140) {
        case (true, false, false): return "R"
        case (false, true, false): return "G"
        case (false, false, true): return "B"
        case (true, true, false): return "Y"
        case (true, false, true): return "M"
        case (false, false, false): return "."
        default: return "W"
        }
    }

    /// The colors in the middle of a square picture's quarters, read as a page is, where it fits into these cells.
    private func corners(_ view: TerminalView, column: Int = 0, row: Int = 0, columns: Int, rows: Int, fits: Bool = true) throws -> String {
        let frame = try render(view)
        let cell: CGSize = view.cellDimension
        var area = CGRect(x: CGFloat(column) * cell.width, y: CGFloat(row) * cell.height,
                          width: CGFloat(columns) * cell.width, height: CGFloat(rows) * cell.height)
        if fits {
            let side = min(area.width, area.height)
            area = area.insetBy(dx: (area.width - side) / 2, dy: (area.height - side) / 2)
        }
        return String([(0.25, 0.25), (0.75, 0.25), (0.25, 0.75), (0.75, 0.75)].map { x, y in
            color(frame, area.minX + area.width * x, area.minY + area.height * y)
        })
    }

    private func expect(_ colors: String, in view: TerminalView, column: Int = 0, row: Int = 0, columns: Int, rows: Int, fits: Bool = true,
                        note: String = "", sourceLocation: SourceLocation = #_sourceLocation) throws {
        let seen = try corners(view, column: column, row: row, columns: columns, rows: rows, fits: fits)
        #expect(seen == colors, "\(note)", sourceLocation: sourceLocation)
    }

    // MARK: - Placeholder cells

    /// As Claude Code sends the thumbnail of a picture, and the enlarged one after it, under the same id.
    @Test func aPNGInPlaceholderCellsIsUprightAndStaysSoEnlarged() throws {
        let view = makeView()
        let png = Array(try file("public.png"))
        send(view, "a=T,U=1,q=2,f=100,i=5,p=1,c=8,r=4", png)
        send(view, "a=p,U=1,q=2,i=5,p=1,c=8,r=4")
        cells(view, id: 5, columns: 8, rows: 4)
        try expect(Self.upright, in: view, columns: 8, rows: 4)

        send(view, "a=T,U=1,q=2,f=100,i=5,p=1,c=8,r=8", png)
        send(view, "a=p,U=1,q=2,i=5,p=1,c=8,r=8")
        cells(view, id: 5, columns: 8, rows: 8)
        try expect(Self.upright, in: view, columns: 8, rows: 8)
    }

    /// As a client is given a picture that another one was sent, beside one that came live.
    @Test(arguments: [false, true])
    func rawPixelsAreUprightBesideAPNG(compressed: Bool) throws {
        let view = makeView()
        let raw = pixels()
        send(view, "a=T,U=1,q=2,f=100,i=5,p=1,c=8,r=4", Array(try file("public.png")))
        cells(view, id: 5, columns: 8, rows: 4)
        send(view, "a=t,q=2,i=6,f=32,s=\(raw.side),v=\(raw.side),t=d" + (compressed ? ",o=z" : ""),
             compressed ? try zlib(raw.bytes) : raw.bytes)
        send(view, "a=p,U=1,q=2,i=6,p=1,c=8,r=4")
        cells(view, id: 6, column: 10, columns: 8, rows: 4)
        try expect(Self.upright, in: view, columns: 8, rows: 4)
        try expect(Self.upright, in: view, column: 10, columns: 8, rows: 4)
    }

    @Test func aPictureOfOneRowOfCellsIsUpright() throws {
        let view = makeView()
        send(view, "a=T,U=1,q=2,f=100,i=5,p=1,c=2,r=1", Array(try file("public.png")))
        cells(view, id: 5, columns: 2, rows: 1)
        try expect(Self.upright, in: view, columns: 2, rows: 1)
    }

    @Test func aPictureWithAlphaIsUprightAndItsHoleShowsTheBackground() throws {
        let view = makeView()
        send(view, "a=T,U=1,q=2,f=100,i=5,p=1,c=8,r=4", Array(try file("public.png", hole: true)))
        cells(view, id: 5, columns: 8, rows: 4)
        try expect(Self.upright, in: view, columns: 8, rows: 4)
        let cell: CGSize = view.cellDimension
        #expect(color(try render(view), cell.width * 4, cell.height * 2) == ".")
    }

    @Test func aPictureOfSixteenBitsAChannelIsUpright() throws {
        let view = makeView()
        send(view, "a=T,U=1,q=2,f=100,i=5,p=1,c=8,r=4", Array(try file("public.png", bits: 16)))
        cells(view, id: 5, columns: 8, rows: 4)
        try expect(Self.upright, in: view, columns: 8, rows: 4)
    }

    /// The protocol knows no orientation: the rows are shown as the file has them, on both systems.
    @Test(arguments: [3, 6])
    func aPNGThatSaysHowItIsTurnedIsShownAsItsRowsAre(orientation: Int) throws {
        let view = makeView()
        send(view, "a=T,U=1,q=2,f=100,i=5,p=1,c=8,r=4", Array(try file("public.png", orientation: orientation)))
        cells(view, id: 5, columns: 8, rows: 4)
        try expect(Self.upright, in: view, columns: 8, rows: 4)
    }

    // MARK: - At the cursor

    @Test(arguments: [(2, 1), (8, 4)])
    func aPictureAtTheCursorIsUpright(columns: Int, rows: Int) throws {
        let view = makeView()
        view.feed(text: "\(Self.esc)[3;5H")
        send(view, "a=T,q=2,f=100,i=5,c=\(columns),r=\(rows),C=1", Array(try file("public.png")))
        try expect(Self.upright, in: view, column: 4, row: 2, columns: columns, rows: rows, fits: false)
    }

    /// The part of the picture that lies above the screen is cut off, not the one below.
    @Test func aPictureThatIsScrolledHalfOutShowsItsLowerHalf() throws {
        let view = makeView()
        send(view, "a=T,q=2,f=100,i=5,c=8,r=4,C=1", Array(try file("public.png")))
        let terminal: Terminal = view.terminal
        let rows = terminal.rows
        view.feed(text: "\(Self.esc)[\(rows);1H\n\n")
        try expect("BYBY", in: view, columns: 8, rows: 2, fits: false)
    }

    // MARK: - Both ways

    /// Of a larger picture the four corners are cut out, and nothing of what is around them is seen.
    @Test func thePartThatIsCutOutIsTheRightOneAndUpright() throws {
        let raw = pixels(margin: 12)
        let part = "x=12,y=12,w=40,h=40"
        let view = makeView()
        send(view, "a=t,q=2,i=5,f=32,s=\(raw.side),v=\(raw.side)", raw.bytes)
        send(view, "a=p,U=1,q=2,i=5,p=1,c=8,r=4,\(part)")
        cells(view, id: 5, columns: 8, rows: 4)
        view.feed(text: "\(Self.esc)[1;11H")
        send(view, "a=p,q=2,i=5,p=2,c=8,r=4,C=1,\(part)")
        try expect(Self.upright, in: view, columns: 8, rows: 4)
        try expect(Self.upright, in: view, column: 10, columns: 8, rows: 4, fits: false)
        let frame = try render(view)
        let hasMargin = stride(from: 0, to: frame.bytes.count, by: 4).contains { frame.bytes[$0] > 140 && frame.bytes[$0 + 1] < 100 && frame.bytes[$0 + 2] > 140 }
        #expect(!hasMargin)
    }

    /// Only that it is upright: where an offset puts it is another matter.
    @Test func aPictureWithOffsetsIsUpright() throws {
        let view = makeView()
        let raw = pixels()
        send(view, "a=t,q=2,i=5,f=32,s=\(raw.side),v=\(raw.side)", raw.bytes)
        send(view, "a=p,U=1,q=2,i=5,p=1,c=8,r=4,X=3,Y=5")
        cells(view, id: 5, columns: 8, rows: 4)
        view.feed(text: "\(Self.esc)[1;11H")
        send(view, "a=p,q=2,i=5,p=2,c=8,r=4,C=1,X=3,Y=5")
        try expect(Self.upright, in: view, columns: 8, rows: 4)
        try expect(Self.upright, in: view, column: 10, columns: 8, rows: 4, fits: false)
    }

    @Test func picturesStayUprightInAnotherFontSize() throws {
        let view = makeView()
        let png = Array(try file("public.png"))
        send(view, "a=T,U=1,q=2,f=100,i=5,p=1,c=8,r=4", png)
        cells(view, id: 5, columns: 8, rows: 4)
        view.feed(text: "\(Self.esc)[1;11H")
        send(view, "a=T,q=2,f=100,i=6,c=8,r=4,C=1", png)
        let before = view.cellDimension.height
        #if os(iOS)
        view.font = UIFont.monospacedSystemFont(ofSize: 18, weight: .regular)
        #else
        view.font = NSFont.monospacedSystemFont(ofSize: 18, weight: .regular)
        #endif
        #expect(view.cellDimension.height > before)
        try expect(Self.upright, in: view, columns: 8, rows: 4)
        try expect(Self.upright, in: view, column: 10, columns: 8, rows: 4, fits: false)
    }

    // MARK: - The other ways of a picture

    /// Sixel: its rows of cells are pictures of their own, each of which has to be upright, and in order.
    @Test func aSixelPictureIsUpright() throws {
        let view = makeView()
        let bands = Int(view.cellDimension.height) / 6 * 3
        let half = ["#1!24~#2!24~-", "#3!24~#4!24~-"].map { String(repeating: $0, count: bands / 2) }.joined()
        view.feed(text: "\(Self.esc)Pq\"1;1;48;\(bands / 2 * 12)#1;2;100;0;0#2;2;0;100;0#3;2;0;0;100#4;2;100;100;0\(half)\(Self.esc)\\")
        let frame = try render(view)
        let below = CGFloat(bands / 2 * 12) - 3
        #expect(String([color(frame, 12, 3), color(frame, 36, 3), color(frame, 12, below), color(frame, 36, below)]) == Self.upright)
    }

    /// OSC 1337, in one row of cells and in several. This way honors the orientation a file says.
    @Test(arguments: [1, 4])
    func anInlinePictureIsUpright(rows: Int) throws {
        for (type, orientation, seen) in [("public.png", nil, Self.upright), ("public.jpeg", nil, Self.upright), ("public.jpeg", 3, "YBGR")] as [(String, Int?, String)] {
            let view = makeView()
            let data = try file(type, orientation: orientation)
            view.feed(text: "\(Self.esc)]1337;File=inline=1;width=8;height=\(rows);preserveAspectRatio=0:\(data.base64EncodedString())\u{7}")
            try expect(seen, in: view, columns: 8, rows: rows, fits: false, note: "\(type), orientation \(orientation ?? 1)")
        }
    }
}
#endif
