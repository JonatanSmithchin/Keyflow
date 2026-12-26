import SwiftUI

extension GrandStaff {
    // Match the pitch grid for all marks. Do not depend on a supplementary
    // Unicode font for silence, fermatas, grace notes or continuation lines.
    func drawRest(
        _ g: inout GraphicsContext, _ x: Double, _ y: Double, _ s: Double, _ value: ValueStyle, _ full: Bool
    ) {
        let ink = Ink.text
        if full || value.base > 1.93 {
            let top = full || value.base >= 3.98 ? y - s : y - s * 0.5
            g.box(.init(x: x - 0.78 * s, y: top, width: 1.56 * s, height: 0.53 * s), ink)
        } else if value.base >= 0.98 {
            func p(_ a: Double, _ b: Double) -> CGPoint { .init(x: x + s * a, y: y + s * b) }
            var path = Path()
            path.move(to: p(-0.37, -1.56))
            path.addLine(to: p(0.55, -0.55))
            path.addQuadCurve(to: p(0.53, 0.63), control: p(-0.39, 0.07))
            path.addCurve(to: p(-0.06, 1.57), control1: p(-0.45, 0.24), control2: p(-0.64, 0.88))
            path.addCurve(to: p(0.07, 0.38), control1: p(-1.12, 0.84), control2: p(-0.67, 0.06))
            path.addLine(to: p(-0.48, -0.18))
            path.addQuadCurve(to: p(-0.37, -1.56), control: p(0.4, -0.87))
            g.fill(path, with: .color(ink))
        } else {
            let flags = max(1, value.flags)
            let top = y - (flags > 2 ? 1.65 : 0.68) * s
            let bottom = top + Double(flags + 1) * s
            let base = x - Double(flags) * 0.24 * s
            g.line(x + 0.58 * s, top - 0.13 * s, base, bottom - 0.26 * s, ink, max(0.9, s * 0.14))
            for index in 0..<flags {
                let x0 = x + s * (0.59 - Double(index) * 0.28)
                let y0 = top + Double(index) * s
                var curl = Path()
                curl.move(to: CGPoint(x: x0, y: y0))
                curl.addQuadCurve(
                    to: .init(x: x0 - 0.94 * s, y: y0 + 0.19 * s), control: .init(x: x0 - 0.36 * s, y: y0 + 0.59 * s))
                g.stroke(curl, with: .color(ink), lineWidth: max(1, s * 0.2))
                g.dot(x0 - 0.89 * s, y0 + 0.03 * s, 0.305 * s, ink)
            }
        }
        for i in 0..<value.dots where !full { g.dot(x + s * (1.14 + Double(i) * 0.49), y - s / 2, s * 0.17, ink) }

    }
    /// A paired tremolo joins two stems. Keep the printed noteheads
    /// and their lengths intact even when playback has many attacks.
    func drawTremolo(
        _ g: inout GraphicsContext, _ map: LineMap, _ groups: [ChordGroup], _ index: Int,
        _ beams: [Int: BeamLayout], _ ink: Color
    ) {
        let s = map.spacing
        let group = groups[index]
        guard let n = group.notes.first(where: { $0.tremolo != nil }), let mark = n.tremolo,
            mark.kind != .stop, mark.valid
        else { return }
        func center(_ i: Int) -> CGPoint {
            let chord = groups[i]
            let beam = beams[i]
            let up = beam?.up ?? chord.stemUp ?? (map.level(chord) < 0)
            let dir = up ? 1.0 : -1.0
            let yy = chord.notes.map { map.ordinate($0) }
            let root = up ? yy.min()! : yy.max()!
            let tip = beam?.y ?? (root - dir * s * 3.04)
            let x = chord.x + (chord.value.stem ? dir * s * 0.582 : 0)
            let y = (tip + root) / 2 + dir * min(0.33, Double(chord.value.flags) * 0.18) * s
            return CGPoint(x: x, y: y)
        }
        let a = center(index)
        if mark.kind == .unmeasured {
            g.label("z", x: a.x, y: a.y, size: s * 1.6, color: ink, weight: .bold)
            return
        }
        var start = CGPoint(x: a.x - 0.74 * s, y: a.y + 0.24 * s)
        var end = CGPoint(x: a.x + 0.74 * s, y: a.y - 0.24 * s)
        if mark.kind == .start,
            let j = groups.indices.first(where: { j in
                abs(groups[j].beat - n.beat - n.length) < 0.00001
                    && groups[j].notes
                        .contains {
                            $0.voice == n.voice && $0.tremolo == Tremolo(kind: .stop, strokes: mark.strokes)
                        }
            })
        {
            let b = center(j)
            let pad = min(s * 0.35, max(0, b.x - a.x) * 0.12)
            start = CGPoint(x: a.x + pad, y: a.y)
            end = CGPoint(x: b.x - pad, y: b.y)
        }
        let gap = min(0.58, 2.1 / Double(max(1, mark.strokes - 1))) * s
        for k in 0..<mark.strokes {
            let dy = (Double(k) - Double(mark.strokes - 1) / 2) * gap
            g.line(start.x, start.y + dy, end.x, end.y + dy, ink, max(0.8, gap * 0.61))
        }
    }
    func drawTuplets(_ g: inout GraphicsContext, _ map: LineMap, _ groups: [TupletLayout]) {
        let s = map.spacing
        for group in groups {
            let x = (group.x0 + group.x1) / 2
            let y = group.y
            let hook = (group.above ? 1.0 : -1.0) * s * 0.62
            let size = cap(s * 1.52, 9, 17)
            let gap = group.label.isEmpty ? 0 : Double(group.label.count) * size * 0.32 + 2.5
            let ink = group.mark.evidence == .inferred ? Ink.muted : Ink.text
            if group.bracket {
                let w = max(0.78, s * 0.13)
                if group.starts { g.line(group.x0, y + hook, group.x0, y, ink, w) }
                if group.ends { g.line(group.x1, y + hook, group.x1, y, ink, w) }
                if x - gap > group.x0 {
                    g.line(group.x0, y, x - gap, y, ink, w)
                    g.line(x + gap, y, group.x1, y, ink, w)
                }
            }
            if !group.label.isEmpty {
                g.box(
                    CGRect(x: x - gap + 1, y: y - size * 0.54, width: 2 * gap - 2, height: size * 1.08),
                    Color.white.opacity(0.93), 2)
                let number = Text(group.label).font(.system(size: size, weight: .semibold, design: .serif)).italic()
                    .foregroundColor(ink)
                g.draw(number, at: CGPoint(x: x, y: y))
            }
        }
    }
    func drawNavigation(_ c: inout GraphicsContext, _ map: LineMap) {
        let s = map.spacing
        for mark in map.navigation {
            let left = map.lead + (Double((mark.bar - 1) * map.beats) - map.start) * map.unit
            let right = left + Double(map.beats) * map.unit
            let text: String
            var leading = true
            switch mark.kind {
            case .forward, .backward:
                let forward = mark.kind == .forward
                let dir = forward ? 1.0 : -1.0
                let x = forward ? left : right
                let gap = min(0.94 * s, max(2.8, map.unit * 0.15))
                for hand in [Hand.right, .left] {
                    let mid = map.mid(hand)
                    c.line(x, mid - 2 * s, x, mid + 2 * s, Ink.text, max(1.7, 0.34 * s))
                    let rule = x + dir * gap * 0.46
                    c.line(rule, mid - 2 * s, rule, mid + 2 * s, Ink.text, max(0.88, 0.12 * s))
                    for k in [-0.5, 0.5] { c.dot(x + dir * gap, mid + s * k, max(0.88, 0.17 * s), Ink.text) }
                }
                guard !forward && mark.times > 2 else { continue }
                text = "×\(mark.times)"
                leading = false
            case .ending: text = mark.passes.map(String.init).joined(separator: ",") + "."
            case .segno: text = "Segno"
            case .coda: text = "Coda"
            case .daCapo:
                text = "D.C."
                leading = false
            case .dalSegno:
                text = "D.S."
                leading = false
            case .toCoda:
                text = "To Coda"
                leading = false
            case .fine:
                text = "Fine"
                leading = false
            default: continue
            }
            let y = max(6, map.mid(.right) - 3.55 * s)
            let x = leading ? left + 5 : right - 4
            c.label(
                text, x: x, y: y, size: cap(s * 1.25, 9, 13), color: Ink.brand, weight: .bold,
                anchor: leading ? .leading : .trailing)
        }
    }
    func drawChanges(_ g: inout GraphicsContext, _ map: LineMap, _ hand: Hand) {
        let mid = map.mid(hand)
        let s = map.spacing
        for change in map.clefs where change.hand == hand && change.beat > map.start {
            let treble = change.clef == .treble
            let next = map.groups[hand]?.first { abs($0.beat - change.beat) < 0.001 }
            let accidental = next?.notes.contains(where: { $0.printedAccidental == true }) == true
            let margin = accidental ? 3.05 : 2.15
            let x = map.x(change.beat) - s * margin
            let glyph = Text(treble ? "𝄞" : "𝄢").font(.custom("Apple Symbols", size: s * (treble ? 5.8 : 4.8)))
                .foregroundColor(Ink.text)
            g.draw(glyph, at: CGPoint(x: x, y: mid))
        }
        // Show a changed key on the affected measure as well as in the next system.
        for key in map.keyChanges {
            let sharp = key.fifths >= 0
            let dir = key.fifths == 0 ? "♮" : sharp ? "♯" : "♭"
            let x = map.lead + (key.beat(map.beats) - map.start) * map.unit
            let mark = key.fifths == 0 ? dir : String(abs(key.fifths)) + dir
            g.label(mark, x: x + 4, y: mid - 2.95 * s, size: max(8, s * 1.25), color: Ink.muted, weight: .bold)
        }
    }
    func drawFermata(_ g: inout GraphicsContext, _ x: Double, _ y: Double, _ s: Double, _ above: Bool, _ ink: Color) {
        let dir = above ? -1.0 : 1.0
        var path = Path()
        path.move(to: .init(x: x - 1.08 * s, y: y - 0.2 * dir * s))
        path.addCurve(
            to: .init(x: x + 1.08 * s, y: y - 0.2 * dir * s), control1: .init(x: x - s, y: y + 1.55 * dir * s),
            control2: .init(x: x + s, y: y + 1.55 * dir * s))
        path.addCurve(
            to: .init(x: x - 1.08 * s, y: y - 0.2 * dir * s), control1: .init(x: x + 0.73 * s, y: y + 1.15 * dir * s),
            control2: .init(x: x - 0.73 * s, y: y + 1.15 * dir * s))
        g.fill(path, with: .color(ink))
        g.dot(x, y + 0.12 * dir * s, max(s * 0.23, 1.28), ink)
    }
    func drawMarks(
        _ g: inout GraphicsContext, _ map: LineMap, _ note: StaffNote, _ x: Double, _ y: Double, _ up: Bool,
        _ ink: Color
    ) {
        let s = map.spacing
        let mid = map.mid(note.hand)
        let dir = up ? 1.0 : -1.0
        let signs = note.signs
        var shortY = y + dir * s * (map.level(note) % 2 == 0 ? 1.5 : 1)
        if signs.contains(.staccatissimo) {
            var wedge = Path()
            wedge.move(to: .init(x: x - s * 0.28, y: shortY + dir * s * 0.45))
            wedge.addLine(to: .init(x: x + s * 0.28, y: shortY + dir * s * 0.45))
            wedge.addLine(to: .init(x: x, y: shortY - dir * s * 0.42))
            wedge.closeSubpath()
            g.fill(wedge, with: .color(ink))
            shortY += dir * s * 0.88
        }
        if signs.contains(.staccato) || signs.contains(.detachedLegato) {
            g.dot(x, shortY, max(1, s * 0.17), ink)
            shortY += dir * s * 0.55
        }
        if signs.contains(.tenuto) || signs.contains(.detachedLegato) {
            g.line(x - s * 0.59, shortY, x + s * 0.59, shortY, ink, max(0.9, s * 0.15))
            shortY += dir * s * 0.55
        }
        if signs.contains(.marcato) {
            g.line(x - s * 0.48, shortY - dir * s * 0.36, x, shortY + dir * s * 0.54, ink, max(1, 0.17 * s))
            g.line(x, shortY + dir * s * 0.54, x + s * 0.48, shortY - dir * s * 0.36, ink, max(1, 0.19 * s))
        }
        if signs.contains(.accent) {
            g.line(x - s * 0.62, shortY - s * 0.3, x + s * 0.62, shortY, ink, max(0.98, s * 0.15))
            g.line(x - s * 0.62, shortY + s * 0.3, x + s * 0.62, shortY, ink, max(0.98, s * 0.15))
        }
        let upper = max(0.9 * s, min(mid - 3.22 * s, y - 1.62 * s))
        if signs.contains(.fermata) { drawFermata(&g, x, upper, s, true, ink) }
        if signs.contains(.invertedFermata) { drawFermata(&g, x, max(mid + 3 * s, y + 1.45 * s), s, false, ink) }
        if signs.contains(.trill) {
            g.draw(
                Text("tr").font(.custom("TimesNewRomanPS-BoldItalicMT", size: max(11, s * 1.98)))
                    .foregroundColor(ink), at: .init(x: x, y: upper))
        }
        if signs.contains(.mordent) || signs.contains(.upperMordent) {
            var wave = Path()
            wave.move(to: .init(x: x - 1.2 * s, y: upper))
            for k in 1...5 {
                wave.addLine(to: .init(x: x + Double(k - 3) * s * 0.42, y: upper + (k % 2 == 1 ? -0.37 : 0.37) * s))
            }
            wave.addLine(to: .init(x: x + 1.2 * s, y: upper))
            g.stroke(wave, with: .color(ink), lineWidth: max(1, s * 0.21))
            if signs.contains(.mordent) { g.line(x, upper - s * 0.82, x, upper + s * 0.82, ink, 1) }
        }
        if signs.contains(.turn) || signs.contains(.invertedTurn) {
            let sign = signs.contains(.turn) ? 1.0 : -1.0
            var shape = Path()
            shape.move(to: .init(x: x - 0.8 * s, y: upper))
            shape.addCurve(
                to: .init(x: x, y: upper), control1: .init(x: x - 1.64 * s, y: upper + 0.5 * sign * s),
                control2: .init(x: x - 0.64 * s, y: upper + 1.23 * sign * s))
            shape.addCurve(
                to: .init(x: x + 0.8 * s, y: upper), control1: .init(x: x + 0.64 * s, y: upper - 1.23 * sign * s),
                control2: .init(x: x + 1.64 * s, y: upper - 0.5 * sign * s))
            g.stroke(shape, with: .color(ink), lineWidth: max(1, s * 0.26))
        }
    }
    func drawGrace(
        _ g: inout GraphicsContext, _ map: LineMap, _ note: StaffNote, _ x: Double, _ y: Double, _ ink: Color
    ) {
        for after in [false, true] {
            let items = note.graces.filter { $0.after == after }
            guard !items.isEmpty else { continue }
            let s = map.spacing
            let limit = map.lead + (map.end - map.start) * map.unit
            let stop = min(limit, map.x(min(map.end, note.beat + note.length)))
            let last = after ? max(x + 1.65 * s, stop - 1.26 * s) : x - 1.35 * s
            let unit = min(
                1.03 * s, max(0.61 * s, ((map.rooms[note.beat] ?? map.unit) - 1.6 * s) / Double(items.count + 1)))
            let a = max(map.lead + 0.2 * s, last - Double(items.count - 1) * unit)
            let clef = map.clef(note.hand, note.beat)
            let mid = map.mid(note.hand)
            let levels = items.map { $0.note.position - clef.middle }
            let points = levels.map { mid - Double($0) * s * 0.5 }
            let upper = max(0.56 * s, (points.min() ?? y) - s * 2.18)
            for (i, cue) in items.enumerated() {
                let xx = a + Double(i) * unit
                let yy = points[i]
                for link in cue.slurs ?? []
                where note.slurs.contains(where: { $0.number == link.number && $0.kind != link.kind }) {
                    let sign = link.above == true ? -1.0 : 1.0
                    let start = CGPoint(x: xx, y: yy + sign * 0.48 * s)
                    let end = CGPoint(x: x, y: y + sign * 0.6 * s)
                    let baseline = sign < 0 ? min(start.y, end.y) : max(start.y, end.y)
                    var hook = Path()
                    hook.move(to: start)
                    hook.addQuadCurve(
                        to: end,
                        control: .init(x: (x + xx) / 2, y: baseline + sign * min(s * 1.35, abs(x - xx) * 0.45)))
                    g.stroke(hook, with: .color(ink), lineWidth: max(0.74, s * 0.105))
                }
                if abs(levels[i]) >= 6 {
                    for k in stride(from: 6, through: abs(levels[i]), by: 2) {
                        let line = mid + Double(k) * (levels[i] > 0 ? -0.5 : 0.5) * s
                        g.line(xx - 0.54 * s, line, xx + 0.53 * s, line, ink, 0.75)
                    }
                }
                if cue.showAccidental == true {
                    let kind = [-1: "♭", 0: "♮", 1: "♯"][cue.note.written.alter] ?? ""
                    g.label(kind, x: xx - s * 0.89, y: yy, size: s * 1.26, color: ink)
                }
                g.fill(
                    Path(ellipseIn: .init(x: xx - 0.385 * s, y: yy - s * 0.30, width: s * 0.77, height: s * 0.60)),
                    with: .color(ink))
                let shaft = xx + s * 0.32
                g.line(shaft, yy, shaft, upper, ink, max(0.73, s * 0.105))
                if cue.slash && i == 0 {
                    g.line(shaft - s * 0.62, upper + s * 1.51, shaft + s * 0.45, upper + s * 0.64, ink, 0.92)
                }
                for k in 0..<min(cue.flags, 3) {
                    let v = upper + Double(k) * s * 0.42
                    if i + 1 < items.count { g.line(shaft, v, shaft + unit, v, ink, max(1, s * 0.24)) }
                    if items.count == 1 {
                        var flag = Path()
                        flag.move(to: .init(x: shaft, y: v))
                        flag.addQuadCurve(
                            to: .init(x: shaft + 0.45 * s, y: v + s * 1.26),
                            control: .init(x: shaft + 0.69 * s, y: v + 0.65 * s))
                        g.stroke(flag, with: .color(ink), lineWidth: s * 0.16)
                    }
                }
            }
        }
    }
    func drawConnections(_ g: inout GraphicsContext, _ map: LineMap, _ hand: Hand) {
        let s = map.spacing
        let mid = map.mid(hand)
        let end = map.lead + (map.end - map.start) * map.unit
        for arc in map.arcs where arc.from.hand == hand {
            let a = arc.from
            let b = arc.to
            let from = a.beat < map.start ? map.lead + 0.25 * s : map.x(a.beat)
            let to = b.beat >= map.end ? end - 0.24 * s : map.x(b.beat)
            let y0 = a.beat < map.start ? map.ordinate(b) : map.ordinate(a)
            let y1 = b.beat >= map.end ? map.ordinate(a) : map.ordinate(b)
            if arc.kind == .trill {
                let x0 = from + s * 1.15
                let x1 = min(end - 1, map.x(b.beat + b.length) - s * 1.56)
                if x1 - x0 > 2 {
                    let y = max(0.9 * s, min(mid - 3.22 * s, y0 - 1.62 * s))
                    var wave = Path()
                    wave.move(to: .init(x: x0, y: y))
                    var k = 0
                    while x0 + Double(k) * s * 0.44 < x1 {
                        k += 1
                        wave.addLine(to: .init(x: x0 + Double(k) * s * 0.44, y: y + (k % 2 == 0 ? 1 : -1) * s * 0.22))
                    }
                    g.stroke(wave, with: .color(Ink.text), lineWidth: max(0.98, 0.18 * s))
                }
                continue
            }
            let tie = arc.kind == .tie
            let above = arc.above ?? (map.level(a) >= 0)
            let direction = above ? -1.0 : 1.0
            let x0 = from + s * (tie ? 0.57 : 0.15)
            let x1 = to - s * (tie ? 0.57 : 0.15)
            guard x1 - x0 > 2 else { continue }
            let near = y0 + direction * s * (tie ? 0.45 : 1.06)
            let far = y1 + direction * s * (tie ? 0.45 : 1.06)
            var extreme = above ? min(near, far) : max(near, far)
            if !tie {
                for n in map.notes where n.hand == hand && n.beat > a.beat && n.beat < b.beat {
                    let v = map.ordinate(n) + direction * s * 1.08
                    extreme = above ? min(extreme, v) : max(extreme, v)
                }
            }
            let h = tie ? 0.87 * s : min(1.84 * s, (x1 - x0) * 0.23)
            let peak = cap(extreme + direction * h, 0.28 * s, map.height - 0.28 * s)
            let d = (x1 - x0) * (tie ? 0.24 : 0.21)
            let line = max(0.95, 0.18 * s) * direction
            var path = Path()
            path.move(to: .init(x: x0, y: near))
            path.addCurve(
                to: .init(x: x1, y: far), control1: .init(x: x0 + d, y: peak), control2: .init(x: x1 - d, y: peak))
            path.addCurve(
                to: .init(x: x0, y: near), control1: .init(x: x1 - d, y: peak - line),
                control2: .init(x: x0 + d, y: peak - line))
            g.fill(path, with: .color(Ink.text))
        }
        if hand == .left {
            for (beat, signs) in Dictionary(grouping: map.pedals, by: \.beat) {
                let down = signs.contains { $0.kind == .start || $0.kind == .resume || $0.kind == .sostenuto }
                let up = signs.contains { $0.kind == .stop || $0.kind == .discontinue }
                let change = (up && down) || signs.contains { $0.kind == .change }
                let x = beat >= map.end ? end - s : map.x(beat)
                g.label(
                    change ? "↥" : down ? "Ped." : "✳", x: x, y: map.height - 0.82 * s,
                    size: max(8, s * 1.28), color: Ink.text, weight: .semibold)
            }
        }
    }
}
