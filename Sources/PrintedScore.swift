import CoreGraphics
import Foundation

/// Positions below are measured in staff spaces, independent of page size and DPI.
struct InkBeam {
    var x0: Double
    var x1: Double
    var y0: Double
    var y1: Double
    init?(_ q: [CGPoint]) {
        let points = q.sorted { $0.x < $1.x }
        guard points.count == 4 else { return nil }
        let a = points[0]
        let b = points[1]
        let c = points[2]
        let d = points[3]
        guard abs(a.x - b.x) < 0.15, abs(c.x - d.x) < 0.15, c.x - b.x > 0.48,
            (0.17...0.72).contains(abs(a.y - b.y)), (0.17...0.72).contains(abs(c.y - d.y))
        else { return nil }
        x0 = a.x
        x1 = d.x
        y0 = (a.y + b.y) / 2
        y1 = (c.y + d.y) / 2
    }
    func at(_ x: Double) -> Double { y0 + (y1 - y0) * (x - x0) / (x1 - x0) }
}
struct PrintedSystem {
    var id: Int
    var top: Double
    var bottom: Double
    var edge: [Double]
    var lo: Double
    var hi: Double
    var cropTop = 0.0
    var cropBottom = 0.0
    var left: Double { edge.first! }
    var right: Double { edge.last! }
    func middle(_ hand: Hand) -> Double { hand == .right ? top : bottom }
}
struct PrintedGeometry {
    var width: Double
    var height: Double
    var marks: [PrintGlyph]
    var strokes: [PrintLine]
    var beams: [InkBeam]
    var curves: [[CGPoint]]
    var systems: [PrintedSystem]
    var stems: [PrintLine]
    init?(_ page: PrintedPage) {
        let unit = median(page.glyphs.filter { $0.isHead }.map(\.size)) * 0.25
        guard unit > 0.08, page.width / unit < 1000, page.height / unit < 1800, page.glyphs.count < 18000 else {
            return nil
        }
        func normalize(_ pt: CGPoint) -> CGPoint { .init(x: pt.x / unit, y: pt.y / unit) }
        let glyphs = page.glyphs.map {
            PrintGlyph(code: $0.code, x: $0.x / unit, y: $0.y / unit, size: $0.size / unit)
        }
        let lines = page.lines.map { PrintLine(a: normalize($0.a), b: normalize($0.b), width: $0.width / unit) }
        let bars = page.bars.map { $0.map(normalize) }
        width = page.width / unit
        height = page.height / unit
        marks = glyphs.sorted { $0.x < $1.x }
        strokes = lines
        beams = bars.compactMap(InkBeam.init)
        curves = page.arcs.map { $0.map(normalize) }
        let horizontal = lines.filter { $0.dy < 0.025 && $0.dx > 3.1 }
        let vertical = lines.filter { $0.dx < 0.02 && $0.dy > 1.2 }
        stems = vertical.filter { $0.dy < 16 && $0.width < 0.2 }
        // A run of five real lines is required for each clef. Some PDFs use a
        // single line per system, others a segment per measure.
        var centers = [Double]()
        let candidates = glyphs.filter { $0.clef != nil && $0.size > 3.55 }.sorted { $0.y < $1.y }
        guard candidates.count <= 128, lines.count < 30000 else { return nil }
        for c in candidates {
            let y = c.y + (c.clef == .treble ? -1 : 1)
            guard !centers.contains(where: { abs($0 - y) < 0.18 }) else { continue }
            if (-2...2).allSatisfy({ j in horizontal.contains(where: { abs($0.y - y - Double(j)) < 0.08 }) }) {
                centers.append(y)
            }
        }
        guard !centers.isEmpty, centers.count % 2 == 0 else { return nil }
        // Assign ink locally in x. A deep bass chord and high treble
        // notes on the following system may share a horizontal band.
        Self.assign(&marks, centers: centers, stems: stems)
        var found = [PrintedSystem]()
        for i in stride(from: 0, to: centers.count, by: 2) {
            let top = centers[i]
            let bottom = centers[i + 1]
            guard (5...36).contains(bottom - top) else { return nil }
            let staff = horizontal.filter { abs($0.y - top) < 0.08 }
            guard let first = staff.map({ min($0.a.x, $0.b.x) }).min(),
                let last = staff.map({ max($0.a.x, $0.b.x) }).max(), last - first > 7
            else { return nil }
            var edges = [first, last]
            // A short line superimposed on an uninterrupted staff can be a
            // hairpin. Accept internal staff-segment boundaries only at a
            // seam between two actual segments, never either end of that line.
            if staff.count > 1 && !staff.contains(where: { $0.dx >= last - first - 0.1 }) {
                let starts = staff.map { min($0.a.x, $0.b.x) }
                for line in staff {
                    let x = max(line.a.x, line.b.x)
                    if starts.contains(where: { abs($0 - x) < 0.4 }) { edges.append(x) }
                }
            }
            for line in vertical where abs(line.top - (top - 2)) < 0.2 && line.bottom > bottom - 2.3 {
                edges.append(line.x)
            }
            let rules = bars.filter { r in
                let ys = r.map(\.y)
                let xs = r.map(\.x)
                return xs.max()! - xs.min()! < 0.7 && abs(ys.max()! - ys.min()! - 4) < 0.14
            }
            for r in rules where abs(r.map(\.y).min()! - (top - 2)) < 0.09 {
                let x = r.map(\.x).min()!
                if rules.contains(where: {
                    abs($0.map(\.x).min()! - x) < 0.15 && abs($0.map(\.y).min()! - (bottom - 2)) < 0.09
                }) {
                    edges.append(x + 0.09)
                }
            }
            var limits = [Double]()
            for x in edges.sorted() where x >= first && x <= last {
                if let previous = limits.last, x - previous < 2.2 {
                    if x == last { limits[limits.count - 1] = x }
                    continue
                }
                limits.append(x)
            }
            guard limits.count >= 2, limits.count <= 64 else { return nil }
            // Repeat strokes, courtesy key changes and double barlines can have
            // their own drawing segments. They are not additional silent bars.
            var used = [Double(first)]
            for (start, finish) in zip(limits, limits.dropFirst()) {
                // A whole bar can be written on high and low ledger lines.
                // Its staff assignment, not a vertical cutoff, decides ownership.
                if marks.contains(where: { g in
                    guard g.x >= start - 0.02 && g.x < finish - 0.02 else { return false }
                    if g.isHead { return g.staff == i || g.staff == i + 1 }
                    return g.isRest && g.y >= top - 5.6 && g.y <= bottom + 5.6
                }) {
                    used.append(finish)
                }
            }
            guard used.count >= 2 else { return nil }
            used[used.count - 1] = last
            limits = used
            let lo = i > 0 ? (centers[i - 1] + top) * 0.5 : max(0, top - 10.0)
            let hi = i + 2 < centers.count ? (centers[i + 2] + bottom) * 0.5 : min(height, bottom + 10.0)
            found.append(.init(id: i, top: top, bottom: bottom, edge: limits, lo: lo, hi: hi))
        }
        for i in found.indices {
            var lo = found[i].lo
            var hi = found[i].hi
            let id = found[i].id
            for g in marks where g.staff == id || g.staff == id + 1 {
                lo = min(lo, g.y - 2.65)
                hi = max(hi, g.y + 2.65)
            }
            // Sharing some white space between two visual strips is fine.
            // Event membership above was resolved independently of cropping.
            found[i].cropTop = max(0, lo)
            found[i].cropBottom = min(height, hi)
        }
        systems = found
    }
    private static func assign(_ marks: inout [PrintGlyph], centers: [Double], stems: [PrintLine]) {
        let heads = marks.indices.filter { marks[$0].isHead }
        let columns = Dictionary(grouping: heads, by: { Int(marks[$0].x) })
        let shafts = Dictionary(grouping: stems, by: { Int($0.x) })
        func nearby<T>(_ buckets: [Int: [T]], _ x: Double, _ before: Int, _ after: Int) -> [T] {
            ((Int(x) - before)...(Int(x) + after)).flatMap { buckets[$0] ?? [] }
        }
        for index in heads {
            let g = marks[index]
            let near = centers.indices.min { abs(centers[$0] - g.y) < abs(centers[$1] - g.y) }!
            if abs(centers[near] - g.y) < 2.45 {
                marks[index].staff = near
                continue
            }
            let scale = g.size / 4
            var ys = [g.y]
            // A shared stem is stronger evidence than a virtual boundary
            // halfway between two staves. Whole notes have no stem.
            let stemsHere = nearby(shafts, g.x, 1, 2)
                .filter { s in
                    let dx = s.x - g.x
                    return g.code != 0xe0a2 && min(abs(dx - 1.23 * scale), abs(dx - 0.07 * scale)) < 0.21
                        && g.y >= s.top - 0.28 && g.y <= s.bottom + 0.28
                }
            for peer in nearby(columns, g.x, 1, 1) where peer != index {
                let h = marks[peer]
                if abs(h.x - g.x) > 0.14 || h.code != g.code || abs(h.size - g.size) > 0.12 { continue }
                if stemsHere.contains(where: { s in h.y >= s.top - 0.28 && h.y <= s.bottom + 0.28 })
                    || (g.code == 0xe0a2 && abs(h.y - g.y) <= 3.55)
                {
                    ys.append(h.y)
                }
            }
            let center = median(ys)
            func cost(_ j: Int) -> Double {
                let distance = abs(centers[j] - g.y)
                if distance > 11 { return 100 + distance }
                let half = 2 * distance
                // A true pitch lies on a line or in a space, even on a
                // ledger line. Ignore typical sub-pixel print rounding.
                let error = max(0, abs(half - half.rounded()) - 0.024)
                return abs(center - centers[j]) + min(8.0, 40 * error)
            }
            marks[index].staff = centers.indices.min { cost($0) < cost($1) }
        }
        let rests = Dictionary(grouping: marks.filter(\.isRest), by: { Int($0.x) })
        // Allocate each articulation once across potentially overlapping
        // systems. The crop itself is purely visual and can be more generous.
        for i in marks.indices {
            let g = marks[i]
            guard (0xe4a0...0xe4c9).contains(g.code) || (0xe566...0xe56f).contains(g.code) || g.code == 0xeaa9 else {
                continue
            }
            let broad = (0xe4c0...0xe4c9).contains(g.code) || g.code == 0xe566
            let x = g.x + (broad ? 0.56 : g.code == 0xeaa9 ? 1.16 : 0.2)
            var distance = Double.infinity
            var owner: Int?
            for j in nearby(columns, x, 4, 3) {
                let n = marks[j]
                if n.size < 3.3 || abs(n.center - x) > (broad ? 2.0 : 1.03) { continue }
                let cost = abs(n.center - x) * 3.2 + abs(n.y - g.y)
                if cost < distance {
                    distance = cost
                    owner = n.staff
                }
            }
            if (0xe4c0...0xe4c9).contains(g.code) {
                // Holds have an endpoint even in a completely silent staff.
                // Don't prefer a simultaneous note on the opposite hand.
                for rest in nearby(rests, x, 3, 2) where abs(rest.center - g.x - 1.1) < 1.45 {
                    let dy = (rest.y - g.y) * (g.code % 2 == 0 ? 1 : -1)
                    let cost = abs(rest.center - g.x - 1.1) * 3.2 + abs(dy)
                    if dy > 0 && cost < distance {
                        owner = centers.indices.min { abs(centers[$0] - rest.y) < abs(centers[$1] - rest.y) }
                        distance = cost
                    }
                }
            }
            if distance < 8.4 { marks[i].staff = owner }
        }
        // An accidental on a ledger line belongs to the following head,
        // even when it lies closer to a neighbouring staff.
        for i in marks.indices where marks[i].alteration != nil {
            let g = marks[i]
            let peer = nearby(columns, g.x, 0, 4)
                .first { j in
                    let h = marks[j]
                    return h.x > g.x && h.x - g.x < 3.1 && abs(h.y - g.y) < 0.12
                }
            if let peer { marks[i].staff = marks[peer].staff }
        }
    }
    func signature() -> (Int, Int)? {
        guard let system = systems.first else { return nil }
        let line = marks.filter { abs($0.y - system.top) < 1.82 }
        if line.contains(where: { $0.code == 0xe08a }) { return (4, 4) }
        if line.contains(where: { $0.code == 0xe08b }) { return (2, 2) }
        let nums = line.filter { (0xe080...0xe089).contains($0.code) }
        func num(_ high: Bool) -> Int {
            nums.filter { ($0.y < system.top) == high }.prefix(2).reduce(0) { $0 * 10 + ($1.code - 0xe080) }
        }
        let a = num(true)
        let b = num(false)
        return (1...16).contains(a) && [1, 2, 4, 8, 16].contains(b) ? (a, b) : nil
    }
}
struct PrintedEvent {
    var x: Double
    var y: Double
    var glyphs: [PrintGlyph]
    var duration: Double
    var stem: PrintLine?
    var stemUp: Bool
    var flags: Int
    var small: Bool
    var rest: Bool
    var beat: Double = 0
    var voice: Int = 1
    var noteIndices = [Int]()
    var dot = false
    var restIndex: Int?
    var hand: Hand
    var rhythm: Rhythm?
    var printedOn: Hand?
    var end: Double { beat + duration }
}
struct InkStaff {
    let row: PrintedSystem
    let hand: Hand
    let glyphs: [PrintGlyph]
    let stems: [PrintLine]
    let rules: [PrintLine]
    let beams: [InkBeam]
    let mid: Double
    let clefs: [PrintGlyph]
    let marks: [PrintGlyph]

