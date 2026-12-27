import AppKit
import PDFKit
import SwiftUI

@MainActor private final class PaperPage {
    let image: NSImage
    private let bitmap: CGImage
    private var bounds: [[Double]: ClosedRange<Double>] = [:]

    init(_ bitmap: CGImage) {
        self.bitmap = bitmap
        image = NSImage(cgImage: bitmap, size: .init(width: bitmap.width, height: bitmap.height))
    }

    func readingLine(_ index: Int, in rows: [SourceLine]) -> SourceLine {
        let line = rows[index]
        let above = index > 0 && rows[index - 1].page == line.page ? rows[index - 1] : nil
        let below = index + 1 < rows.count && rows[index + 1].page == line.page ? rows[index + 1] : nil
        var region = [line.left, line.right, line.top, line.bottom, line.staffTop, line.staffBottom]
        if let above { region += [above.bottom, above.staffBottom, above.left, above.right] }
        if let below { region += [below.top, below.staffTop, below.left, below.right] }
        if let cached = bounds[region] {
            var result = line
            result.top = cached.lowerBound
            result.bottom = cached.upperBound
            return result
        }
        let fitted = line.trimmedForReading(on: bitmap, previous: above, next: below)
        if fitted.top < fitted.bottom { bounds[region] = fitted.top...fitted.bottom }
        return fitted
    }
}

@MainActor private final class PaperCache {
    static let shared = PaperCache()
    private let images = NSCache<NSString, PaperPage>()
    init() {
        // A five-row window can span five PDF pages, each up to 2530 × 3650 pixels.
        images.totalCostLimit = 192 * 1024 * 1024
        images.countLimit = 6
    }
    func page(_ url: URL, _ number: Int, turn: Int, deskew: Bool) -> PaperPage? {
        let key = "\(url.path)#\(number)-\(turn)-\(deskew)" as NSString
        if let old = images.object(forKey: key) { return old }
        let result: PaperPage
        if url.pathExtension.lowercased() == "pdf" {
            guard let document = CGPDFDocument(url as CFURL), number > 0, number <= document.numberOfPages,
                let page = document.page(at: number)
            else { return nil }
            let src = page.getBoxRect(.cropBox)
            let swapped = (Int(page.rotationAngle) / 90 + turn) % 2 != 0
            let w = swapped ? src.height : src.width
            let h = swapped ? src.width : src.height
            guard w > 0, h > 0, w / h < 8, h / w < 8 else { return nil }
            let scale = min(2530 / w, 3650 / h)
            let width = Int(ceil(w * scale))
            let height = Int(ceil(h * scale))
            guard
                let context = CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return nil }
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.scaleBy(x: scale, y: scale)
            context.concatenate(
                page.getDrawingTransform(
                    .cropBox, rect: .init(x: 0, y: 0, width: w, height: h), rotate: Int32(90 * turn),
                    preserveAspectRatio: true))
            context.drawPDFPage(page)
            guard let bitmap = context.makeImage() else { return nil }
            result = PaperPage(bitmap)
        } else if let bitmap = try? Recognition.bitmap(
            url, longEdge: 3080, turn: turn, enhance: false, deskew: deskew)
        {
            result = PaperPage(bitmap)
        } else {
            return nil
        }
        images.setObject(result, forKey: key, cost: Int(result.image.size.width * result.image.size.height * 4))
        return result
    }
}

