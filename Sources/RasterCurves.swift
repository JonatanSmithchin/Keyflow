import CoreGraphics
import Foundation

/// Local ink evidence for short ties. Pixel coordinates refer to the original
/// image, not to the enlarged/contrasted copies passed to the batch reader.
struct RasterCurves {
    let width, height: Int
    let image: CGImage
    private let storage: CFData
    private let baseline: [Int]
    init?(_ source: CGImage) {
        let w = source.width
        let h = source.height
        guard w >= 160, h >= 160, w <= 4300, h <= 4300,
            let c = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        c.setFillColor(gray: 1, alpha: 1)
        c.fill(.init(x: 0, y: 0, width: w, height: h))
        c.draw(source, in: .init(x: 0, y: 0, width: w, height: h))
        guard let g = c.makeImage(), let data = g.dataProvider?.data, let raw = CFDataGetBytePtr(data),
            CFDataGetLength(data) >= w * h
        else { return nil }
        self.image = g
        storage = data
        width = w
        height = h
        var light = [Int]()
        let cols = Array(stride(from: w / 8, to: w * 7 / 8, by: max(1, w / 144)))
        for y in 0..<h {
            let samples = cols.map { raw[y * w + $0] }.sorted()
            light.append(Int(samples[samples.count * 85 / 100]))
        }
        baseline = light
    }

