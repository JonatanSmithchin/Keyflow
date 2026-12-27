import SwiftUI

extension Ink {
    static let blue = Color(hex: 0x087DAB)
    static let sky = Color(hex: 0x6FD8FF)
    static let blueTint = Color(hex: 0xE1F6FF)
    static func hand(_ hand: Hand) -> Color { hand == .left ? blue : brand }
    static func key(_ hand: Hand) -> Color { hand == .left ? sky : light }
}
struct GrandStaff: View {
    @ObservedObject var m: Studio
    var beginBar = 0
    var count = 4
    var editor: StaffNote? = nil
    var editorRest: RestMark? = nil
    var onRest: ((RestMark) -> Void)? = nil
    var onPick: ((StaffNote) -> Void)? = nil
    var body: some View {
        GeometryReader { geo in
            let map = LineMap(
                lesson: m.lesson, notes: m.printNotes(beginBar, count), rests: m.printRests(beginBar, count),
                first: beginBar, count: count,
                width: geo.size.width, height: geo.size.height,
                staff: m.style == .staff, labels: m.labels,
                curves: m.printCurves(beginBar, count))
            let step = onPick == nil ? m.displayedStep : m.stepNow
            let current = m.playing ? m.progressBeat : editorRest == nil ? (editor?.beat ?? step?.beat ?? -1) : -1
            let valid = (m.live || m.mode == .playback || m.panel == .report) && !m.hits.isEmpty
            let played = valid ? m.noteResults : [:]
            Canvas { ctx, size in
                drawLine(&ctx, map, size.width, current, played)
            }
            .clipped().contentShape(Rectangle())
            .onTapGesture { pt in
                guard pt.x > map.lead, pt.x < geo.size.width - 20, !m.live, !m.playing
                else { return }
                if let onPick {
                    if let onRest, let r = map.nearestRest(pt.x, pt.y) {
                        onRest(r)
                    } else if let n = map.nearest(pt.x, pt.y) {
                        onPick(n)
                    }
                    return
                }
                let b = min(
                    beginBar + count, 1 + beginBar + Int((Double(pt.x) - map.lead) / map.unit / Double(map.beats)))
                m.selectRange(m.loopBar == b && m.endBar == b ? nil : b)
            }
        }
        .accessibilityLabel("第 \(beginBar+1) 到 \(beginBar+count) 小节，右手在上，左手在下。" + m.hint)
    }
    private func drawLine(
        _ ctx: inout GraphicsContext, _ map: LineMap, _ width: Double, _ current: Double, _ results: [Int: Bool]
    ) {
        let h = map.height
        let s = map.spacing
        let y1 = map.mid(.right)
        let y2 = map.mid(.left)
        let lead = map.lead
        let unit = map.unit
        let meter = map.beats
        let x0 = lead - 76 - Double(abs(map.signature)) * map.size * 0.95
        let xEnd = width - 22
        if let selection = m.highlightedBars, onPick == nil {
            let a = max(Double((selection.first - 1) * meter), map.start)
            let b = min(Double(selection.last * meter), map.end)
            if b > a {
                ctx.box(
                    .init(x: lead + (a - map.start) * unit, y: 4, width: unit * (b - a), height: h - 8),
                    Ink.bg.opacity(0.65), 9)
            }
        }
        if current >= map.start && current < map.end {
            let x = m.playing ? map.cursorX(current) : map.x(current)
            let ww = m.playing ? max(3, map.spacing * 0.63) : cap((map.rooms[current] ?? unit) * 0.92, 9, 51)
            ctx.box(.init(x: x - ww / 2, y: 4, width: ww, height: h - 8), Ink.soft, min(10, ww * 0.4))
            if h > 177 && !map.staff { ctx.box(.init(x: x - 10, y: 2, width: 20, height: 3.5), Ink.brand, 1.75) }
        }
        for i in 0..<count {
            let x = lead + Double(i * meter) * unit
            let active = m.nowBar == i + beginBar + 1
            let y = (y1 + y2) / 2
            let w = beginBar + i >= 99 ? 32.0 : 23.0
            ctx.box(.init(x: x - w / 2, y: y - 7, width: w, height: 14), active ? Ink.brand : .white, 5)
            ctx.label("\(i+beginBar+1)", x: x, y: y, size: 10, color: active ? .white : Ink.muted, weight: .semibold)
        }
        for hand in [Hand.right, .left] {
            let mid = map.mid(hand)
            let tint = Ink.hand(hand)
            var g = ctx
            if !m.hands.includes(hand) { g.opacity = m.playOther ? 0.65 : 0.35 }
            if map.staff {
                for j in -2...2 {
                    let y = mid + Double(j) * s
                    g.line(x0 + 6, y, xEnd, y, Ink.muted.opacity(0.64), 0.92)
                }
                let treble = map.clef(hand, map.start) == .treble
                let clef = Text(treble ? "𝄞" : "𝄢")
                    .font(.custom("Apple Symbols", size: s * (treble ? 7.7 : 6.6))).foregroundColor(Ink.text)
                g.draw(clef, at: CGPoint(x: x0 + 28, y: mid + 0.1 * s))
                for dir in [-1.0, 1.0] {
                    g.label(
                        String(dir < 0 ? meter : map.denominator), x: lead - 14, y: mid + dir * s, size: s * 1.91,
                        color: Ink.text, weight: .heavy)
                }
                if map.signature != 0 {
                    let up = map.signature > 0
                    let steps = up ? [4, 1, 5, 2, -1, 3, 0] : [0, 3, -1, 2, -2, 1, -3]
                    for j in 0..<abs(map.signature) {
                        let py = mid - Double(steps[j] - (treble ? 0 : 2)) * s / 2
                        g.label(
                            up ? "♯" : "♭", x: x0 + 48 + Double(j) * s * 0.95, y: py, size: s * 1.82, color: Ink.text)
                    }
                }
            } else {
                g.label("1 = C", x: lead - 32, y: mid - s * 0.86, size: 12.5, color: Ink.muted, weight: .bold)
                g.label("\(meter) / \(map.denominator)", x: lead - 32, y: mid + s * 1.03, size: 12, color: Ink.muted)
            }
            g.label(hand == .right ? "右" : "左", x: max(8, x0 - 17), y: mid, size: 13, color: tint, weight: .bold)
            if map.staff { drawChanges(&g, map, hand) }
            let beams = BeamLayout.groups(map.groups[hand] ?? [], map)
            let tuplets = map.staff ? TupletLayout.groups(map, hand: hand, beams: beams) : []
            drawContent(&g, map, hand, current, results, beams, tuplets)
            if map.staff {
                drawConnections(&g, map, hand)
                drawTuplets(&g, map, tuplets)
            }
        }
        if map.staff {
            ctx.line(x0 + 6, y1 - 2 * s, x0 + 6, y2 + 2 * s, Ink.text, 1.2)
            let brace = Text("{").font(.custom("Times New Roman", size: (y2 - y1 + 5 * s) * 1.13))
                .foregroundColor(Ink.text)
            var shrunk = ctx
            shrunk.translateBy(x: x0 - 1, y: (y1 + y2) / 2 - 1)
            shrunk.scaleBy(x: 0.23, y: 1)
            shrunk.draw(brace, at: .zero)
        }
        for b in 1...count {
            let x = lead + Double(b * meter) * unit
            if map.staff {
                let last = b + beginBar == m.lesson.bars
                ctx.line(
                    x, y1 - 2 * s, x, (b < count ? (y1 + y2) / 2 - 8 : y2 + 2 * s), Ink.muted.opacity(0.9),
                    last ? 2.2 : 1.03)
                if b < count { ctx.line(x, (y1 + y2) / 2 + 8, x, y2 + 2 * s, Ink.muted.opacity(0.9), 1) }
                if last { ctx.line(x - 4, y1 - 2 * s, x - 4, y2 + 2 * s, Ink.text, 1) }
            } else {
                for y in [y1, y2] { ctx.line(x, y - s * 2, x, y + s * 2, Ink.muted.opacity(0.6), 1.45) }
            }
        }
        if map.staff && !map.navigation.isEmpty { drawNavigation(&ctx, map) }
    }
    private func drawContent(
        _ g: inout GraphicsContext, _ map: LineMap, _ hand: Hand, _ current: Double, _ results: [Int: Bool],
        _ beams: [Int: BeamLayout], _ tuplets: [TupletLayout]
    ) {
        let tint = Ink.hand(hand)
        let s = map.spacing
        let mid = map.mid(hand)
        let groups = map.groups[hand] ?? []
        var priorAlter = [Int: Int]()
        var bar = -1
        let margin = cap(map.height * 0.051, 5.8, 11.5)
        let y = hand == .right ? margin : map.height - margin
        let edge = map.lead + (map.end - map.start) * map.unit
        let selection = onPick == nil ? m.highlightedBars : nil
        var captions = [StaffCaption]()
        var text = [(GraphicsContext.ResolvedText, Double)]()
        var reserved = [ClosedRange<Double>]()
        if map.staff && hand == .left {
            for pedal in map.pedals {
                let x = pedal.beat >= map.end ? edge - s : map.x(pedal.beat)
                let half = max(6, 0.8 * s) * (pedal.kind == .start ? 2 : 1)
                reserved.append((x - half)...(x + half))
            }
        }
        for tuplet in tuplets where abs(tuplet.y - y) < max(10, s * 1.55) {
            let center = (tuplet.x0 + tuplet.x1) / 2
            let half = tuplet.bracket ? abs(tuplet.x1 - tuplet.x0) / 2 : max(6, Double(tuplet.label.count) * s)
            reserved.append((center - half)...(center + half))
        }
        for (i, group) in groups.enumerated() {
            let now = Int(group.beat) / map.beats
            if bar != now || map.keyChanges.contains(where: { abs($0.beat(map.beats) - group.beat) < 0.00001 }) {
                priorAlter.removeAll(keepingCapacity: true)
                bar = now
            }
            var c = g
            if let selection, now < selection.first - 1 || now >= selection.last { c.opacity *= 0.33 }
            let x = group.x
            let beam = beams[i]
            let up = beam?.up ?? group.stemUp ?? (map.level(group) < 0)
            let direction = up ? 1.0 : -1.0
            let valid = group.notes.allSatisfy { results[Studio.noteCode($0.beat, $0.pitch)] == true }
            let highlighted =
                m.playing
                ? group.notes.contains(where: { m.playingNow($0, at: current) }) : group.beat == current && !valid
            let primary = valid ? Ink.green : highlighted ? tint : Ink.text
            let printed = group.labelNotes ?? group.notes
            let extreme = map.registerNotes(group)
            let showRegister = map.staff && !extreme.isEmpty
            let hasMark = printed.contains {
                $0.signs.contains(.trill) || $0.signs.contains(.fermata) || $0.signs.contains(.invertedFermata)
            }
            if !printed.isEmpty && (showRegister || (m.labels && !hasMark)) {
                let mark =
                    showRegister
                    ? extreme.map { $0.printedName }.joined(separator: "·")
                    : group.label(compact: map.height < 111)
                let safe = beam.map { abs($0.y - y) > s * 1.4 } ?? true
                let crowded = map.arcs.contains { arc in
                    arc.kind != .tie && arc.from.hand == hand && arc.from.beat <= group.beat
                        && arc.to.beat >= group.beat && ((arc.above ?? true) == (hand == .right))
                }
                let available =
                    group.notes.allSatisfy { abs(map.ordinate($0) - y) > s * 1.09 }
                    && (showRegister || (safe && !crowded && group.notes.allSatisfy { $0.graces.isEmpty }))
                if available && !mark.isEmpty {
                    // Keep register labels readable beside a fermata or a trill.
                    let dx = hasMark && showRegister ? max(19, 2.7 * s + 3 * Double(mark.count)) : 0
                    let tx = x + dx + 12 < map.lead + (map.end - map.start) * map.unit ? x + dx : x - dx
                    let size: Double = map.height < 134 ? 9.8 : group.room < 52 || map.height < 218 ? 10.5 : 12.5
                    let label = c.resolve(
                        Text(mark)
                            .font(.system(size: size, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundColor(highlighted ? tint : Ink.muted))
                    let width = label.measure(in: CGSize(width: 4096, height: 32)).width
                    let level = extreme.map { abs(map.level($0)) }.max() ?? 0
                    let priority = (highlighted ? 1000 : 0) + level + (group.beat == group.beat.rounded() ? 1 : 0)
                    captions.append(.init(x: tx, width: width, priority: priority))
                    text.append((label, c.opacity))
                }
            }
            if map.staff && group.notes.contains(where: { $0.signs.contains(.arpeggiate) }) {
                let ys = group.notes.map { map.ordinate($0) }
                let high = (ys.min() ?? mid) - 0.7 * s
                let low = (ys.max() ?? mid) + 0.7 * s
                let xx = x - 2.25 * s
                var shape = Path()
                shape.move(to: .init(x: xx, y: high))
                var y = high
                while y < low - 0.3 * s {
                    shape.addCurve(
                        to: .init(x: xx, y: y + s * 0.85), control1: .init(x: xx - 0.72 * s, y: y + 0.19 * s),
                        control2: .init(x: xx + 0.72 * s, y: y + 0.68 * s))
                    y += s * 0.85
                }
                c.stroke(shape, with: .color(primary), lineWidth: max(1, 0.18 * s))
            }
            var previousStep: Int?
            var moved = false
            let members = up ? group.notes : Array(group.notes.reversed())
            for (j, n) in members.enumerated() {
                let status = results[Studio.noteCode(n.beat, n.pitch)]
                let active =
                    m.playing
                    ? m.playingNow(n, at: current)
                    : editorRest == nil && (editor != nil ? editor == n : n.beat == current) && status != true
                let held =
                    !m.playing && n.beat < current && n.beat + n.length > current && editor == nil
                    && editorRest == nil
                let color =
                    status == false ? Ink.coral : status == true ? Ink.green : active || held ? tint : Ink.text
                let value = ValueStyle(quarters: n.length * 4 / Double(map.denominator), rhythm: n.rhythm)
                if map.staff {
                    let offset = map.level(n)
                    let y = map.ordinate(n)
                    if let last = previousStep, abs(last - offset) == 1 { moved.toggle() } else { moved = false }
                    previousStep = offset
                    let xx = x + (moved ? s * 1.14 * direction : 0)
                    if active || held { c.dot(xx, y, s * 1.10, tint.opacity(active ? 0.16 : 0.08)) }
                    var ledger = 6
                    while abs(offset) >= ledger {
                        let ly = mid + (offset > 0 ? -1.0 : 1.0) * Double(ledger) * s / 2
                        c.line(xx - s, ly, xx + s, ly, color.opacity(0.84), 1.07)
                        ledger += 2
                    }
                    let spelling = n.written
                    let old = priorAlter[n.position] ?? map.signatureAlter(spelling.step, at: n.beat)
                    if old != spelling.alter || n.printedAccidental == true {
                        let symbol = [-2: "𝄫", -1: "♭", 0: "♮", 1: "♯", 2: "𝄪"][spelling.alter] ?? ""
                        let accX = x - s * (1.21 + Double(j % 2) * 0.54)
                        if n.cancelBeforeAlteration == true {
                            c.label("♮", x: accX - s * 0.8, y: y, size: s * 1.8, color: color)
                        }
                        c.label(symbol, x: accX, y: y, size: s * 1.8, color: color)
                    }
                    priorAlter[n.position] = spelling.alter
                    if !n.graces.isEmpty { drawGrace(&c, map, n, xx, y, color) }
                    var head = c
                    head.translateBy(x: xx, y: y)
                    head.rotate(by: .degrees(-19))
                    let rx = s * (value.stem ? 0.66 : 0.8)
                    head.fill(
                        Path(ellipseIn: CGRect(x: -rx, y: -s * 0.46, width: rx * 2, height: s * 0.92)),
                        with: .color(color))
                    if value.open {
                        head.fill(
                            Path(ellipseIn: .init(x: -s * 0.4, y: -s * 0.205, width: s * 0.8, height: s * 0.41)),
                            with: .color(.white))
                    }
                    for k in 0..<value.dots {
                        c.dot(xx + s * (1.13 + Double(k) * 0.5), y - (offset % 2 == 0 ? s / 2 : 0), s * 0.155, color)
                    }
                    if !n.signs.isEmpty { drawMarks(&c, map, n, xx, y, up, color) }
                } else {
                    let fs = min(28.0, min(s * 2.25, 5.2 * s / Double(group.notes.count)))
                    let y = mid + (Double(j) - Double(members.count - 1) / 2) * fs * 1.38 * (up ? -1 : 1)
                    if active || held { c.dot(x, y, fs * 0.7, tint.opacity(0.12)) }
                    c.label(digits[n.pitch % 12], x: x, y: y, size: fs, color: color, weight: .semibold)
                    let octave = n.pitch / 12 - 5
                    for k in 0..<abs(octave) {
                        c.dot(
                            x, y + (octave > 0 ? -1 : 1) * fs * (0.63 + Double(k) * 0.19), max(1, fs * 0.085), color)
                    }
                    for k in 0..<value.dots { c.dot(x + fs * (0.54 + Double(k) * 0.32), y, fs * 0.09, color) }
                    for k in 0..<value.flags {
                        let yy = y + fs * (0.55 + Double(k) * 0.16)
                        c.line(x - fs * 0.38, yy, x + fs * 0.38, yy, color, 1.24)
                    }
                    if n.length >= 2 && j == 0 {
                        for k in 1..<Int(n.length) where n.beat + Double(k) < map.end {
                            let xx = map.x(n.beat + Double(k))
                            c.line(xx - map.unit * 0.16, mid, xx + map.unit * 0.16, mid, color, 1.5)
                        }
                    }
                }
            }
            if map.staff, group.notes.contains(where: { $0.tremolo != nil }) {
                drawTremolo(&c, map, groups, i, beams, primary)
            }
            if map.staff && group.value.stem {
                let sx = x + direction * s * 0.582
                let ys = group.notes.map { map.ordinate($0) }
                let base = up ? ys.max()! : ys.min()!
                let ey = beam?.y ?? ((up ? ys.min()! : ys.max()!) - direction * s * 3.04)
                c.line(sx, base - direction * s * 0.07, sx, ey, primary, cap(s * 0.17, 1.02, 1.55))
                if let b = beam {
                    if let destination = b.next {
                        for j in 0..<b.flags {
                            let y = Double(j) * s * 0.72 * direction
                            c.line(sx, ey + y, destination.x, destination.y + y, primary, s * 0.42)
                        }
                    }
                    for j in b.hooks {
                        let y = ey + Double(j) * s * 0.72 * direction
                        c.line(sx, y, sx + b.hookLength, y, primary, s * 0.42)
                    }
                } else {
                    for j in 0..<group.value.flags {
                        let y = ey + direction * Double(j) * s * 0.65
                        var curve = Path()
                        curve.move(to: .init(x: sx, y: y))
                        curve.addCurve(
                            to: .init(x: sx + s * 0.72, y: y + direction * s * 2.2),
                            control1: .init(x: sx + s * 0.4, y: y + direction * s * 0.92),
                            control2: .init(x: sx + s * 1.55, y: y + direction * s * 0.9))
                        c.stroke(curve, with: .color(primary), lineWidth: max(1, s * 0.24))
                    }
                }
            }
        }
        for (i, tx) in StaffCaption.positions(captions, within: (map.lead - 8)...(edge + 10), reserved: reserved) {
            var layer = g
            layer.opacity = text[i].1
            layer.draw(text[i].0, at: CGPoint(x: tx, y: y))
        }
        for r in map.rests where r.hand == hand {
            let full = r.fullBar == true || r.length == Double(map.beats)
            let point = map.restPoint(r)
            let x = point.x
            if editorRest == r || (m.playing && current >= r.beat && current < r.beat + r.length) {
                let box = CGRect(x: x - 1.25 * s, y: point.y - 1.85 * s, width: 2.5 * s, height: 3.7 * s)
                g.box(box, Ink.hand(hand).opacity(0.14), s * 0.65)
                g.stroke(Path(roundedRect: box, cornerRadius: s * 0.65), with: .color(Ink.hand(hand)), lineWidth: 1.4)
            }
            let value = ValueStyle(quarters: r.length * 4 / Double(map.denominator), rhythm: r.rhythm)
            if map.staff {
                let level = map.restLevel(r)
                let y = mid + level * s
                if full || value.base > 1.93 {
                    let anchor = level - (full || value.base >= 3.98 ? 1 : 0)
                    if abs(anchor) > 2 {
                        g.line(x - s, mid + anchor * s, x + s, mid + anchor * s, Ink.text, max(0.7, s * 0.11))
                    }
                }
                drawRest(&g, x, y, s, value, full)
                if let above = r.fermata { drawFermata(&g, x, y + (above ? -3.25 : 3.25) * s, s, above, Ink.text) }
            } else {
                g.label("0", x: x, y: mid, size: s * 2, color: Ink.muted)
            }
        }
    }
}