    init(_ page: PrintedGeometry, _ row: PrintedSystem, _ hand: Hand) {
        self.row = row
        self.hand = hand
        let center = row.middle(hand)
        mid = center
        let other = hand == .right ? row.bottom : row.top
        let symbols = page.marks.filter { m in
            guard m.x >= row.left - 0.2, m.x < row.right + 0.25 else { return false }
            if let staff = m.staff { return staff == row.id || staff == row.id + 1 }
            if m.code == 0xe1e7 { return m.y >= row.cropTop && m.y < row.cropBottom }
            return m.y >= row.lo && m.y < row.hi
        }
        marks = symbols
        stems = page.stems.filter { $0.y >= row.lo - 2.8 && $0.y < row.hi + 2.8 }
        rules = page.strokes.filter { $0.y >= row.lo && $0.y <= row.hi && $0.dx > 0.65 && $0.width < 0.2 }
        beams = page.beams.filter { ($0.y0 + $0.y1) / 2 >= row.lo - 2.8 && ($0.y0 + $0.y1) / 2 < row.hi + 2.8 }
        glyphs = symbols.filter { g in
            if let assigned = g.staff { return assigned == row.id + (hand == .right ? 0 : 1) }
            let here = abs(g.y - center)
            let there = abs(g.y - other)
            return here < there || (here == there && hand == .right)
        }
        clefs = glyphs.filter { $0.clef != nil && abs($0.y - center) < 1.8 }
    }
    func clef(_ x: Double) -> StaffClef { clefs.last(where: { $0.x < x + 0.1 })?.clef ?? .standard(hand) }
    func getStem(_ g: PrintGlyph) -> (PrintLine?, Bool) {
        if g.code == 0xe0a2 || g.isRest { return (nil, false) }
        let scale = g.size / 4
        var cost = 0.63 * scale
        var winner: PrintLine?
        var direction = false
        for s in stems {
            if s.x < g.x - 0.24 || s.x > g.x + 1.58 * scale { continue }
            for up in [true, false] {
                let dx = abs(s.x - g.x - (up ? 1.23 : 0.07) * scale)
                if dx > 0.25 * scale { continue }
                let dy = up ? g.y - s.bottom : s.top - g.y
                let bad = dx * 1.4 + abs(dy - 0.2 * scale)
                if bad < cost {
                    cost = bad
                    winner = s
                    direction = up
                }
            }
        }
        return (winner, direction)
    }
    func flags(_ line: PrintLine?, _ up: Bool, _ small: Bool) -> Int {
        guard let line else { return 0 }
        let x = line.x
        let y = up ? line.top : line.bottom
        let scale = small ? 0.7 : 1.0
        var depths = [Double]()
        for q in beams where x > q.x0 - 0.16 && x < q.x1 + 0.16 {
            let inset = (q.at(x) - y) * (up ? 1 : -1) / scale
            if inset > -0.47 && inset < 3.0 { depths.append(inset) }
        }
        let sorted = depths.sorted()
        var count = 0
        for v in sorted where abs(v - Double(count) * 0.75) < 0.41 { count += 1 }
        if count > 0 { return count }
        for f in marks where (0xe240...0xe249).contains(f.code) && abs(f.x - x) < 0.26 && abs(f.y - y) < 0.59 {
            return 1 + (f.code - 0xe240) / 2
        }
        return 0
    }
    func events(_ a: Double, _ b: Double) -> [PrintedEvent] {
        let relevant = glyphs.filter { $0.x >= a - 0.02 && $0.x < b - 0.02 }
        var groups = [PrintedEvent]()
        for g in relevant where g.isRest || g.isHead {
            let small = g.size < 3.3
            let (line, up) = getStem(g)
            if !g.isRest,
                let idx = groups.lastIndex(where: { v in
                    guard !v.rest && v.small == small else { return false }
                    if v.glyphs.contains(where: { abs($0.x - g.x) < 0.21 }) {
                        if v.glyphs[0].code != g.code { return false }
                        if let previous = v.stem, let line, abs(previous.x - line.x) > 0.3 && v.stemUp != up {
                            return false
                        }
                        return true
                    }
                    // Adjacent stemless whole notes in a chord are offset by
                    // exactly one head width. No common stem can identify them.
                    if g.code == 0xe0a2, v.glyphs[0].code == g.code,
                        abs(g.x - v.glyphs[0].x - g.size * 0.43) < 0.15,
                        v.glyphs.contains(where: { abs(abs($0.y - g.y) - 0.5) < 0.06 })
                    {
                        return true
                    }
                    guard let other = v.stem ?? line, abs(v.glyphs[0].x - g.x) < 1.42 else { return false }
                    let peer = v.stem == nil ? v.glyphs[0] : g
                    return abs(other.x - peer.x - 0.63) < 0.71 && peer.y >= other.top - 0.41
                        && peer.y <= other.bottom + 0.41
                        && v.glyphs.contains(where: { abs($0.y - g.y) < 0.55 })
                        && (v.stem == nil || line == nil || abs(line!.x - v.stem!.x) < 0.04)
                })
            {
                groups[idx].glyphs.append(g)
                if groups[idx].stem == nil, let line {
                    groups[idx].stem = line
                    groups[idx].stemUp = up
                    groups[idx].x = g.center
                    groups[idx].y = g.y
                }
                continue
            }
            let duration =
                g.isRest ? 4 / pow(2, Double(g.code - 0xe4e3)) : g.code == 0xe0a2 ? 4.0 : g.code == 0xe0a3 ? 2.0 : 1.0
            groups.append(
                PrintedEvent(
                    x: g.center, y: g.y, glyphs: [g], duration: duration, stem: line, stemUp: up, flags: 0,
                    small: small, rest: g.isRest, hand: hand))
        }
        // In seconds one notehead is displaced to the other side of
        // the common stem. It can be emitted before the stem-bearing head.
        if groups.count > 1 {
            for i in (1..<groups.count).reversed() {
                let a = groups[i - 1]
                let b = groups[i]
                guard !a.rest, !b.rest, a.small == b.small, (a.stem == nil) != (b.stem == nil),
                    let shaft = a.stem ?? b.stem, abs(a.x - b.x) < 1.42,
                    a.glyphs[0].code == b.glyphs[0].code,
                    a.glyphs.contains(where: { g in b.glyphs.contains(where: { abs(abs(g.y - $0.y) - 0.5) < 0.05 }) }
                    ),
                    abs((a.x + b.x) / 2 - shaft.x) < 0.18
                else { continue }
                let owner = a.stem == nil ? b : a
                groups[i - 1] = owner
                groups[i - 1].glyphs = a.glyphs + b.glyphs
                groups.remove(at: i)
            }
        }
        for i in groups.indices {
            let event = groups[i]
            if !event.rest && event.duration == 1 {
                let f = flags(event.stem, event.stemUp, event.small)
                groups[i].flags = f
                groups[i].duration = pow(0.5, Double(f))
            }
            let next = groups.dropFirst(i + 1).first(where: { $0.x > event.x + 0.5 })?.glyphs[0].x ?? b
            let dots = marks.filter { dot in
                dot.code == 0xe1e7 && dot.x < next
                    && event.glyphs.contains(where: {
                        let delta = dot.x - $0.x
                        return delta > 0.74 && delta < 3.45 && abs(dot.y - $0.y) < 0.62
                    })
            }
            // Count columns, not glyphs: each pitch of a dotted chord may
            // have its own mark in the same column.
            if let first = dots.first, event.glyphs.contains(where: { first.x - $0.x < 2.55 }) {
                var count = 1
                var last = first.x
                for g in dots where g.x - last > 0.29 && g.x - last < 0.95 && count < 3 {
                    count += 1
                    last = g.x
                }
                groups[i].duration *= 2 - pow(0.5, Double(count))
                groups[i].dot = true
            }
        }
        return groups
    }
}

