//
//  KittyImageAtPoint.swift
//
#if !SWIFTTERM_EMBEDDED
#if os(macOS) || os(iOS) || os(visionOS)
import CoreGraphics
import Foundation

extension TerminalView {
    /// Returns the Kitty image that the view shows at a point, for example to
    /// copy it from a context menu.
    ///
    /// The image has the decoded pixels of what the application sent, not
    /// those on the screen: it is not scaled, and it is complete when a part
    /// of it is scrolled out of view or is behind another image. When the
    /// application shows only a part of the image, the result is that part. An
    /// animation gives its current frame. In a PNG, the color of a pixel that
    /// is partly transparent can be off by a rounding of the decoder.
    ///
    /// The method finds images that the application placed at a position and
    /// images in Unicode placeholder cells, also in the scrollback that the
    /// view shows. Where images overlap, the topmost one wins. An image counts
    /// for each cell that it covers, also where it leaves a part of the cell
    /// empty. Sixel and iTerm2 images are not found.
    ///
    /// - Parameter point: A point in the coordinate system of this view.
    /// - Returns: The image, with straight alpha in the sRGB color space, or
    ///   `nil` when there is no Kitty image at the point.
    public func kittyImage(at point: CGPoint) -> CGImage? {
        let found = withTerminal { terminal -> (image: KittyGraphicsRenderImage, part: KittyGraphicsPixelRect)? in
            guard let cell = viewportCellLocked(at: point) else { return nil }
            let snapshot = terminal.kittyGraphicsRenderSnapshot()
            let cellPixels = currentCellPixelSize()
            guard let placement = terminal.topmostKittyPlacement(
                      column: cell.column, textColumn: textColumnLocked(at: cell), row: cell.row,
                      snapshot: snapshot, cellWidth: cellPixels.width, cellHeight: cellPixels.height),
                  let image = snapshot.imagesById[placement.imageId] else { return nil }
            return (image, placement.visibleSource)
        }
        return found.flatMap { $0.image.cgImage(of: $0.part) }
    }

    /// The cell of the viewport at a point, by the column on the screen, or
    /// `nil` beside the cells.
    private func viewportCellLocked(at point: CGPoint) -> (column: Int, row: Int)? {
        terminal.terminalLock.preconditionLocked()
        let measured: CellDimension? = cellDimension
        guard let cell = measured, cell.width > 0, cell.height > 0 else { return nil }
        #if os(macOS)
        let fromTop = bounds.maxY - point.y
        #else
        // The view scrolls its content, whose first row is the buffer's.
        let fromTop = point.y - CGFloat(terminal.displayBuffer.yDisp) * cell.height
        #endif
        let column = ((point.x - bounds.minX) / cell.width).rounded(.down)
        let row = (fromTop / cell.height).rounded(.down)
        guard column >= 0, column < CGFloat(terminal.cols),
              row >= 0, row < CGFloat(terminal.rows) else { return nil }
        return (Int(column), Int(row))
    }

    /// The buffer column of the text that a cell of the viewport shows, which
    /// is another one than the cell's where a row is laid out right to left.
    private func textColumnLocked(at cell: (column: Int, row: Int)) -> Int {
        terminal.terminalLock.preconditionLocked()
        let buffer = terminal.displayBuffer
        guard let layout = TerminalBidi.layout(row: buffer.yDisp + cell.row, buffer: buffer,
                                               cols: terminal.cols, terminal: terminal,
                                               font: fontSet.normal, hostPolicy: bidiHostPolicy),
              cell.column < layout.visualToLogicalCol.count else { return cell.column }
        return layout.visualToLogicalCol[cell.column]
    }
}

extension Terminal {
    /// The topmost placement that covers a cell of the viewport, in the order
    /// that the renderers draw: images below the text, placeholder cells,
    /// images above the text, and each group by z-index and insertion order.
    ///
    /// Placed images cover columns of the screen. Placeholder cells are text:
    /// `textColumn` is the buffer column of what the cell shows. Call while holding terminalLock, with a snapshot made under that lock.
    func topmostKittyPlacement(
        column: Int, textColumn: Int, row: Int, snapshot: KittyGraphicsRenderSnapshot,
        cellWidth: Int, cellHeight: Int
    ) -> KittyGraphicsRenderPlacement? {
        // A placement far above the viewport can have a row near Int.min.
        func covers(_ start: Int, _ count: Int, _ cell: Int) -> Bool {
            let offset = cell.subtractingReportingOverflow(start)
            return start <= cell && !offset.overflow && offset.partialValue < count
        }
        let placed = snapshot.placements.last { placement in
            let area = placement.geometry
            return !placement.isVirtual && covers(area.column, area.columns, column) && covers(area.row, area.rows, row)
        }
        if let placed, placed.zIndex >= 0 { return placed }

        let inCell = visibleKittyPlaceholderPlacements(
            snapshot: snapshot, cellWidth: cellWidth, cellHeight: cellHeight
        ).first { visible in
            Int(visible.destination.x) / cellWidth == textColumn && Int(visible.destination.y) / cellHeight == row
        }
        guard let inCell else { return placed }
        return snapshot.placements.first { $0.token == inCell.token }
    }
}

private extension KittyGraphicsRenderImage {
    func cgImage(of part: KittyGraphicsPixelRect) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(rgba) as CFData),
              let whole = CGImage(
                  width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                  bytesPerRow: width * 4, space: space,
                  bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.last.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            return nil
        }
        return whole.cropping(to: CGRect(x: part.x, y: part.y, width: part.width, height: part.height))
    }
}
#endif
#endif
