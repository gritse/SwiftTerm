//
//  KittyEraseDisplayTests.swift
//
//  What an erase of the display does to Kitty images. ED 2 removes what is placed on the
//  screen, as Ghostty does, and leaves virtual placements and their images: a program
//  that shows images in placeholder cells erases the screen, writes the cells again and
//  does not send the images again. ED 3 removes what is placed in the lines it erases.
//
import Foundation
import Testing
@testable import SwiftTerm

struct KittyEraseDisplayTests {
    private let esc = "\u{1b}"

    /// Two placeholder cells of the image that this color of the 256 names.
    private func cells(_ id: Int) -> String {
        "\(esc)[38;5;\(id)m\u{10EEEE}\u{0305}\u{0305}\u{10EEEE}\u{0305}\u{030D}\(esc)[39m"
    }

    private func pixels(_ count: Int, value: UInt8 = 1) -> String {
        Data(repeating: value, count: count).base64EncodedString()
    }

    /// Stores an image of one pixel, and shows it or not, as `control` says.
    private func image(_ id: Int, _ control: String) -> String {
        "\(esc)_G\(control),q=2,f=32,s=1,v=1,i=\(id);\(pixels(4, value: UInt8(id)))\(esc)\\"
    }

    /// An image in placeholder cells, two columns by one row.
    private func virtual(_ id: Int) -> String {
        image(id, "a=T,U=1,c=2,r=1")
    }

    /// An image at the cursor, one cell in size.
    private func placed(_ id: Int) -> String {
        image(id, "a=T,c=1,r=1")
    }

    private func images(_ terminal: Terminal) -> Set<UInt32> {
        Set(terminal.kittyGraphicsRenderSnapshot().imagesById.keys)
    }

    /// The images that have a placement on the current buffer, with the row of the screen
    /// each is at. A virtual placement is nowhere, and has row -1000.
    private func placements(_ terminal: Terminal) -> [UInt32: Int] {
        let placements = terminal.kittyGraphicsRenderSnapshot().placements
        return Dictionary(placements.map { ($0.imageId, $0.isVirtual ? -1000 : $0.geometry.row) }, uniquingKeysWith: max)
    }

    /// The images that are visible in placeholder cells, one entry for each cell.
    private func shown(_ terminal: Terminal) -> [UInt32] {
        terminal.visibleKittyPlaceholderPlacements(
            snapshot: terminal.kittyGraphicsRenderSnapshot(), cellWidth: 10, cellHeight: 20).map(\.imageId)
    }

    // MARK: ED 2

    @Test(arguments: [false, true])
    func eraseKeepsImagesInPlaceholderCells(alternate: Bool) throws {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 10, rows: 5)
        if alternate { terminal.feed(text: "\(esc)[?1049h") }
        terminal.feed(text: virtual(1) + virtual(2) + cells(1) + "\r\n" + cells(2))
        #expect(shown(terminal) == [1, 1, 2, 2])
        let before = terminal.kittyGraphicsRenderSnapshot()

        terminal.feed(text: "\(esc)[2J")
        let after = terminal.kittyGraphicsRenderSnapshot()
        #expect(shown(terminal).isEmpty)
        #expect(placements(terminal) == [1: -1000, 2: -1000])
        for id in [UInt32(1), 2] {
            let kept = try #require(after.imagesById[id])
            #expect(kept.rgba == before.imagesById[id]?.rgba)
            #expect(kept.contentGeneration == before.imagesById[id]?.contentGeneration)
        }