/// Octave signs use a printed number plus a dashed rule. In particular,
/// the bare "8" does not, on its own, specify which octave the player hears.
struct PrintedOctave {
    let staff: Int
    let left: Double
    let right: Double?
    let semitones: Int
}
extension PrintedGeometry {
    func octaves() -> [PrintedOctave] {
        let signs = marks.filter { (0xe510...0xe519).contains($0.code) || $0.code == 0xe51c }
        var shifts = [PrintedOctave]()
        for g in signs.prefix(256) {
            let rules = strokes.filter { v in
                v.dy < 0.045 && v.dx > 0.32 && abs(v.y - g.y) < 2.8 && min(v.a.x, v.b.x) > g.x + 0.38
                    && min(v.a.x, v.b.x) < g.x + 5 && v.width < 0.18
            }
            let first = rules.min { min($0.a.x, $0.b.x) < min($1.a.x, $1.b.x) }
            let up: Bool
            switch g.code {
            case 0xe512, 0xe513, 0xe516, 0xe517, 0xe519, 0xe51c: up = false
            case 0xe511, 0xe515, 0xe518: up = true
            default: up = (first?.y ?? (g.y - 1)) < g.y
            }
            let choices = systems.flatMap { [($0.id, $0.top), ($0.id + 1, $0.bottom)] }
            guard
                let staff = choices.filter({ up ? $0.1 > g.y : $0.1 < g.y })
                    .min(by: { abs($0.1 - g.y) < abs($1.1 - g.y) }),
                abs(staff.1 - g.y) < 17
            else { continue }
            let octaves = g.code == 0xe51c || g.code < 0xe514 ? 1 : g.code < 0xe518 ? 2 : 3
            var stop: Double?
            if let first {
                let y = first.y
                let hooks = strokes.filter { v in
                    v.dx < 0.15 && v.dy > 0.43 && v.dy < 4.0 && v.x > g.x + 1
                        && abs((up ? v.top : v.bottom) - y) < 0.16
                }
                stop = hooks.map(\.x).min()
            }
            shifts.append(.init(staff: staff.0, left: g.x, right: stop, semitones: (up ? 12 : -12) * octaves))
        }
        return shifts
    }
}
