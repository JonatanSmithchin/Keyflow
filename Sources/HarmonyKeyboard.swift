import SwiftUI

/// Capture the first click and subsequent drag even when the window can be dragged by its background.
private struct HarmonyPointer: NSViewRepresentable {
    let move: (CGPoint?) -> Void

    final class Surface: NSView {
        var move: (CGPoint?) -> Void = { _ in }
        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { mouseDragged(with: event) }
        override func mouseDragged(with event: NSEvent) { move(convert(event.locationInWindow, from: nil)) }
        override func mouseUp(with event: NSEvent) { move(nil) }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    }

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.move = move }
}

/// Drawing and mouse input must share the same offset, including accidentals at the edges.
private struct HarmonyLayout {
    let keys: KeyMap
    let range: ClosedRange<Int>
    let offset: CGFloat
    let top: CGFloat

    init(_ size: CGSize, key: TonalKey, guide: Bool, expanded: Bool, include: [Int]) {
        let root = 60 + (key.tonic > 6 ? key.tonic - 12 : key.tonic)
        let low = min(root - 19, include.min() ?? root)
        let high = max(root + 12, expanded ? 76 : 0, include.max() ?? root)
        let notes = (low - (isBlack(low) ? 1 : 0))...(high + (isBlack(high) ? 1 : 0))
        range = notes
        top = guide ? 39 : 0
        let full = KeyMap(size, true)
        let count = full.whites.filter { notes.contains($0) }.count
        let width = max(1, size.width - 8) * CGFloat(full.whites.count) / CGFloat(count)
        keys = KeyMap(CGSize(width: width, height: max(1, size.height - top - 8)), true)
        offset = 4 + keys.width / 2 - keys.rect(notes.lowerBound).midX
    }

    func rect(_ pitch: Int) -> CGRect { keys.rect(pitch).offsetBy(dx: offset, dy: top + 4) }

    func pitch(at point: CGPoint) -> Int? {
        let point = CGPoint(x: point.x - offset, y: point.y - top - 4)
        guard let pitch = keys.key(point), range.contains(pitch) else { return nil }
        return pitch
    }
}

/// Voice order is shared by both rows. Straight segments between sorted
/// endpoints cannot cross, even when several voices move more than a third.
struct HarmonyKeyboard: View {
    let key: TonalKey
    let from: [Int]
    let to: [Int]
    let showMotion: Bool
    @ObservedObject var m: Studio
    let expanded: Bool
    let reserveGuide: Bool
    var include: [Int] = []
    var spellings: [Int: String] = [:]

    private func name(_ pitch: Int) -> String { spellings[pitch] ?? key.harmonyName(pitch) }

    private var comparing: Bool { showMotion && from.count == to.count && from != to }

    private var spokenNotes: String {
        guard comparing else { return to.map(name).joined(separator: "、") }
        return zip(from, to)
            .map { a, b in
                a == b ? "保留 " + name(b) : name(a) + " 移到 " + name(b)
            }
            .joined(separator: "，")
    }