        // As Claude Code after a resize: the cells again, and not the images.
        terminal.feed(text: "\(esc)[H" + cells(2) + "\r\n" + cells(1))
        #expect(shown(terminal) == [2, 2, 1, 1])
    }

    @Test func imageSentAgainInAnotherSizeReplacesTheKeptOne() throws {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 10, rows: 5)
        terminal.feed(text: virtual(1) + virtual(2) + cells(1) + "\r\n" + cells(2))
        terminal.feed(text: "\(esc)[2J\(esc)[H")
        terminal.feed(text: "\(esc)_Ga=T,U=1,q=2,f=32,s=2,v=1,i=1,c=1,r=1;\(pixels(8, value: 9))\(esc)\\")
        terminal.feed(text: cells(1) + "\r\n" + cells(2))

        let snapshot = terminal.kittyGraphicsRenderSnapshot()
        #expect(snapshot.imagesById[1]?.width == 2)
        #expect(snapshot.imagesById[2]?.width == 1)
        // The new placement of image 1 is one column wide, and the old one is gone.
        #expect(snapshot.placements.filter { $0.imageId == 1 }.map(\.geometry.columns) == [1])
        #expect(shown(terminal) == [1, 2, 2])
    }

    @Test func eraseRemovesWhatIsPlacedOnTheScreenAndNotInScrollback() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 10, rows: 5, scrollback: 20)
        terminal.feed(text: placed(1) + String(repeating: "\r\n", count: 10) + placed(2))
        #expect(placements(terminal) == [1: -6, 2: 4])

        terminal.feed(text: "\(esc)[2J")
        #expect(placements(terminal) == [1: -6])
        #expect(images(terminal) == [1])
    }

    /// A resize moves lines and not placements, so one can be left below the screen, and
    /// would show among later lines.
    @Test func eraseRemovesWhatAResizeLeftBelowTheScreen() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 10, rows: 5, scrollback: 100)
        // Each of these takes two rows of ten columns, and one of twenty.
        terminal.feed(text: String(repeating: "twenty columns wide \r\n", count: 30) + placed(1))
        terminal.resize(cols: 20, rows: 5)
        #expect((placements(terminal)[1] ?? 0) >= 5)

        terminal.feed(text: "\(esc)[H\(esc)[2J")
        #expect(placements(terminal).isEmpty)
        #expect(images(terminal).isEmpty)
        terminal.feed(text: "\(esc)[3J" + String(repeating: "\r\n", count: 60))
        #expect(placements(terminal).isEmpty)
    }

    @Test func eraseRemovesWhatASmallerAlternateScreenLeftBelowIt() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 10, rows: 10)
        terminal.feed(text: "\(esc)[?1049h\(esc)[9;1H" + placed(1) + virtual(2))
        terminal.resize(cols: 10, rows: 5)
        #expect(placements(terminal) == [1: 8, 2: -1000])

        terminal.feed(text: "\(esc)[2J")
        terminal.resize(cols: 10, rows: 10)
        #expect(placements(terminal) == [2: -1000])
        #expect(images(terminal) == [2])
    }

    /// Without a placement an image is dropped, also one that had only a placement on the
    /// screen, or one relative to such a placement. One relative to a virtual placement
    /// stays with it.
    @Test func eraseRemovesImagesThatAreLeftWithoutAPlacement() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 10, rows: 5)
        terminal.feed(text: image(1, "a=t") + image(2, "a=T,p=1,c=1,r=1") + image(3, "a=T,c=1,r=1,P=2,Q=1"))
        terminal.feed(text: image(4, "a=T,U=1,p=1,c=1,r=1") + image(5, "a=T,c=1,r=1,P=4,Q=1"))
        #expect(images(terminal) == [1, 2, 3, 4, 5])
        #expect(Set(placements(terminal).keys) == [2, 3, 4, 5])

        terminal.feed(text: "\(esc)[2J")
        #expect(images(terminal) == [4, 5])
        #expect(Set(placements(terminal).keys) == [4, 5])
    }

    @Test func eraseDropsATransmissionThatHasNotEnded() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 10, rows: 5)
        terminal.feed(text: "\(esc)_Ga=T,U=1,q=2,f=32,s=1,v=2,i=1,c=1,r=1,m=1;\(pixels(3))\(esc)\\")
        #expect(terminal.kittyGraphicsState.pending != nil)

        terminal.feed(text: "\(esc)[2J")
        #expect(terminal.kittyGraphicsState.pending == nil)

        // The next image is taken for itself and not for the end of the other one.
        terminal.feed(text: virtual(2))
        #expect(images(terminal) == [2])
    }

    /// The other buffer has a screen of its own, which this one does not erase.
    @Test func eraseLeavesTheOtherBuffersImages() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 10, rows: 5)
        terminal.feed(text: virtual(1) + cells(1) + "\r\n" + placed(2))
        terminal.feed(text: "\(esc)[?1049h" + placed(3) + "\(esc)[2J")
        #expect(images(terminal).isEmpty)

        terminal.feed(text: "\(esc)[?1049l")
        #expect(images(terminal) == [1, 2])
        #expect(placements(terminal) == [1: -1000, 2: 1])
        #expect(shown(terminal) == [1, 1])
    }

    /// Images that no cell shows any more do not stay for good: they are dropped for new
    /// ones when the storage is full, the one used the longest ago first.
    @Test func keptImagesGiveWayWhenTheStorageIsFull() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(
            cols: 10, rows: 5, kittyGraphics: KittyGraphicsConfiguration(storageLimitBytesPerScreen: 8))
        terminal.feed(text: virtual(1) + virtual(2) + "\(esc)[2J")
        #expect(images(terminal) == [1, 2])
        terminal.feed(text: virtual(3))
        #expect(images(terminal) == [2, 3])
        terminal.feed(text: "\(esc)[2J" + virtual(4))
        #expect(images(terminal) == [3, 4])
        #expect(terminal.kittyGraphicsState.totalImageBytes == 8)
    }

    @Test func fullResetDropsEverything() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 10, rows: 5, scrollback: 20)
        terminal.feed(text: placed(1) + String(repeating: "\r\n", count: 10) + virtual(2) + cells(2))
        terminal.feed(text: "\(esc)[?1049h" + virtual(3) + "\(esc)c")
        #expect(images(terminal).isEmpty)
        #expect(placements(terminal).isEmpty)
        terminal.feed(text: "\(esc)[?47h")
        #expect(images(terminal).isEmpty)
        #expect(!terminal.hasKittyPlacements)
    }

    // MARK: ED 3

    /// The two orders in which programs clear the screen with its scrollback. An image
    /// from either must not turn up on the lines that are written afterwards.
    @Test(arguments: ["\u{1b}[H\u{1b}[2J\u{1b}[3J", "\u{1b}[3J\u{1b}[H\u{1b}[2J"])
    func clearLeavesNoPlacedImageForLaterLines(clear: String) {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 10, rows: 5, scrollback: 20)
        terminal.feed(text: "\r\n" + placed(1) + String(repeating: "\r\n", count: 10) + placed(2) + virtual(3))
        #expect(placements(terminal) == [1: -6, 2: 4, 3: -1000])

        terminal.feed(text: clear)
        #expect(placements(terminal) == [3: -1000])
        #expect(images(terminal) == [3])
        terminal.feed(text: String(repeating: "\r\n", count: 10))
        #expect(placements(terminal) == [3: -1000])
    }

    /// The screen stays as it is, and so do the images on it. An image goes with its last
    /// placement, and so does one that is stored and not placed.
    @Test func erasingTheScrollbackLeavesTheImagesOfTheScreenInPlace() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 10, rows: 5, scrollback: 20)
        terminal.feed(text: placed(1) + placed(3) + String(repeating: "\r\n", count: 10))
        terminal.feed(text: "\(esc)[2;1H" + placed(2) + image(3, "a=p,c=1,r=1") + image(4, "a=t"))
        #expect(placements(terminal) == [1: -6, 2: 1, 3: 1])

        terminal.feed(text: "\(esc)[3J")
        #expect(placements(terminal) == [2: 1, 3: 1])
        #expect(terminal.kittyGraphicsState.placementsByKey.count == 2)
        #expect(images(terminal) == [2, 3])
    }

    /// Also where there is no scrollback to erase, and on the alternate screen, which has
    /// none.
    @Test(arguments: [false, true])
    func erasingAnEmptyScrollbackDropsImagesWithoutAPlacement(alternate: Bool) {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 10, rows: 5, scrollback: 20)
        if alternate { terminal.feed(text: "\(esc)[?1049h") }
        terminal.feed(text: image(1, "a=t") + virtual(2) + placed(3))
        #expect(images(terminal) == [1, 2, 3])

        terminal.feed(text: "\(esc)[3J")
        #expect(images(terminal) == [2, 3])
        #expect(placements(terminal) == [2: -1000, 3: 0])
    }

    /// An image that reaches from the scrollback into the screen keeps its place there, as
    /// one whose first rows were recycled does, and goes with the next erase of the screen.
    @Test func imageHalfInTheScrollbackStaysWhereItIs() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 10, rows: 5, scrollback: 20)
        terminal.feed(text: "\r\n\r\n" + image(1, "a=T,c=1,r=3,C=1") + String(repeating: "\r\n", count: 5))
        #expect(placements(terminal) == [1: -1])

        terminal.feed(text: "\(esc)[3J")
        #expect(placements(terminal) == [1: -1])
        #expect(images(terminal) == [1])
        terminal.feed(text: "\(esc)[2J")
        #expect(images(terminal).isEmpty)
    }

    /// The oldest rows were recycled already, which moved the placements once for each.
    @Test func erasingAFullScrollbackLeavesTheImagesOfTheScreenInPlace() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 10, rows: 5, scrollback: 20)
        terminal.feed(text: String(repeating: "\r\n", count: 50) + placed(1))
        terminal.feed(text: String(repeating: "\r\n", count: 10) + "\(esc)[3;1H" + placed(2))
        #expect(terminal.buffer.lines.count == 25)
        #expect(placements(terminal) == [1: -6, 2: 2])

        terminal.feed(text: "\(esc)[3J")
        #expect(placements(terminal) == [2: 2])
        #expect(images(terminal) == [2])
    }

    /// Whoever scrolled up is shown the screen again, with its images where they were.
    @Test func erasingTheScrollbackWhileScrolledUpLeavesTheImagesOfTheScreenInPlace() {
        let (terminal, _) = TerminalTestHarness.makeTerminal(cols: 10, rows: 5, scrollback: 20)
        terminal.feed(text: placed(1) + String(repeating: "\r\n", count: 10) + "\(esc)[2;1H" + placed(2))
        terminal.setViewYDisp(2)
        #expect(placements(terminal) == [1: -2, 2: 5])

        terminal.feed(text: "\(esc)[3J")
        #expect(terminal.buffer.yDisp == 0)
        #expect(placements(terminal) == [2: 1])
        #expect(images(terminal) == [2])
    }
}
