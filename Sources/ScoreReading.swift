import CoreGraphics
import Foundation

/// A temporary grayscale strip. Coordinates stay in full-page pixels so two
/// neighbouring systems can agree on the same division, even across viewports.
private struct PaperInk {
    let context: CGContext
    let start: Int
    let end: Int
    let height: Double

    init?(_ page: CGImage, left: Double, right: Double, top: Double, bottom: Double) {
        let width = Double(page.width)
        height = Double(page.height)
        let rect = CGRect(
            x: left * width, y: top * height, width: (right - left) * width,
            height: (bottom - top) * height
        )
        .integral
        guard let crop = page.cropping(to: rect),
            let bitmap = CGContext(
                data: nil, width: crop.width, height: crop.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
            bitmap.data != nil
        else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: crop.width, height: crop.height)
        bitmap.setFillColor(gray: 1, alpha: 1)
        bitmap.fill(bounds)
        bitmap.draw(crop, in: bounds)
        context = bitmap
        start = Int(rect.minY)
        end = start + crop.height
    }

    func hasInk(_ y: Int) -> Bool {
        guard y >= start, y < end, let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return true }
        let row = pixels.advanced(by: (y - start) * context.bytesPerRow)
        return UnsafeBufferPointer(start: row, count: context.width).contains { $0 < 248 }
    }

    /// When a guessed boundary crosses a chord name, ending or rehearsal mark,
    /// prefer the white space just above it. Never cut through either staff.
    func gap(at edge: Double, within bounds: ClosedRange<Double>, directions: [Int]) -> Double? {
        let y = Int((edge * height).rounded())
        let a = max(start, Int(ceil(bounds.lowerBound * height)))
        let b = min(end, Int(floor(bounds.upperBound * height)))
        guard a < y, y < b else { return nil }
        if !hasInk(y - 1) && !hasInk(y) { return edge }
        let threshold = max(2, Int(height * 0.0008))
        for step in directions {
            var white = 0
            for i in stride(from: y, to: step < 0 ? a - 1 : b, by: step) {
                white = hasInk(i) ? 0 : white + 1
                if white == threshold { return Double(i - step * (white / 2)) / height }
            }
        }
        return nil
    }
}

extension SourceLine {
    /// Trim white space only on a display copy. A shared boundary may be moved
    /// between adjacent systems, but an outside edge may only gain ink.
    func trimmedForReading(on pageImage: CGImage, previous: SourceLine? = nil, next: SourceLine? = nil) -> SourceLine
    {
        guard left >= 0, right <= 1, left < right, top >= 0, bottom <= 1,
            top <= staffTop, staffTop < staffBottom, staffBottom <= bottom
        else { return self }
        let margin = 0.025
        let low = max(0, top - margin)
        let high = min(1, bottom + margin)
        guard let ink = PaperInk(pageImage, left: left, right: right, top: low, bottom: high) else { return self }
        let height = ink.height
        func division(_ upper: SourceLine, _ lower: SourceLine) -> Double? {
            guard upper.page == lower.page, upper.bottom + 1 / height >= lower.top,
                upper.left == lower.left, upper.right == lower.right,
                upper.staffBottom < lower.staffTop
            else { return nil }
            let gap = lower.staffTop - upper.staffBottom
            let a = max(upper.staffBottom + 0.1 * gap, upper.bottom - margin)
            let b = min(lower.staffTop - 0.1 * gap, lower.top + margin)
            guard a < b else { return nil }
            let edge = (upper.bottom + lower.top) / 2
            return ink.gap(at: edge, within: a...b, directions: [-1, 1])
        }
        var first = top
        var last = bottom
        if let previous, previous.page == page {
            first = division(previous, self) ?? top
        } else if top > 0 {
            first = ink.gap(at: top, within: low...staffTop, directions: [-1]) ?? top
        }
        if let next, next.page == page {
            last = division(self, next) ?? bottom
        } else if bottom < 1 {
            last = ink.gap(at: bottom, within: staffBottom...high, directions: [1]) ?? bottom
        }
        let scan = Int(floor(first * height))..<Int(ceil(last * height))
        guard let start = scan.first(where: ink.hasInk), let end = scan.last(where: ink.hasInk), end > start else {
            return self
        }
        var result = self
        let pad = max(2 / height, (staffBottom - staffTop) * 0.045)
        result.top = max(first, min(Double(start) / height, staffTop) - pad)
        result.bottom = min(last, max(Double(end + 1) / height, staffBottom) + pad)
        return result
    }

    /// Allocate the height of one page of systems at a common scale. A line
    /// containing lyrics needs more space than its neighbours, even on one page.
    static func readingHeights(_ lines: [SourceLine], width: Double, height: Double, enlarge: Int? = nil) -> [Double]
    {
        guard !lines.isEmpty else { return [] }
        let count = Double(lines.count)
        let ratios = lines.map { ($0.bottom - $0.top) * $0.aspect }
        let total = ratios.reduce(0, +)
        let widest = lines.map { $0.right - $0.left }.max() ?? 0
        let gutter = 6.0
        guard total.isFinite, ratios.allSatisfy({ $0 > 0 }), widest > 0, width > 0, height > 0 else {
            return Array(repeating: max(0, height / count), count: lines.count)
        }
        let scale = min(width / widest, max(0, height - count * gutter) / total)
        let padding = (height - total * scale) / count
        let heights = ratios.map { $0 * scale + padding }
        guard let index = enlarge, lines.indices.contains(index) else { return heights }
        let span = lines[index].right - lines[index].left
        guard span > 0 else { return heights }
        return ReadingLayout.enlarging(heights, at: index, limit: width * ratios[index] / span + gutter)
    }
}

enum ReadingLayout {
    /// Keep the other systems visible, even when the window is at its minimum
    /// height. Reading a note never changes the position of another note in its row.
    static func enlarging(_ heights: [Double], at index: Int, limit: Double, minimum: Double = 0) -> [Double] {
        guard heights.indices.contains(index), heights.count > 1 else { return heights }
        let budget = heights.indices.map { i in
            i == index ? 0 : max(0, min(heights[i] * 0.13, heights[i] - minimum))
        }
        let available = budget.reduce(0, +)
        let extra = min(available, heights[index] * 0.42, limit - heights[index])
        guard extra > 0 else { return heights }
        return heights.indices.map { i in
            i == index ? heights[i] + extra : heights[i] - budget[i] * extra / available
        }
    }
}