    var body: some View {
        GeometryReader { geo in
            let layout = HarmonyLayout(
                geo.size, key: key, guide: comparing || reserveGuide, expanded: expanded, include: include)
            Canvas { ctx, size in
                let top = layout.top
                let rect = layout.rect
                ctx.box(CGRect(x: 0, y: top, width: size.width, height: size.height - top), Ink.surface, 9)
                for pitch in layout.keys.whites + layout.keys.blacks where layout.range.contains(pitch) {
                    drawKey(&ctx, rect(pitch), pitch)
                }
                if comparing {
                    for (i, start) in from.enumerated() {
                        let x = rect(start).midX
                        let end = rect(to[i]).midX
                        if start == to[i] {
                            ctx.line(x, 6, x, 13, Ink.green, 2)
                            ctx.line(x - 5, 17.5, x + 5, 17.5, Ink.green, 2)
                            ctx.line(x - 5, 21.5, x + 5, 21.5, Ink.green, 2)
                            ctx.line(x, 26, x, 33, Ink.green, 2)
                            continue
                        }
                        let color = Ink.hand(to.count >= 4 && i == 0 ? .left : .right)
                        ctx.line(x, 6, end, 33, color, 2)
                        ctx.dot(x, 6, 4.7, color)
                        ctx.dot(x, 6, 2.8, .white)
                        ctx.dot(end, 33, 4.5, color)
                        let angle: CGFloat = atan2(27, end - x)
                        let mid = (x + end) / 2
                        for side: CGFloat in [-0.58, 0.58] {
                            ctx.line(mid - 7 * cos(angle + side), 19.5 - 7 * sin(angle + side), mid, 19.5, color, 2.3)
                        }
                    }
                }
            }
            .overlay {
                HarmonyPointer { point in
                    let pitch = point.flatMap(layout.pitch)
                    let held = m.harmonyTouches[.pointer]?.first
                    guard held != pitch else { return }
                    if let held { m.releaseHarmonyKey(held, from: .pointer) }
                    if let pitch { m.playHarmonyKey(pitch, from: .pointer) }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(comparing ? "和弦声部移动" : "当前和弦")
        .accessibilityValue(spokenNotes)
        .accessibilityHint("按电脑键盘试弹。A 对应中央 C，S 对应 D，D 对应 E。")
    }

    private func drawKey(_ ctx: inout GraphicsContext, _ r: CGRect, _ pitch: Int) {
        let black = isBlack(pitch)
        let down = to.contains(pitch)
        let old = comparing && from.contains(pitch)
        let held = old && from.firstIndex(of: pitch) == to.firstIndex(of: pitch)
        let left = to.count >= 4 && (pitch == to.first || (old && pitch == from.first))
        let accent = held ? Ink.green : Ink.hand(left ? .left : .right)
        let upper: Color = down ? accent.opacity(0.75) : black ? Color(hex: 0x171C2C) : Ink.bg
        let lower: Color = down ? accent : black ? Color(hex: 0x30354C) : .white
        let x = r.midX
        let pressed = m.testKeys.contains(pitch)
        if black { ctx.box(r.offsetBy(dx: 1, dy: 2.5), .black.opacity(0.26), 5) }
        ctx.fill(
            Path(roundedRect: r, cornerRadius: 4),
            with: .linearGradient(
                Gradient(colors: [upper, lower]), startPoint: CGPoint(x: x, y: r.minY),
                endPoint: CGPoint(x: x, y: r.midY)))
        ctx.line(r.minX + 3, r.maxY - 3, r.maxX - 3, r.maxY - 3, black || down ? .white.opacity(0.2) : Ink.edge, 2)

        let ink: Color = down || black ? .white : old ? accent : Ink.muted
        let shortcut = expanded ? keyName(pitch) : ""
        let labelY = r.maxY - (expanded && (!black || r.height > 55) ? 30 : 13)
        if !shortcut.isEmpty && (!black || r.height > 55) {
            ctx.label(
                shortcut, x: x, y: r.maxY - 12, size: black ? 10 : 11,
                color: down ? .white.opacity(0.84) : black ? Ink.dim : Ink.muted, weight: .semibold)
        }
        if down || old || pressed || pitch % 12 == 0 {
            ctx.label(
                name(pitch), x: x, y: labelY, size: black ? (expanded ? 10 : 9.5) : (expanded ? 14 : 12),
                color: ink, weight: down || old ? .bold : .medium)
        }
        if pressed {
            ctx.stroke(
                Path(roundedRect: r.insetBy(dx: 1.6, dy: 1.6), cornerRadius: 4), with: .color(Ink.early), lineWidth: 3
            )
            ctx.box(CGRect(x: r.minX + 2, y: r.maxY - 5, width: r.width - 4, height: 5), Ink.early, 2)
        }
        if comparing && (old || down) {
            let y = labelY - (expanded ? 18 : 17)
            if held {
                ctx.line(x - 5, y - 2, x + 5, y - 2, ink, 2.1)
                ctx.line(x - 5, y + 2, x + 5, y + 2, ink, 2.1)
            } else if down {
                ctx.dot(x, y, 4.8, ink)
            } else {
                let circle = CGRect(x: x - 4.4, y: y - 4.4, width: 8.8, height: 8.8)
                ctx.stroke(Path(ellipseIn: circle), with: .color(ink), lineWidth: 2)
            }
        }
    }
}
