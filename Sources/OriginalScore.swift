import AppKit
import PDFKit
import SwiftUI

/// A stored scan keeps its engraving. The practice cursor sits on a separate
/// layer: it can never obscure or replace the actual sheet's printed symbols.
@MainActor private final class PaperCache {
    static let shared = PaperCache()
    private let images = NSCache<NSString, NSImage>()
    init() {
        images.totalCostLimit = 128 * 1024 * 1024
        images.countLimit = 6
    }
    func page(_ url: URL, _ number: Int, turn: Int, deskew: Bool) -> NSImage? {
        let key = "\(url.path)#\(number)-\(turn)-\(deskew)" as NSString
        if let old = images.object(forKey: key) { return old }
        let result: NSImage?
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
            result = NSImage(cgImage: bitmap, size: .init(width: width, height: height))
        } else if let bitmap = try? Recognition.bitmap(
            url, longEdge: 3080, turn: turn, enhance: false, deskew: deskew)
        {
            result = NSImage(cgImage: bitmap, size: .init(width: bitmap.width, height: bitmap.height))
        } else {
            return nil
        }
        if let image = result {
            images.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height * 4))
        }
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
            let visible = min(rows.count, m.originalRows ?? automatic)
            let height = (geo.size.height - 6) / Double(max(1, visible))
            let current = rows.firstIndex(where: { $0.contains(m.nowBar) }) ?? 0
            let limit = max(0, rows.count - visible)
            let top = cap(m.manualTop ?? max(0, current - (visible >= 3 ? 1 : 0)), 0, limit)
            HStack(spacing: 5) {
                VStack(spacing: 0) {
                    ForEach(top..<(top + visible), id: \.self) { i in
                        strip(rows[i], width: geo.size.width - 50, height: height)
                            .frame(width: geo.size.width - 50, height: height)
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
            .onChange(of: current) { _, _ in m.manualTop = nil }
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
    @ViewBuilder func strip(_ line: SourceLine, width: CGFloat, height: CGFloat) -> some View {
        if let sheet = PaperCache.shared.page(
            url, line.page, turn: m.lesson.sourceTurn ?? 0, deskew: m.lesson.sourceDeskew ?? false),
            line.bottom > line.top, line.right > line.left
        {
            let ratio = sheet.size.height / max(1, sheet.size.width)
            let maxW = (width - 36) / (line.right - line.left)
            let maxH = (height - 3) / (line.bottom - line.top)
            let w = min(maxW, maxH / ratio)
            let h = w * ratio
            let box = CGSize(width: w * (line.right - line.left), height: h * (line.bottom - line.top))
            let bar = m.nowBar
            let beat = m.progressBeat
            let first = line.measures.first?.bar ?? 1
            HStack(spacing: 7) {
                VStack(spacing: 4) {
                    Text("\(line.page)").font(numeral(14, .semibold))
                    Text("页").font(.system(size: 11))
                }
                .foregroundStyle(line.contains(bar) ? Ink.brand : Ink.muted).frame(width: 24)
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
                            if m.loopBar != nil && (item.bar < m.startBar || item.bar > m.endBar) {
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
                                    ? m.currentScoreEvents(bar) : (m.stepNow?.keys ?? []).map(ScoreEvent.note)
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