    /// Require an arc darker than the staff and both sides of the arch.
    /// A straight ledger line or beam fails even when its midpoint matches.
    func tie(_ x0: Double, _ x1: Double, y: Double, space: Double) -> Bool {
        guard (1.55...7.0).contains((x1 - x0) / space) else { return false }
        return arch(x0, x1, y: y, space: space, bases: [0.54, 0.68, 0.83], heights: [0.43, 0.59, 0.72]) != nil
    }
    /// The ends of a long bow have to clear the dot and the broad open
    /// notehead. Return the trace height so two pitches can't borrow the
    /// same bit of ink when a whole chord is tied.
    func sustained(_ x0: Double, _ x1: Double, y: Double, space: Double) -> Double? {
        guard (6.0...22.0).contains((x1 - x0) / space) else { return nil }
        for left in [1.25, 1.9, 0.86] {
            if let height = arch(
                x0 + left * space, x1 - 1.16 * space, y: y, space: space,
                bases: [0.25, 0.4, 0.55, 0.7], heights: [0.7, 0.85, 1.0, 1.15])
            {
                return height
            }
        }
        return nil
    }
    func displacedTie(_ x0: Double, _ x1: Double, y: Double, space: Double) -> Bool {
        guard (3.4...8.0).contains((x1 - x0) / space) else { return false }
        for left in [0.5, 0.75, 0.25] {
            for right in [1.3, 1.1, 0.88] {
                if let v = arch(
                    x0 + left * space, x1 - right * space, y: y, space: space,
                    bases: [0.25, 0.35, 0.45], heights: [0.38, 0.5, 0.62]), v < y
                {
                    return true
                }
            }
        }
        return false
    }
    private func arch(_ x0: Double, _ x1: Double, y: Double, space: Double, bases: [Double], heights: [Double])
        -> Double?
    {
        let length = x1 - x0
        guard (7...42).contains(space), (1.55...21.0).contains(length / space), x0 > 0, x1 < Double(width),
            y > 2.2 * space, y < Double(height) - 2.2 * space, let raw = CFDataGetBytePtr(storage)
        else { return nil }
        let start = Int((x0 + length * 0.1 - 0.5).rounded(.up))
        let stop = Int((x1 - length * 0.1 - 0.5).rounded(.down))
        let count = stop - start + 1
        guard count >= 9 else { return nil }
        func ink(_ x: Int, _ y: Double) -> Double {
            let i = Int(y)
            return Double(max(0, baseline[i] - Int(raw[i * width + x]))) / 255
        }
        for dir in [-1.0, 1.0] {
            // A horizontal beam provides almost uniform ink on one row.
            let straight = (Int(0.54 * space)...Int(1.65 * space))
                .contains { offset in
                    var darkness = 0.0
                    for x in start...stop { darkness += ink(x, y + Double(offset) * dir) }
                    return darkness > Double(count) * 0.86
                }
            if straight { continue }
            for base in bases {
                for bulge in heights {
                    var score = 0.0
                    var left = 0.0
                    var right = 0.0
                    var mid = 0.0
                    var solid = 0
                    for x in start...stop {
                        let t = (Double(x) + 0.5 - x0) / length
                        let v = y + dir * space * (base + bulge * 4 * t * (1 - t))
                        let center = max(ink(x, v), ink(x, v - 0.065 * space), ink(x, v + 0.065 * space))
                        let surround = (ink(x, v + space * 0.31) + ink(x, v - space * 0.31)) * 0.5
                        let diff = center - surround
                        score += diff
                        if t < 0.32 { left += diff }
                        if t > 0.68 { right += diff }
                        if abs(t - 0.5) < 0.12 { mid += diff }
                        if center > 0.46 { solid += 1 }
                    }
                    let n = Double(count)
                    if score / n > 0.60 && min(left, right) / n > 0.087 && mid / n > 0.17 && Double(solid) / n > 0.62
                    {
                        return y + dir * (base + bulge) * space
                    }
                }
            }
        }
        return nil
    }
    /// Check both flag strokes independently of the engine's guess.
    /// Look for two tapered lobes separated by paper. A staff line, a
    /// single flag and parallel beams cannot supply that moving gap.
    func doubleFlag(x: Double, y: Double, space s: Double) -> Bool {
        guard (8...42).contains(s), x > 2 * s, x < Double(width) - 2.4 * s, y > 5.5 * s, y < Double(height) - 5.5 * s,
            let raw = CFDataGetBytePtr(storage)
        else { return false }
        func ink(_ i: Int, _ j: Int) -> Int { max(0, baseline[j] - Int(raw[j * width + i])) }
        for direction in [-1.0, 1] {
            let center = Int(x - 0.56 * direction * s)
            let tolerance = max(1, Int(s * 0.18))
            for stem in (center - tolerance)...(center + tolerance) {
                let count = Int(2.65 * s)
                let vertical = (0..<count).filter { ink(stem, Int(y + direction * (0.3 * s + Double($0)))) > 82 }
                guard vertical.count * 100 > count * 64 else { continue }
                var pair = 0
                var shifts = [Double]()
                for k in Int(1.05 * s)...Int(2.65 * s) {
                    let row = Int(y + direction * Double(k))
                    guard baseline[row] > 200 else { continue }
                    let first = stem + max(2, Int(0.19 * s))
                    let stop = stem + Int(1.13 * s)
                    guard let inner = (first...stop).first(where: { ink($0, row) > 115 }),
                        let outer = (first...stop).last(where: { ink($0, row) > 115 }),
                        outer - inner >= max(3, Int(0.38 * s)), outer >= stem + Int(0.66 * s),
                        ((inner + 1)..<outer).contains(where: { ink($0, row) < 60 })
                    else { continue }
                    pair += 1
                    shifts.append(Double(inner - stem))
                }
                guard let minX = shifts.min(), let maxX = shifts.max(), maxX - minX > s * 0.15,
                    Double(pair) >= 0.38 * s
                else { continue }
                return true
            }
        }
        return false
    }
    /// A half rest outside the staff is a short rectangular block sitting
    /// ON a longer ledger line. A whole rest hangs underneath it.
    func halfRest(x: Double, base: Double, space s: Double) -> Bool {
        guard (7...42).contains(s), x > 1.5 * s, x < Double(width) - 1.5 * s, base > s, base < Double(height) - s,
            let raw = CFDataGetBytePtr(storage)
        else { return false }
        func probe(_ a: Double, _ b: Double) -> Bool {
            let i = Int(x + s * a)
            let j = Int(base + s * b)
            return raw[j * width + i] < 161
        }
        for ox in [0.0, -0.09, 0.09] {
            for oy in [0.0, -0.08, 0.08, -0.16, 0.16] {
                func ink(_ i: Double, _ j: Double) -> Bool { probe(i + ox, j + oy) }
                guard [-0.83, -0.7, -0.46, 0, 0.46, 0.7, 0.83].allSatisfy({ ink($0, 0) }) else { continue }
                let inside = [-0.46, -0.23, 0, 0.23, 0.46]
                guard inside.allSatisfy({ ink($0, -0.19) && ink($0, -0.34) }),
                    inside.allSatisfy({ !ink($0, -0.68) && !ink($0, 0.26) }),
                    [-1.18, 1.18].allSatisfy({ !ink($0, 0) }),
                    [-0.8, 0.8].allSatisfy({ !ink($0, -0.27) })
                else { continue }
                return true
            }
        }
        return false
    }

