import CoreGraphics
import Foundation

/// A dense chord of whole notes can be lost as one component. Check the
/// original pixels in a silent, rest-free staff, never a playing voice.
/// A candidate needs two aligned rings, a clear core, no stem and no stray
/// accidental. Never infer the missing pitches from the other hand.
enum HollowHeads {
    static func levels(
        _ image: CGImage, x: Double, mid: Double, space s: Double,
        limits: ClosedRange<Int>
    ) -> [Int] {
        guard image.bitsPerPixel == 8, image.bitsPerComponent == 8, s >= 9, s <= 52,
            x.isFinite, mid.isFinite, x > 2.1 * s, x < Double(image.width) - 2.1 * s,
            mid > 0, mid < Double(image.height), let data = image.dataProvider?.data,
            let bytes = CFDataGetBytePtr(data), image.bytesPerRow * image.height <= CFDataGetLength(data)
        else { return [] }
        let stride = image.bytesPerRow
        func dark(_ px: Double, _ py: Double) -> Bool {
            let i = Int(px.rounded())
            let j = Int(py.rounded())
            guard i >= 0 && i < image.width && j >= 0 && j < image.height else { return false }
            return bytes[j * stride + i] < 153
        }
        // Probe above and below the exact pitch. A horizontal ledger line
        // across a hole is expected, so it contributes to neither test.
        // The staff can drift a few pixels across the page. Find the
        // five local lines before testing chord positions against the grid.
        var shifts = [Double]()
        for n in -2...2 {
            let predicted = mid + Double(n) * s
            let from = Int((predicted - 0.34 * s).rounded(.up))
            let to = Int((predicted + 0.34 * s).rounded(.down))
            var candidates = [Double]()
            for row in from...to {
                var hits = 0
                for sample in -16...16 where dark(x + Double(sample) * s * 0.33, Double(row)) { hits += 1 }
                if hits > 17 { candidates.append(Double(row) - predicted) }
            }
            if !candidates.isEmpty { shifts.append(median(candidates)) }
        }
        let localMid = mid + (shifts.count >= 4 ? median(shifts) : 0)
        func ring(_ cx: Double, _ cy: Double, _ scale: Double) -> Bool {
            func ink(_ i: Double, _ j: Double) -> Bool { dark(cx + i * s * scale, cy + j * s) }
            for sign in [-1.0, 1.0] {
                guard !ink(0, 0.18 * sign), ink(-0.54, 0.17 * sign), ink(0.54, 0.17 * sign),
                    !ink(-0.94, 0.17 * sign), !ink(0.94, 0.17 * sign)
                else { return false }
            }
            var outline = 0
            var outside = 0
            var open = 0
            for i in [-1.0, 1.0] {
                for j in [-1.0, 1.0] {
                    for h in [0.13, 0.20, 0.27] {
                        if ink(0.59 * i, h * j) { outline += 1 }
                        if ink(0.65 * i, h * j) { outside += 1 }
                        if !ink(0.12 * i, h * j) { open += 1 }
                    }
                }
            }
            guard outline >= 10, outside >= 6, open >= 10 else { return false }
            for sign in [-1.0, 1.0] {
                let rim = (-4...4).filter { ink(Double($0) * 0.08, 0.45 * sign) }
                if rim.count < 4 { return false }
            }
            return true
        }
        var best = [Int]()
        var center: Double = x
        for scale in [1.0, 1.19] {
            for k in -9...9 {
                let cx = x + s * Double(k) * 0.045
                let levels = limits.filter { level in
                    let cy = localMid - Double(level) * s / 2
                    // Two touching rings can look like a third ring if only
                    // their outer corners are sampled. An interline centre
                    // has no staff or ledger line to explain a dark core.
                    if level % 2 != 0 && dark(cx, cy) { return false }
                    return [0.0, 0.045, -0.045, 0.09, -0.09].contains { ring(cx, cy + $0 * s, scale) }
                }
                if levels.count > best.count || (levels.count == best.count && abs(cx - x) < abs(center - x)) {
                    best = levels
                    center = cx
                }
            }
        }
        guard best.count >= 2, let first = best.first, let last = best.last,
            zip(best, best.dropFirst()).allSatisfy({ $1 - $0 >= 2 })
        else { return [] }
        // Stems and accidentals have appreciable vertical extent. A
        // horizontal staff line or ledger line covers only a few samples.
        let top = localMid - Double(last) * s / 2
        let bottom = localMid - Double(first) * s / 2
        for k in -19...19 where abs(k) >= 10 {
            let col = center + Double(k) * s / 10
            var ink = 0
            for j in Int(top - s * 0.7)...Int(bottom + s * 0.7) {
                ink = dark(col, Double(j)) ? ink + 1 : 0
                if Double(ink) > 0.62 * s { return [] }
            }
        }
        for sign in [-1.0, 1.0] {
            for dx in -9...9 {
                var ink = 0
                for k in 7...27 {
                    let y = (sign > 0 ? bottom : top) + Double(k) * s * sign / 10
                    if dark(center + s * Double(dx) / 10, y) { ink += 1 }
                }
                if ink > 16 { return [] }
            }
        }
        return best
    }

