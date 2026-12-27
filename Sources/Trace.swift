import SwiftUI

struct TraceLayout {
    let size: CGSize
    let grid: Grid
    let start: Double
    let length: Double
    let visible: [Hit]
    let rows: [Int]
    let gaps: [StaffNote]
    let bottom: CGFloat
    let midY: CGFloat
    let top: CGFloat = 35
    let left: CGFloat = 65
    let right: CGFloat = 20
    let scale: CGFloat
    var spacing: CGFloat { (bottom - top) / CGFloat(rows.count) }
    var unit: CGFloat { (size.width - left - right) / length }
    init(
        _ frame: CGSize, _ grid: Grid, _ notes: [Hit], _ center: Double, _ offset: Double? = nil,
        _ omissions: [StaffNote] = []
    ) {
        size = frame
        self.grid = grid
        let len = Double(grid.beats * 2)
        let first =
            offset ?? max(0, Double(Int(floor((center + 0.05) / Double(grid.beats))) - 1) * Double(grid.beats))
        length = len
        start = first
        let view = notes.filter { $0.beat >= first - 0.001 && $0.beat < first + len - 0.001 }
        visible = view
        let skipped = omissions.filter { $0.beat >= first - 0.001 && $0.beat < first + len - 0.001 }
        gaps = skipped
        let pitches = Set(view.map(\.pitch) + skipped.map(\.pitch))
        let low = pitches.min() ?? 60
        let high = pitches.max() ?? 67
        let lo = min(low, 60)
        let hi = max(high, 67)
        let all = Array(lo...hi).filter { p in !isBlack(p) || pitches.contains(p) }
        rows = all.count <= 9 ? all.reversed() : pitches.sorted(by: >)
        bottom = frame.height * 0.67
        midY = (frame.height + bottom) / 2 + 1
        let peak = view.compactMap { $0.error }.map { abs($0) }.max() ?? 0
        scale = max(110, CGFloat(peak))
    }
    func x(_ beat: Double) -> CGFloat { left + (beat - start + 0.13) * unit * length / (length + 0.18) }
    func y(_ p: Int) -> CGFloat { top + (Double(rows.firstIndex(of: p) ?? 0) + 0.5) * spacing }
    func offsetY(_ e: Int) -> CGFloat { midY - Double(e) / scale * (size.height - bottom) * 0.24 }
    func nearest(_ point: CGPoint) -> Hit? {
        let candidates = visible.filter { abs(x($0.plotBeat) - point.x) < unit * 0.77 }
        func d(_ h: Hit) -> CGFloat {
            let a = x(h.plotBeat)
            let z = a + min(unit * 0.93, h.duration / h.beatSeconds * unit)
            if point.y < bottom { return abs(y(h.pitch) - point.y) + max(0, a - point.x, point.x - z) }
            return abs(x(h.beat) - point.x) + abs(offsetY(h.error ?? 0) - point.y)
        }
        return candidates.min { d($0) < d($1) }
    }
}
struct Trace: View {
    @ObservedObject var m: Studio
    var review = false
    var body: some View {
        GeometryReader { geo in
            let center = m.playing ? m.playBeat : m.hits.last?.beat ?? 0
            let g = TraceLayout(geo.size, m.currentGrid, m.traceHits, center, m.pageOffset, m.omissions)
            Canvas { ctx, size in
                draw(ctx, size, g)
            }
            .contentShape(Rectangle())
            .onTapGesture { pos in
                if let h = g.nearest(pos) {
                    m.selectedID = m.selectedID == h.id ? nil : h.id
                } else {
                    m.selectedID = nil
                }
            }
            .accessibilityLabel("音符落点与相对拍点偏差。负值为提前，正值为滞后。")
        }
    }
    func draw(_ ctx: GraphicsContext, _ size: CGSize, _ g: TraceLayout) {
        let w = size.width
        let h = size.height
        let beat = g.unit
        let base = g.bottom
        let white = Color.white
        ctx.box(CGRect(origin: .zero, size: size), Ink.surface)
        for (i, p) in g.rows.enumerated() {
            let y = g.y(p)
            if i % 2 == 0 {
                ctx.box(
                    CGRect(x: g.left, y: y - g.spacing / 2, width: w - g.left - 13, height: g.spacing),
                    white.opacity(0.025))
            }
            ctx.label(
                pitchName(p), x: g.left - 17, y: y, size: min(13, g.spacing * 0.7), color: Ink.dim, weight: .semibold,
                anchor: .trailing)
            ctx.line(g.left, y + g.spacing / 2, w - 18, y + g.spacing / 2, white.opacity(0.048))
        }
        ctx.box(CGRect(x: 0, y: base, width: w, height: h - base), Color(hex: 0x191E34))
        ctx.line(0, base, w, base, white.opacity(0.1))
        let slots = g.grid.slots
        for k in 0..<2 {
            let offset = g.start + Double(k * g.grid.beats)
            for index in slots.indices {
                let slot = slots[index]
                let x = g.x(offset + slot)
                if abs(slot.rounded() - slot) > 0.001 {
                    ctx.line(x, g.top - 3, x, base, white.opacity(0.13), 1, dash: [2, 4])
                    ctx.dot(x, 21, 1.7, Ink.dim.opacity(0.65))
                }
            }
            for j in 0..<g.grid.beats {
                let b = offset + Double(j)
                let x = g.x(b)
                let strong = j == 0
                let current = (m.live || m.playing) && Int(m.playBeat) == Int(b)
                let chosen = slots.contains(Double(j))
                let colour = current ? Ink.light : strong ? white.opacity(0.92) : Ink.dim
                if current { ctx.dot(x, 18, 11, Ink.brand) }
                ctx.label(
                    "\(j+1)", x: x, y: 18, size: 13, color: current ? .white : colour,
                    weight: strong ? .bold : .medium)
                ctx.line(x, 32, x, base, colour.opacity(chosen ? (strong ? 0.36 : 0.21) : 0.11), strong ? 1.35 : 1)
                ctx.line(x, base, x, h - 12, white.opacity(0.06), 1, dash: [2, 4])
                if strong {
                    ctx.label(
                        "第 \(Int(b)/g.grid.beats+1) 小节", x: x + 18, y: 18, size: 11, color: Ink.dim.opacity(0.85),
                        anchor: .leading)
                }
            }
        }
        let margin = (h - base) * 0.31
        let mid = g.midY
        ctx.label("晚", x: 32, y: mid - margin, size: 11, color: Ink.late)
        ctx.label("准", x: 32, y: mid, size: 11, color: Ink.mint)
        ctx.label("早", x: 32, y: mid + margin, size: 11, color: Ink.early)
        ctx.line(g.left, mid, w - 18, mid, Ink.mint.opacity(0.3), 1, dash: [4, 4])
        var prev: CGPoint?
        var drawn = Set<Int>()
        for n in g.gaps {
            let x = g.x(n.beat)
            let y = g.y(n.pitch)
            let height = min(21, g.spacing * 0.74)
            let width = max(14, min(beat * n.length * 0.72, w - x - 14))
            let rect = CGRect(x: x, y: y - height / 2, width: width, height: height)
            ctx.stroke(
                Path(roundedRect: rect, cornerRadius: 4), with: .color(Ink.late),
                style: StrokeStyle(lineWidth: 1.4, dash: [3, 2]))
            if height > 10 && width > 35 {
                ctx.label(
                    "漏 " + pitchName(n.pitch), x: x + width / 2, y: y, size: 10, color: Ink.late, weight: .semibold)
            } else {
                ctx.label("×", x: x + width / 2, y: y, size: 10, color: Ink.late)
            }
        }
        for item in g.visible {
            let color = Ink.dot(item)
            let y = g.y(item.pitch)
            let target = g.x(item.beat)
            let x = cap(g.x(item.plotBeat), g.left - 7, w - 24)
            let width = max(5, min(w - 13 - x, beat * item.duration / item.beatSeconds * 0.97))
            let active = m.selectedID == item.id
            let height = min(25, g.spacing * 0.70)
            if abs(target - x) > 3 {
                ctx.line(target, y - height * 0.58, target, y + height * 0.58, white.opacity(0.65), 1.5)
                ctx.line(target, y, x, y, color, 2)
            }
            let rect = CGRect(x: x, y: y - height / 2, width: width, height: height)
            ctx.box(rect, color, min(6, height / 3))
            if item.pitchMiss {
                ctx.stroke(
                    Path(roundedRect: rect.insetBy(dx: -1, dy: -1), cornerRadius: 5),
                    with: .color(.white.opacity(0.88)), lineWidth: 1)
                ctx.label("×", x: x + width / 2, y: y, size: 11, color: Ink.surface, weight: .bold)
            }
            if active {
                ctx.stroke(
                    Path(roundedRect: rect.insetBy(dx: -3, dy: -3), cornerRadius: 8), with: .color(.white),
                    lineWidth: 1.5)
            }
            if !item.pitchMiss && width > 28 && height >= 10 {
                ctx.label(
                    pitchName(item.pitch), x: x + min(19, width / 2), y: y, size: cap(height * 0.72, 9, 12),
                    color: Ink.surface, weight: .bold)
            }
            if let error = item.error, drawn.insert(item.group).inserted {
                let dy = g.offsetY(error)
                let point = CGPoint(x: target, y: dy)
                let timing = item.kind < 0 ? Ink.early : item.kind > 0 ? Ink.late : Ink.mint
                if let a = prev { ctx.line(a.x, a.y, target, dy, Color(hex: 0x647094), 1.5) }
                prev = point
                if active { ctx.dot(target, dy, 10, timing.opacity(0.25)) }
                ctx.dot(target, dy, 5.7, Color(hex: 0x191E34))
                ctx.dot(target, dy, 4.25, timing)
                if item.slotLength * beat > 41 {
                    let labelY =
                        dy < base + 24 || dy > h - 24 ? (dy < mid ? dy + 14 : dy - 14) : dy + (error > 0 ? -14 : 14)
                    ctx.label(
                        signed(error), x: target, y: labelY, size: h < 226 ? 11 : 12, color: timing, weight: .semibold
                    )
                }
            } else if item.error == nil && drawn.insert(item.group).inserted {
                if item.slotLength * beat > 48 {
                    ctx.label(
                        item.grace == true ? "装饰音" : item.group == 0 ? "起拍" : item.pitchMiss ? "错音" : "估速",
                        x: target, y: mid + 15, size: 11, color: color)
                }
            }
        }
        if g.visible.isEmpty && g.gaps.isEmpty && !review {
            ctx.label(
                m.freePlay ? "自由弹奏 · 不计分" : "按下第一个音，从你的速度开始", x: w / 2, y: base / 2 + 15,
                size: 18, color: white.opacity(0.75), weight: .medium)
        }
        if m.playing || (m.live && !m.hits.isEmpty) {
            let x = g.x(m.playBeat)
            if x >= g.left - 10 && x < w - 10 {
                ctx.line(x, 32, x, base, Ink.light.opacity(0.13), 9)
                ctx.line(x, 32, x, base, .white.opacity(0.93), 1.6)
                ctx.dot(x, base, 3.5, .white)
            }
        }
    }
}