    /// Before clipping a scan at the barline, look for independent
    /// evidence of a missed second flag or of a tie mistaken for a rest.
    /// A short bar, competing voice or real rest blocks the correction.
    func confirmDurations(_ l: inout Lesson, grid: RasterScale, samples: [Int: ScanInk.Measure]) {
        guard let rows = l.systems, rows.count == grid.rows.count,
            !OpticalAudit(pages: [1: grid], range: 1...1).test(l).conflict
        else { return }
        let w = Double(width)
        let h = Double(height)
        let unit = Double(l.denominator) / 4
        let data = ScoreAudit.bars(l)
        var notes = l.parts
        var flags = 0
        var ghosts = Set<RestMark>()
        var repairs = Set<Int>()
        for (line, band) in zip(rows, grid.rows) where band.count == 2 && line.opticalStaves == 2 {
            let s = band.spacing * h
            for m in line.measures {
                let bar = m.bar
                let start = Double((bar - 1) * l.meter)
                let end = start + Double(l.meter)
                guard let part = data[bar], part.notes.count == m.opticalHeads, l.reviewReasons?[bar] == nil,
                    !(l.shortBars ?? []).contains(where: { $0.bar == bar })
                else { continue }
                let spill = part.notes.filter { $0.beat + $0.length > end + 0.001 }
                let over = part.rests.filter { $0.beat + $0.length > end + 0.001 }
                guard spill.count + over.count == 1 else { continue }
                func x(_ n: StaffNote) -> Double? {
                    m.slots.first(where: { abs($0.beat + start - n.beat) < 0.001 }).map { $0.x * w }
                }
                func y(_ n: StaffNote) -> Double {
                    let mid = n.hand == .right ? line.staffTop * h + 2 * s : line.staffBottom * h - 2 * s
                    return mid - Double(n.position - l.clef(for: n.hand, at: n.beat).middle) * s / 2
                }
                func complete(_ part: ScoreAudit.Bar) -> Bool {
                    [Hand.left, .right].allSatisfy { part.issue($0, from: start, to: end) == nil }
                }
                if let last = spill.first, last.length == unit / 2 || last.length == unit,
                    abs(last.beat + unit / 4 - end) < 0.001,
                    last.graces.isEmpty, !last.tieOut, !last.tieIn,
                    let left = x(last), let i = notes.firstIndex(of: last),
                    part.notes.filter({ $0.hand == last.hand && $0.beat >= last.beat }).count == 1,
                    part.rests.contains(where: {
                        $0.hand == last.hand && $0.length == 0.75 * unit
                            && abs($0.beat + $0.length - last.beat) < 0.001
                    }),
                    doubleFlag(x: left, y: y(last), space: s)
                {
                    var fixed = part
                    var clipped = last
                    clipped.key = Target(last.pitch, last.finger, unit / 4)
                    fixed.notes = fixed.notes.map { $0 == last ? clipped : $0 }
                    guard complete(fixed) else { continue }
                    notes[i] = clipped
                    flags += 1
                    repairs.insert(bar)
                } else if let rest = over.first, rest.length == unit * 2, rest.beat == end - unit,
                    rest.hand == .right, let marks = samples[bar]?.upperRests, marks.count == 1,
                    let center = marks.first,
                    let now = part.notes.first(where: {
                        $0.hand == rest.hand && $0.beat == rest.beat && $0.voice != rest.voice
                    })
                {
                    let voice = part.notes.filter { $0.hand == now.hand }
                    guard let index = voice.firstIndex(of: now), index > 0,
                        zip(voice, voice.dropFirst()).allSatisfy({ abs($0.beat + $0.length - $1.beat) < 0.001 })
                    else { continue }
                    let prev = voice[index - 1]
                    guard prev.pitch == now.pitch, prev.position == now.position, !prev.signs.contains(.staccato),
                        !now.signs.contains(.staccato), let x0 = x(prev), let x1 = x(now),
                        center.x * w > x0, center.x * w < x1, abs(center.y * h - line.staffTop * h) < s * 0.65,
                        let trace = arch(
                            x0, x1, y: y(now), space: s, bases: [0.54, 0.68, 0.83], heights: [0.43, 0.59, 0.72]),
                        abs(trace - center.y * h) < 0.48 * s, trace < y(now),
                        !solidHalf(at: center, space: s)
                    else { continue }
                    var fixed = part
                    fixed.rests.removeAll { $0 == rest }
                    guard complete(fixed) else { continue }
                    ghosts.insert(rest)
                    repairs.insert(bar)
                }
            }
        }
        guard !repairs.isEmpty else { return }
        l.engraved = notes
        l.restMarks.removeAll { ghosts.contains($0) }
        l.checkBars.removeAll { repairs.contains($0) }
        if flags > 0 { l.warnings.append("原图确认 \(flags) 处双符尾，已按十六分音符计时。") }
        if !ghosts.isEmpty { l.warnings.append("已核对 \(ghosts.count) 处延音线，排除重叠的误识别休止。") }
    }
    private func solidHalf(at p: CGPoint, space s: Double) -> Bool {
        let x = p.x * Double(width)
        let y = p.y * Double(height)
        guard (8...42).contains(s), x > s, x < Double(width) - s, y > s, y < Double(height) - s,
            let raw = CFDataGetBytePtr(storage)
        else { return true }
        for shift in [-0.1, 0, 0.1] {
            var black = 0
            for a in -4...4 {
                for b in -1...1 {
                    let k = Int(y + s * (Double(b) / 8 + shift)) * width + Int(x + s * Double(a) / 10)
                    if raw[k] < 67 { black += 1 }
                }
            }
            if black >= 23 { return true }
        }
        return false
    }
    /// A tie split at a system edge needs a trace on BOTH rows, on the
    /// same side of the same printed note, and no competing voice.
    func joinRows(_ l: Lesson, notes: inout [StaffNote], grid: RasterScale) -> Int {
        guard let lines = l.systems, lines.count == grid.rows.count, lines.count > 1 else { return 0 }
        var count = 0
        let h = Double(height)
        let w = Double(width)
        let indices = Dictionary(grouping: notes.indices, by: { 1 + Int(notes[$0].beat) / l.meter })
        for r in 1..<lines.count {
            let a = lines[r - 1]
            let b = lines[r]
            let before = grid.rows[r - 1]
            let after = grid.rows[r]
            guard let m = a.measures.last, let n = b.measures.first, n.bar == m.bar + 1,
                before.count == 2, after.count == 2, n.startsRepeat != true,
                let first = indices[m.bar], let next = indices[n.bar]
            else { continue }
            let t = Double(m.bar * l.meter)
            for hand in [Hand.left, .right] {
                let from = first.filter {
                    notes[$0].hand == hand && abs(notes[$0].beat + notes[$0].length - t) < 0.001
                }
                let to = next.filter { notes[$0].hand == hand && abs(notes[$0].beat - t) < 0.001 }
                guard from.count == 1, to.count == 1, let i = from.first, let j = to.first else { continue }
                let x = notes[i]
                let y = notes[j]
                guard x.pitch == y.pitch, x.position == y.position, !x.tieOut, !y.tieIn, x.slurs.isEmpty,
                    y.slurs.isEmpty,
                    x.graces.isEmpty, y.graces.isEmpty, !x.signs.contains(.staccato), !y.signs.contains(.staccato),
                    !first.contains(where: { notes[$0].hand == hand && notes[$0].beat > x.beat }),
                    let left = m.slots.first(where: { abs($0.beat + (t - Double(l.meter)) - x.beat) < 0.001 }),
                    let right = n.slots.first(where: { abs($0.beat) < 0.001 })
                else { continue }
                let s0 = before.spacing * h
                let s1 = after.spacing * h
                let start = left.x * w
                let finish = right.x * w
                let length = (m.right * w - start) / s0
                guard (1.6...6.5).contains(length), (right.x - n.left) * w > 2.5 * s1 else { continue }
                func level(_ line: SourceLine, _ note: StaffNote, _ s: Double) -> Double {
                    let mid = hand == .right ? line.staffTop * h + 2 * s : line.staffBottom * h - 2 * s
                    return mid - Double(note.position - l.clef(for: hand, at: note.beat).middle) * s / 2
                }
                let z0 = level(a, x, s0)
                let z1 = level(b, y, s1)
                func arc(_ p: Double, _ q: Double, _ z: Double, _ s: Double) -> Bool? {
                    arch(p, q, y: z, space: s, bases: [0.54, 0.68, 0.83], heights: [0.43, 0.59, 0.72]).map { $0 < z }
                }
                guard let side = [0.0, 0.15, 0.32].compactMap({ arc(start, m.right * w - $0 * s0, z0, s0) }).first
                else { continue }
                let inward = [1.7, 1.95, 2.25, 2.6, 3.0].filter { arc(finish - $0 * s1, finish, z1, s1) == side }
                if inward.count >= 2 {
                    notes[i].tieOut = true
                    notes[j].tieIn = true
                    count += 1
                }
            }
        }
        return count
    }
    /// A broken pair of short ties can be reported as a single long
    /// slur. Suppress that extra slur only for the exact two pairs and
    /// only with a vertical strip of clear paper between the two arcs.
    func separateBows(
        _ l: Lesson, _ indices: [Int], notes: inout [StaffNote], columns: [Double: Double],
        mid: Double, space s: Double
    ) -> Int {
        guard indices.count >= 4, (8...40).contains(s), let raw = CFDataGetBytePtr(storage) else { return 0 }
        var removed = 0
        for i in 0...(indices.count - 4) {
            guard notes[indices[i]].tieOut, notes[indices[i + 1]].tieIn,
                !notes[indices[i]].slurs.isEmpty || !notes[indices[i + 1]].slurs.isEmpty,
                let j = (i + 2...min(i + 5, indices.count - 2))
                    .first(where: {
                        notes[indices[$0]].tieOut && notes[indices[$0 + 1]].tieIn
                    })
            else { continue }
            let segment = indices[i...j + 1].map { notes[$0] }
            let roots = [indices[i], indices[i + 1], indices[j], indices[j + 1]]
            let group = roots.map { notes[$0] }
            guard group[0].pitch == group[1].pitch, group[2].pitch == group[3].pitch,
                group[0].pitch != group[2].pitch,
                zip(segment, segment.dropFirst()).allSatisfy({ abs($0.beat + $0.length - $1.beat) < 0.001 }),
                let begin = group.prefix(2).firstIndex(where: { !$0.slurs.isEmpty }),
                let end = group.suffix(2).firstIndex(where: { !$0.slurs.isEmpty }),
                segment.flatMap(\.slurs).count == 2,
                let a = group[begin].slurs.first, a.kind == .start, let above = a.above,
                let b = group[end].slurs.first, b.kind == .stop, a.number == b.number,
                let x0 = columns[group[0].beat], let x1 = columns[group[1].beat],
                let x2 = columns[group[2].beat], let x3 = columns[group[3].beat],
                x2 - x1 > 1.6 * s, x3 - x0 < 14 * s
            else { continue }
            func y(_ n: StaffNote) -> Double {
                mid - Double(n.position - l.clef(for: n.hand, at: n.beat).middle) * s / 2
            }
            let left = y(group[0])
            let right = y(group[2])
            func traces(_ start: Double, _ stop: Double, _ y: Double) -> Bool {
                guard
                    let v = arch(
                        start, stop, y: y, space: s, bases: [0.54, 0.68, 0.83], heights: [0.43, 0.59, 0.72])
                else { return false }
                return (v < y) == above
            }
            guard traces(x0, x1, left), traces(x2, x3, right) else { continue }
            let top = Int(min(left, right) - (above ? 5.5 : 0.6) * s)
            let bottom = Int(max(left, right) + (above ? 0.6 : 5.5) * s)
            guard top > 0, bottom < height else { continue }
            var gap = 0
            for x in Int(x1 + 0.5 * s)...Int(x2 - 0.5 * s) {
                if (top...bottom).contains(where: { baseline[$0] - Int(raw[$0 * width + x]) > 80 }) {
                    gap = 0
                } else {
                    gap += 1
                    if Double(gap) > 0.32 * s { break }
                }
            }
            guard Double(gap) > 0.32 * s else { continue }
            notes[roots[begin]].changeSymbols { $0.slurs = [] }
            notes[roots[end]].changeSymbols { $0.slurs = [] }
            removed += 1
        }
        return removed
    }
    func recover(_ l: inout Lesson, grid: RasterScale) {
        guard let systems = l.systems, systems.count == grid.rows.count,
            !OpticalAudit(pages: [1: grid], range: 1...1).test(l).conflict
        else { return }
        var notes = l.parts
        let byBar = Dictionary(grouping: notes.indices, by: { 1 + Int(notes[$0].beat) / l.meter })
        let bars = ScoreAudit.bars(l)
        var recovered = 0
        var separated = 0
        var silences = [RestMark]()
        for (line, row) in zip(systems, grid.rows) where row.count == 2 {
            let s = row.spacing * Double(height)
            var columns = [Double: Double]()
            for bar in line.measures {
                for slot in bar.slots {
                    let t = (Double((bar.bar - 1) * l.meter) + slot.beat).roundedToTick
                    columns[t] = slot.x * Double(width)
                }
            }
            let half = Double(l.denominator) / 2
            for bar in line.measures {
                let start = Double((bar.bar - 1) * l.meter)
                let end = Double(bar.bar * l.meter)
                let t = end - half
                guard t > start, let x = columns[t], let content = bars[bar.bar],
                    !((l.shortBars ?? []).contains(where: { $0.bar == bar.bar }))
                else { continue }
                for (hand, edge, side) in [(Hand.left, line.staffBottom, 1.0), (.right, line.staffTop, -1.0)] {
                    guard let v = content.unfinished(hand, from: start, until: t, barEnd: end),
                        !content.rests.contains(where: {
                            $0.hand == hand && ($0.voice == nil || $0.voice == v) && abs($0.beat - t) < 0.002
                        })
                    else { continue }
                    let center = edge * Double(height)
                    if (1...6).contains(where: { halfRest(x: x, base: center + s * Double($0) * side, space: s) }) {
                        silences.append(.init(beat: t, length: half, hand: hand, voice: v))
                    }
                }
            }
            let indices = line.measures.flatMap { byBar[$0.bar] ?? [] }
            for hand in [Hand.right, .left] {
                let mid =
                    hand == .right
                    ? line.staffTop * Double(height) + 2 * s : line.staffBottom * Double(height) - 2 * s
                let keys = indices.filter { notes[$0].hand == hand }
                let chords = Dictionary(grouping: keys, by: { notes[$0].beat })
                var soundingUntil = -1.0
                for (i, j) in zip(keys, keys.dropFirst()) {
                    let a = notes[i]
                    let b = notes[j]
                    defer { soundingUntil = max(soundingUntil, a.beat + a.length) }
                    guard a.pitch == b.pitch, a.position == b.position, !a.tieOut, !b.tieIn,
                        // Voice numbers in optical exports can change at a
                        // barline. Still reject polyphony on either endpoint.
                        soundingUntil <= a.beat + 0.001, abs(a.beat + a.length - b.beat) < 0.001,
                        chords[a.beat]?.count == 1, chords[b.beat]?.count == 1,
                        a.graces.isEmpty, b.graces.isEmpty, !a.signs.contains(.staccato),
                        !b.signs.contains(.staccato),
                        let left = columns[a.beat], let right = columns[b.beat]
                    else { continue }
                    let clef = l.clef(for: hand, at: a.beat)
                    guard clef == l.clef(for: hand, at: b.beat) else { continue }
                    let y = mid - s * Double(a.position - clef.middle) / 2
                    if tie(left, right, y: y, space: s) {
                        notes[i].tieOut = true
                        notes[j].tieIn = true
                        recovered += 1
                    }
                }
                separated += separateBows(l, keys, notes: &notes, columns: columns, mid: mid, space: s)
            }
        }
        if !silences.isEmpty {
            l.restMarks = (l.restMarks + silences).sorted { $0.beat < $1.beat }
            l.warnings.append("已按加线位置和独立声部时值补读 \(silences.count) 个二分休止符。")
        }
        if separated > 0 {
            l.engraved = notes
            l.warnings.append("已将误连的长弧线按原图分开，保留各自的同音延音线。")
        }
        recovered += joinRows(l, notes: &notes, grid: grid)
        if recovered > 0 {
            l.engraved = notes
            l.warnings.append("已根据原图的弧线补读 \(recovered) 条同音延音线。")
        }
    }
}