    static func recover(
        _ lesson: inout Lesson, audit: OpticalAudit,
        page: (Int) -> CGImage?
    ) {
        guard lesson.meter == lesson.denominator, !lesson.checkBars.isEmpty,
            lesson.validHands.contains(.both), !audit.test(lesson).conflict,
            let systems = lesson.systems
        else { return }
        let checked = Set(lesson.checkBars)
        let map = ScoreAudit.bars(lesson)
        var notes = lesson.parts
        var added = [StaffNote]()
        var reasons = lesson.reviewReasons ?? [:]
        let lines = Dictionary(grouping: systems, by: \.page)
        for (number, grid) in audit.pages {
            guard let rows = lines[number], grid.rows.count == rows.count else { continue }
            var image: CGImage?
            var arcs: RasterCurves?
            for (row, band) in zip(rows, grid.rows) where band.count == 2 && row.opticalStaves == 2 {
                for bar in row.measures where checked.contains(bar.bar) {
                    guard let content = map[bar.bar], !content.notes.isEmpty, content.rests.isEmpty,
                        let slot = bar.slots.first, abs(slot.beat) < 0.001,
                        let playing = content.notes.first?.hand, content.notes.allSatisfy({ $0.hand == playing })
                    else { continue }
                    let hand: Hand = playing == .right ? .left : .right
                    let beat = Double((bar.bar - 1) * lesson.meter)
                    guard (lesson.clefs ?? []).contains(where: { $0.hand == hand && $0.beat <= beat }),
                        !(lesson.shortBars ?? []).contains(where: { $0.bar == bar.bar })
                    else { continue }
                    if image == nil { image = page(number) }
                    guard let image else { continue }
                    let s = band.spacing * Double(image.height)
                    let mid =
                        hand == .right
                        ? band.top * Double(image.height) + 2 * s : band.bottom * Double(image.height) - 2 * s
                    let found = levels(
                        image, x: slot.x * Double(image.width), mid: mid, space: s,
                        limits: hand == .right ? -7...12 : -12...7)
                    guard !found.isEmpty else { continue }
                    let clef = lesson.clef(for: hand, at: beat)
                    let key = lesson.fifths(at: bar.bar)
                    let order = key >= 0 ? [3, 0, 4, 1, 5, 2, 6] : [6, 2, 5, 1, 4, 0, 3]
                    var chord = [StaffNote]()
                    for delta in found {
                        let degree = clef.middle + delta
                        let letter = degree % 7
                        let natural = 12 * (degree / 7) + [0, 2, 4, 5, 7, 9, 11][letter]
                        let change = order.prefix(abs(key)).contains(letter) ? (key > 0 ? 1 : -1) : 0
                        var n = StaffNote(
                            beat: beat, key: Target(natural + change, 0, Double(lesson.meter)), hand: hand)
                        n.voice = hand == .right ? 1 : 5
                        n.spelling = ["C", "D", "E", "F", "G", "A", "B"][letter]
                        n.accidental = change
                        chord.append(n)
                    }
                    if let previous = row.measures.first(where: { $0.bar == bar.bar - 1 }),
                        (map[previous.bar]?.notes ?? [])
                            .contains(where: { q in
                                q.hand == hand && chord.contains(where: { $0.position == q.position })
                                    && abs(q.beat + q.length - beat) < 0.002
                            })
                    {
                        if arcs == nil { arcs = RasterCurves(image) }
                        if let arcs {
                            connect(
                                &chord, to: &notes, using: arcs, previous: previous, mid: mid, space: s,
                                x: slot.x * Double(image.width), lesson: lesson)
                        }
                    }
                    added += chord
                    ScoreAudit.add("从原图补读了\(hand.rawValue)的 \(found.count) 个空心符头，请核对音高和时值", at: bar.bar, to: &reasons)
                }
            }
        }
        guard !added.isEmpty else { return }
        lesson.engraved = (notes + added).sorted(by: StaffNote.order)
        lesson.caption = "五线谱识别 · \(lesson.bars) 小节 · \(lesson.parts.count) 个音"
        lesson.reviewReasons = reasons
    }

    /// A sustained chord is accepted only with a separate curved trace for
    /// every recovered pitch. Never infer a tie from repetition alone.
    static func connect(
        _ chord: inout [StaffNote], to notes: inout [StaffNote], using arcs: RasterCurves,
        previous: SourceMeasure, mid: Double, space: Double, x: Double, lesson: Lesson
    ) {
        guard chord.count >= 2, let b = chord.first else { return }
        let clef = lesson.clef(for: b.hand, at: b.beat)
        var used = [Double]()
        var sources = [Int]()
        for n in chord {
            let choices = notes.indices.filter { i in
                let a = notes[i]
                return a.hand == n.hand && abs(a.beat + a.length - n.beat) < 0.002 && a.position == n.position
                    && !a.detached && !a.tieOut && abs(a.pitch - n.pitch) <= 2
            }
            guard choices.count == 1, let i = choices.first, clef == lesson.clef(for: n.hand, at: notes[i].beat)
            else { return }
            let t = notes[i].beat - Double((previous.bar - 1) * lesson.meter)
            let y = mid - Double(n.position - clef.middle) * space / 2
            guard let start = previous.slots.first(where: { abs(t - $0.beat) < 0.002 }),
                let trace = arcs.sustained(start.x * Double(arcs.width), x, y: y, space: space),
                !used.contains(where: { abs($0 - trace) < 0.52 * space })
            else { return }
            used.append(trace)
            sources.append(i)
        }
        for (j, i) in sources.enumerated() {
            notes[i].tieOut = true
            chord[j].tieIn = true
            chord[j].key = Target(notes[i].pitch, 0, chord[j].length)
            chord[j].accidental = notes[i].accidental
        }
    }
}