struct TraceHeader: View {
    @ObservedObject var m: Studio
    var body: some View {
        HStack(spacing: 18) {
            Text("音符落点").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            if m.example {
                Text("示例").font(.system(size: 11, weight: .semibold)).padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Ink.light.opacity(0.13), in: RoundedRectangle(cornerRadius: 5))
                    .foregroundStyle(Ink.light)
            }
            if m.live {
                HStack(spacing: 5) {
                    Circle().fill(Ink.mint).frame(width: 7, height: 7)
                    Text("跟拍中").font(.system(size: 12)).foregroundStyle(Ink.mint)
                }
            }
            if !m.live && !m.playing {
                let bounds = m.traceBounds
                let pos = m.pageOffset ?? bounds.upperBound
                if bounds.lowerBound < bounds.upperBound {
                    Button {
                        m.turnTrace(-1)
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(pos <= bounds.lowerBound).help("往前一小节")
                    Button {
                        m.turnTrace(1)
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(pos >= bounds.upperBound).help("往后一小节")
                }
            }
            Spacer()
            if !m.omissions.isEmpty { Text("虚线框 · 漏音").font(.system(size: 12)).foregroundStyle(Ink.late) }
            ForEach([(Ink.early, "提前"), (Ink.mint, "合拍"), (Ink.late, "滞后")], id: \.1) { c, t in
                HStack(spacing: 6) {
                    Circle().fill(c).frame(width: 8, height: 8)
                    Text(t).font(.system(size: 12, weight: .medium))
                }
            }
            Text("偏差 / ms").font(numeral(12, .medium)).foregroundStyle(Ink.dim)
        }
        .foregroundStyle(.white.opacity(0.84)).padding(.horizontal, 23).frame(height: 42)
        .background { Rectangle().fill(Ink.surface) }.buttonStyle(Pressed())
    }
}