struct OriginalScore: View {
    @ObservedObject var m: Studio
    let url: URL
    let rows: [SourceLine]
    var body: some View {
        GeometryReader { geo in
            let automatic = cap(Int((geo.size.height + 12) / max(146, min(162, geo.size.width * 0.137))), 1, 4)
            let visible = m.rowsOnScreen(total: rows.count, automatic: automatic)
            let width = max(1, geo.size.width - 50)
            let height = max(1, geo.size.height - 6)
            let bar = m.nowBar
            let current = rows.firstIndex(where: { $0.contains(bar) }) ?? 0
            let limit = max(0, rows.count - visible)
            let top = m.viewportTop(line: current, rows: rows.count, visible: visible)
            let pages = rows[top..<(top + visible)]
                .map {
                    PaperCache.shared.page(
                        url, $0.page, turn: m.lesson.sourceTurn ?? 0, deskew: m.lesson.sourceDeskew ?? false)
                }
            let lines = pages.indices.map { i in
                let row = rows[top + i]
                return m.readingScore ? (pages[i]?.readingLine(top + i, in: rows) ?? row) : row
            }
            let heights =
                m.readingScore
                ? SourceLine.readingHeights(
                    lines, width: width - 36, height: height,
                    enlarge: m.enlargeCurrentRow ? current - top : nil)
                : Array(repeating: height / Double(max(1, visible)), count: visible)
            HStack(spacing: 5) {
                VStack(spacing: 0) {
                    ForEach(top..<(top + visible), id: \.self) { i in
                        let offset = i - top
                        strip(
                            lines[offset], index: i, sheet: pages[offset]?.image, width: width,
                            height: heights[offset]
                        )
                        .frame(width: width, height: heights[offset])
                    }
                }
                VStack(spacing: 6) {
                    nav("chevron.up", top > 0) { m.manualTop = top - 1 }
                    GeometryReader { bar in
                        let h = bar.size.height / Double(max(1, rows.count))
                        Capsule().fill(Ink.edge.opacity(0.65)).frame(width: 4)
                            .overlay(alignment: .top) {
                                Capsule().fill(Ink.light).frame(width: 4, height: max(7, h * Double(visible)))
                                    .offset(y: h * Double(top))
                            }
                            .frame(maxWidth: .infinity).contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        m.manualTop = cap(Int(value.location.y / max(1, h)) - visible / 2, 0, limit)
                                    })
                    }
                    .frame(width: 24)
                    nav("chevron.down", top < limit) { m.manualTop = top + 1 }
                }
                .frame(width: 24).padding(.vertical, 10)
            }
            .padding(.horizontal, 10)
            .onAppear { m.setViewport(visible) }
            .onChange(of: visible) { _, n in m.setViewport(n) }
            .onChange(of: current) { _, _ in if m.playing || m.live { m.manualTop = nil } }
            .onChange(of: m.scrollRequest) { _, _ in m.manualTop = nil }
        }
    }
    func nav(_ icon: String, _ enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(enabled ? Ink.brand : Ink.muted.opacity(0.45)).frame(width: 23, height: 24)
                .background(Ink.bg, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(Pressed()).disabled(!enabled)
    }
    @ViewBuilder func strip(_ line: SourceLine, index: Int, sheet: NSImage?, width: CGFloat, height: CGFloat)
        -> some View
    {
        let gutter = m.readingScore ? 6.0 : 3.0
        if let sheet, line.bottom > line.top, line.right > line.left, height > gutter, width > 36 {
            let ratio = sheet.size.height / max(1, sheet.size.width)
            let maxW = (width - 36) / (line.right - line.left)
            let maxH = (height - gutter) / (line.bottom - line.top)
            let w = min(maxW, maxH / ratio)
            let h = w * ratio
            let box = CGSize(width: w * (line.right - line.left), height: h * (line.bottom - line.top))
            let bar = m.nowBar
            let beat = m.progressBeat
            let selected = m.highlightedBars
            let first = line.measures.first?.bar ?? 1
            HStack(spacing: 4) {
                VStack(spacing: 1) {
                    RowDemoButton(m: m, index: index)
                    if height >= 49 || !m.canDemoRow {
                        Text("\(line.page) 页").font(numeral(11, .medium))
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                .foregroundStyle(line.contains(bar) ? Ink.brand : Ink.muted).frame(width: 32)
                ZStack(alignment: .topLeading) {
                    Color.white
                    Image(nsImage: sheet).resizable().interpolation(.high).frame(width: w, height: h)
                        .offset(x: -w * line.left, y: -h * line.top)
                        .frame(width: box.width, height: box.height, alignment: .topLeading)
                    Canvas { ctx, _ in
                        let y = max(1, (line.staffTop - line.top) * h - 5)
                        let high = min(box.height - y, (line.staffBottom - line.staffTop) * h + 10)
                        for item in line.measures {
                            let x = (item.left - line.left) * w
                            let dx = (item.right - item.left) * w
                            if let selected, item.bar < selected.first || item.bar > selected.last {
                                ctx.box(.init(x: x, y: 0, width: dx, height: box.height), .white.opacity(0.57))
                            }
                            if m.lesson.checkBars.contains(item.bar) {
                                ctx.line(x + 1, y + high + 2, x + dx - 1, y + high + 2, Ink.ochre, 1.5, dash: [4, 4])
                            }
                            if item.bar == bar {
                                ctx.box(.init(x: x, y: y, width: dx, height: high), Ink.brand.opacity(0.072), 5)
                                let local = beat - Double((bar - 1) * m.lesson.meter)
                                let column =
                                    ((m.playing
                                        ? item.cursor(local, end: Double(m.lesson.meter)) : item.position(local))
                                        - line.left) * w
                                ctx.box(
                                    .init(x: column - 7, y: y, width: 14, height: high), Ink.brand.opacity(0.115), 5)
                                ctx.line(column - 6, y - 2, column + 6, y - 2, Ink.brand, 3)
                                let events =
                                    m.playing
                                    ? m.currentScoreEvents(bar) : (m.displayedStep?.keys ?? []).map(ScoreEvent.note)
                                for event in events {
                                    guard let a = event.anchor, a.page == line.page else { continue }
                                    ctx.markSource(
                                        a, width: w, height: h, left: line.left, top: line.top,
                                        color: Ink.hand(event.hand), zoom: 1)
                                }
                            }
                        }
                    }
                }
                .frame(width: box.width, height: box.height).clipped().contentShape(Rectangle())
                .onTapGesture { point in
                    guard !m.live, !m.playing, !m.mic.armed, w > 0 else { return }
                    let p = point.x / w + line.left
                    if let event = m.lesson.sourceEvent(page: line.page, x: p, y: point.y / h + line.top) {
                        m.intake.requestEdit(
                            m.lesson, m, at: 1 + Int(event.beat) / m.lesson.meter, anchor: event.anchor)
                        return
                    }
                    guard let q = line.measures.first(where: { $0.left <= p && $0.right > p }) else { return }
                    m.selectRange(m.loopBar == q.bar && m.endBar == q.bar ? nil : q.bar)
                }
                .accessibilityLabel("原谱第 \(line.page) 页，第 \(first) 小节开始。" + m.hint)
            }
        } else {
            Button("原谱副本不可用，切回五线谱") { m.style = .staff }.buttonStyle(.link)
        }
    }
}
