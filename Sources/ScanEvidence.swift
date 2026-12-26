import CoreGraphics
import Foundation

/// Engraved diagonal strokes can carry one hand into the other staff.
/// A silent staff, a large stretch, or the voice number alone is ambiguous.
extension RasterCurves {
    func diagonal(upper: CGPoint, lower: CGPoint, staff: RasterScale.Row) -> Bool {
        let scale = Double(height)
        let s = staff.spacing * scale
        let lo = max(upper.y + s, staff.top * scale + 5.1 * s)
        let hi = min(lower.y - s, staff.bottom * scale - 5.1 * s)
        let span = lower.y - upper.y
        guard (8...42).contains(s), hi - lo > 2.5 * s, span > 3 * s,
            (0.22...2.8).contains(abs(lower.x - upper.x) / span),
            min(upper.x, lower.x) > 2 * s, max(upper.x, lower.x) < Double(width) - 2 * s, lo > s,
            hi < Double(height) - s,
            let storage = image.dataProvider?.data, let raw = CFDataGetBytePtr(storage),
            CFDataGetLength(storage) >= image.bytesPerRow * height
        else { return false }
        func projection(_ y: Double) -> Double { upper.x + (y - upper.y) * (lower.x - upper.x) / span }
        let a = projection(lo)
        let b = projection(hi)
        let stride = image.bytesPerRow
        let half = max(1, Int((s * 0.08).rounded()))
        let margin = Int((s * 0.39).rounded())
        let step = max(1, Int((s * 0.076).rounded()))
        let spread = Int(0.78 * s) / step
        let count = min(160, Int((hi - lo).rounded(.down)))
        // Small offsets account for noteheads shifted either side of a
        // stem and for the margins left at both ends of printed strokes.
        for dx in -spread...spread {
            for dy in -spread...spread {
                let x0 = a + Double(dx * step)
                let x1 = b + Double(dy * step)
                guard abs(x1 - x0) > s * 1.15, (b - a) * (x1 - x0) > 0 else { continue }
                var dark = 0
                var clear = 0
                var failed = 0
                var continuous = true
                for i in 0..<count {
                    let t = (Double(i) + 0.5) / Double(count)
                    let p = Int(lo + t * (hi - lo)) * stride + Int(x0 + t * (x1 - x0))
                    let hit = (-half...half).contains { raw[p + $0] < 149 }
                    if hit {
                        dark += 1
                        failed = 0
                        if raw[p - margin] > 176 && raw[p + margin] > 176 { clear += 1 }
                    } else {
                        failed += 1
                        if failed * 7 > count {
                            continuous = false
                            break
                        }
                    }
                }
                if continuous && dark * 100 >= count * 83 && clear * 100 >= count * 58 { return true }
            }
        }
        return false
    }
}

enum CrossStaff {
    /// Require two independent full voices, a wide simultaneous span and
    /// an unambiguous lower part. A printed rest vetoes redistribution.
    static func lowerVoice(_ part: ScoreAudit.Bar, start: Double, end: Double) -> [StaffNote]? {
        guard !part.notes.isEmpty, part.rests.isEmpty, part.notes.allSatisfy({ $0.hand == .right }) else {
            return nil
        }
        let groups = Dictionary(grouping: part.notes, by: \.voice)
        guard groups.count == 2, let p = part.notes.min(by: { ($0.beat, $0.pitch) < ($1.beat, $1.pitch) }),
            let lower = groups[p.voice], let upper = groups.first(where: { $0.key != p.voice })?.value,
            lower.count >= 3, lower.allSatisfy({ !$0.tieIn && !$0.tieOut })
        else { return nil }
        for group in [lower, upper] {
            guard ScoreAudit.Bar(notes: group).issue(.right, from: start, to: end) == nil else { return nil }
        }
        var wide = false
        for n in lower {
            let simultaneous = upper.filter {
                $0.beat < n.beat + n.length - 0.001 && $0.beat + $0.length > n.beat + 0.001
            }
            guard simultaneous.contains(where: { $0.pitch >= n.pitch }),
                simultaneous.allSatisfy({ $0.pitch >= n.pitch - 3 })
            else { return nil }
            if simultaneous.contains(where: { $0.pitch > n.pitch + 12 }) { wide = true }
        }
        return wide ? lower : nil
    }

    static func recover(_ l: inout Lesson, audit: OpticalAudit, page: (Int) -> CGImage?) {
        guard !l.checkBars.isEmpty, l.validHands.contains(.both), let systems = l.systems,
            !audit.test(l).conflict
        else { return }
        let data = ScoreAudit.bars(l)
        let candidates = Set(l.checkBars)
        let unit = Double(l.meter)
        var notes = l.parts
        var reasons = l.reviewReasons ?? [:]
        let byBar = Dictionary(grouping: notes.indices, by: { 1 + Int(notes[$0].beat) / l.meter })
        var changed = Set<Int>()
        var movedTail = Set<Int>()
        for (number, grid) in audit.pages {
            let rows = systems.filter { $0.page == number }
            guard rows.count == grid.rows.count else { continue }
            var pixels: RasterCurves?
            for (line, band) in zip(rows, grid.rows) where band.count == 2 && line.opticalStaves == 2 {
                func point(_ n: StaffNote, _ pixels: RasterCurves) -> CGPoint? {
                    guard let m = line.measures.first(where: { $0.bar == 1 + Int(n.beat) / l.meter }) else {
                        return nil
                    }
                    let offset = n.beat - Double(m.bar - 1) * unit
                    guard let slot = m.slots.first(where: { abs($0.beat - offset) < 0.002 }) else { return nil }
                    let h = Double(pixels.height)
                    let s = band.spacing * h
                    let d = n.position - l.clef(for: n.hand, at: n.beat).middle
                    let mid = n.hand == .right ? band.top * h + 2 * s : band.bottom * h - 2 * s
                    return CGPoint(x: slot.x * Double(pixels.width), y: mid - s * Double(d) / 2)
                }
                func evidence(_ bass: StaffNote, _ upper: StaffNote) -> Bool {
                    guard bass.hand == .left, upper.hand == .right,
                        abs(bass.beat + bass.length - upper.beat) < 0.002
                            || abs(upper.beat + upper.length - bass.beat) < 0.002,
                        line.contains(1 + Int(bass.beat) / l.meter), line.contains(1 + Int(upper.beat) / l.meter)
                    else { return false }
                    if pixels == nil { pixels = page(number).flatMap(RasterCurves.init) }
                    guard let pixels else { return false }
                    guard let top = point(upper, pixels), let bottom = point(bass, pixels) else { return false }
                    return pixels.diagonal(upper: top, lower: bottom, staff: band)
                }
                for m in line.measures where candidates.contains(m.bar) {
                    let bar = m.bar
                    let start = Double(m.bar - 1) * unit
                    let end = start + unit
                    guard let content = data[bar], content.rests.isEmpty, let indices = byBar[bar],
                        !(l.shortBars ?? []).contains(where: { $0.bar == bar }),
                        m.opticalHeads.map({ $0 == content.notes.count }) ?? true
                    else { continue }
                    func apply(_ moves: [StaffNote]) {
                        let selection = Set(moves)
                        for i in indices where selection.contains(notes[i]) { notes[i].hand = .left }
                        changed.insert(bar)
                    }
                    if let low = lowerVoice(content, start: start, end: end), let first = low.first,
                        let last = low.last
                    {
                        let previous =
                            data[bar - 1]?.notes
                            .filter { $0.hand == .left && abs($0.beat + $0.length - start) < 0.002 } ?? []
                        let next =
                            data[bar + 1]?.notes.filter { $0.hand == .left && abs($0.beat - end) < 0.002 } ?? []
                        let afterChange = movedTail.contains(bar - 1) && line.contains(bar - 1)
                        if afterChange || previous.contains(where: { evidence($0, first) })
                            || next.contains(where: { evidence($0, last) })
                        {
                            // Close seconds sharing a stem column can put a top
                            // tie on the adjacent note. Do not move a note
                            // with a slur unless that tie is visible on paper.
                            let links = low.filter { !$0.slurs.isEmpty }
                            if !links.isEmpty {
                                guard links == [last], last.slurs.count == 1,
                                    let slur = last.slurs.first, slur.kind == .start, slur.above == true,
                                    let source = indices.first(where: {
                                        notes[$0].voice != last.voice && notes[$0].position == last.position + 1
                                            && abs(notes[$0].beat - last.beat) < 0.001
                                            && abs(notes[$0].beat + notes[$0].length - end) < 0.001
                                            && !notes[$0].tieOut && !notes[$0].signs.contains(.staccato)
                                    }),
                                    let target = byBar[bar + 1]?
                                        .first(where: {
                                            notes[$0].hand == .right && notes[$0].voice == notes[source].voice
                                                && notes[$0].pitch == notes[source].pitch
                                                && abs(notes[$0].beat - end) < 0.001
                                                && notes[$0].slurs
                                                    .contains(where: { $0.kind == .stop && $0.number == slur.number })
                                                && !notes[$0].tieIn
                                        }), let original = indices.first(where: { notes[$0] == last }),
                                    let pixels, let a = point(notes[source], pixels),
                                    let b = point(notes[target], pixels),
                                    pixels.displacedTie(a.x, b.x, y: a.y, space: Double(pixels.height) * band.spacing)
                                else { continue }
                                notes[source].tieOut = true
                                notes[target].tieIn = true
                                notes[target]
                                    .changeSymbols {
                                        $0.slurs.removeAll { $0.number == slur.number && $0.kind == .stop }
                                    }
                                apply(low)
                                notes[original].changeSymbols { $0.slurs = [] }
                            } else {
                                apply(low)
                            }
                        }
                    } else if let bass = content.notes.last(where: { $0.hand == .left }) {
                        // One shared voice can move into the upper staff
                        // before the barline. Prove that its earlier notes
                        // cover the entire first part of this bar.
                        let at = bass.beat + bass.length
                        let more = content.notes.filter { $0.hand == .right && $0.voice == bass.voice }
                        let high = content.notes.filter { $0.hand == .right && $0.voice != bass.voice }
                        guard at < end - 0.001, let first = more.first, abs(first.beat - at) < 0.002,
                            more.allSatisfy({ !$0.tieIn && !$0.tieOut && $0.slurs.isEmpty }),
                            content.issue(.left, from: start, to: at) == nil,
                            ScoreAudit.Bar(notes: more).issue(.right, from: at, to: end) == nil,
                            ScoreAudit.Bar(notes: high).issue(.right, from: start, to: end) == nil,
                            evidence(bass, first)
                        else { continue }
                        apply(more)
                        movedTail.insert(bar)
                    }
                }
            }
        }
        guard !changed.isEmpty else { return }
        l.engraved = notes
        for bar in changed { reasons[bar] = "按谱间斜线把高音谱表的下声部交给左手，请核对分手" }
        l.reviewReasons = reasons
        l.warnings.append("检测到 \(changed.count) 个跨谱表小节，已标出需要核对的左右手分配。")
    }
}

/// A coloured annotation can look like a note to a grayscale classifier.
/// Keep the source intact. Reconsider only weak, off-column detections in
/// bars that are incomplete on both staves.
struct ScanInk {
    struct Measure {
        var heads = [Head]()
        var bows = [[CGPoint]]()
        var upperRests = [CGPoint]()
    }
    struct Head {
        var x, y, dx, dy: Double
        var hand: Hand
        var level: Int
        var weak: Bool
    }
    let data: CFData
    let width, height, bytesPerRow: Int
    static func canvas(_ width: Int, _ height: Int, color: Bool) -> CGContext? {
        guard width > 0, height > 0, width <= 6000, height <= 6000 else { return nil }
        let bitmap =
            color
            ? CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            : CGImageAlphaInfo.none.rawValue
        return CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * (color ? 4 : 1),
            space: color ? CGColorSpaceCreateDeviceRGB() : CGColorSpaceCreateDeviceGray(), bitmapInfo: bitmap)
    }
    init?(_ image: CGImage) {
        guard image.bitsPerComponent == 8, image.bitsPerPixel == 32, image.alphaInfo == .noneSkipLast,
            image.bitmapInfo.contains(.byteOrder32Big),
            let pixels = image.dataProvider?.data, CFDataGetLength(pixels) >= image.bytesPerRow * image.height
        else { return nil }
        width = image.width
        height = image.height
        bytesPerRow = image.bytesPerRow
        data = pixels
    }
    func sample(_ v: Head) -> (black: Double, color: Double, outer: Double)? {
        let cx = v.x * Double(width)
        let cy = v.y * Double(height)
        let s = v.dy * Double(height)
        guard (8...44).contains(s), cx > 2 * s, cx < Double(width) - 2 * s, cy > 2 * s, cy < Double(height) - 2 * s,
            let bytes = CFDataGetBytePtr(data)
        else { return nil }
        var black = 0
        var ink = 0
        var outer = 0
        var innerCount = 0
        var outerCount = 0
        for y in Int(cy - 1.7 * s)...Int(cy + 1.7 * s) {
            for x in Int(cx - 1.95 * s)...Int(cx + 1.95 * s) {
                let d = (Double(x) + 0.5 - cx) / (s * 1.17)
                let h = (Double(y) + 0.5 - cy) / s
                let r = d * d + h * h
                guard r < 0.23 || (r > 0.87 && r < 2.7) else { continue }
                let k = y * bytesPerRow + x * 4
                let a = bytes[k]
                let b = bytes[k + 1]
                let c = bytes[k + 2]
                let high = max(a, b, c)
                let tinted = high > 155 && high - min(a, b, c) > 64
                if r < 0.23 {
                    innerCount += 1
                    if high < 146 { black += 1 }
                    if tinted { ink += 1 }
                } else {
                    outerCount += 1
                    if tinted { outer += 1 }
                }
            }
        }
        guard innerCount > 0, outerCount > 0 else { return nil }
        return (
            Double(black) / Double(innerCount), Double(ink) / Double(innerCount), Double(outer) / Double(outerCount)
        )
    }

    /// Reject a proposed change if a single bow has black ink or
    /// crosses a measure boundary. All endpoints must be accounted for.
    func checkArcs(_ sample: Measure, _ part: ScoreAudit.Bar) -> Bool {
        let links = Dictionary(grouping: part.notes.flatMap(\.slurs), by: \.number)
        guard links.count == sample.bows.count,
            links.values.allSatisfy({ v in
                v.count == 2 && v.contains { $0.kind == .start } && v.contains { $0.kind == .stop }
            }),
            let bytes = CFDataGetBytePtr(data)
        else { return false }
        for curve in sample.bows {
            guard curve.count == 4 else { return false }
            var marked = 0
            var black = 0
            for i in 1...30 {
                let t = Double(i) / 31
                let inv = 1 - t
                func at(_ f: KeyPath<CGPoint, CGFloat>) -> Double {
                    let v = curve.map { $0[keyPath: f] }
                    let a = inv * inv * inv * v[0] + 3 * t * inv * inv * v[1]
                    let b = t * t * t * v[3] + 3 * t * t * inv * v[2]
                    return a + b
                }
                let x = Int(at(\.x) * Double(width))
                let y = Int(at(\.y) * Double(height))
                guard x >= 2, x < width - 2, y >= 2, y < height - 2 else { return false }
                for dx in -1...1 {
                    for dy in -1...1 {
                        let index = (x + dx) * 4 + (y + dy) * bytesPerRow
                        let a = bytes[index]
                        let b = bytes[index + 1]
                        let c = bytes[index + 2]
                        let high = max(a, b, c)
                        if high > 155 && high - min(a, b, c) > 64 { marked += 1 }
                        if high < 146 { black += 1 }
                    }
                }
            }
            // Some ink can coincide with a horizontal staff line.
            guard marked > 120, black < 90, marked * 2 > black * 3 else { return false }
        }
        return true
    }
    static func check(_ l: inout Lesson, samples: [Int: Measure], page: (Int) -> CGImage?) {
        guard !samples.isEmpty, !l.checkBars.isEmpty, l.denominator == 4, (3...6).contains(l.meter),
            var lines = l.systems
        else { return }
        let data = ScoreAudit.bars(l)
        let checked = Set(l.checkBars)
        var pageNumber = 0
        var photo: ScanInk?
        var reasons = l.reviewReasons ?? [:]
        for i in lines.indices where lines[i].opticalStaves == 2 {
            for j in lines[i].measures.indices {
                let m = lines[i].measures[j]
                let bar = m.bar
                let start = Double((bar - 1) * l.meter)
                let end = start + Double(l.meter)
                guard checked.contains(bar), let sample = samples[bar], let part = data[bar],
                    sample.heads.count == part.notes.count,
                    sample.heads.count == m.opticalHeads, sample.heads.count <= l.meter * 10,
                    m.slots.count == l.meter,
                    !(l.shortBars ?? []).contains(where: { $0.bar == bar }),
                    m.startsRepeat != true, abs(m.slots[0].beat) < 0.001,
                    part.notes.allSatisfy({
                        !$0.tieIn && !$0.tieOut && $0.graces.isEmpty && ($0.length == 1 || $0.length == 0.5)
                    }),
                    part.rests.allSatisfy({ $0.length == 1 && $0.hidden != true }),
                    [Hand.left, .right]
                        .allSatisfy({ hand in
                            let v = part.intervals(hand)
                            return v.first?.0 == start && v.allSatisfy { $0.1 <= end - 0.49 }
                        })
                else { continue }
                if pageNumber != lines[i].page {
                    pageNumber = lines[i].page
                    photo = page(pageNumber).flatMap(ScanInk.init)
                }
                guard let photo, photo.checkArcs(sample, part), let proposal = photo.resolve(l, part, m, sample.heads)
                else { continue }
                var notes = l.parts.filter { $0.beat < start || $0.beat >= end }
                notes += proposal.bar.notes
                l.engraved = notes.sorted(by: StaffNote.order)
                l.restMarks = (l.restMarks.filter { $0.beat < start || $0.beat >= end } + proposal.bar.rests)
                    .sorted { $0.beat < $1.beat }
                lines[i].measures[j].slots = proposal.slots
                lines[i].measures[j].opticalHeads = proposal.bar.notes.count
                reasons[bar] = "疑似彩笔批注误作音符，已按双手符头位置对齐，请核对音高和节拍"
                l.warnings.append("第 \(bar) 小节已排除一处疑似批注，请与原谱核对。")
                l.caption = "五线谱识别 · \(l.bars) 小节 · \(l.parts.count) 个音"
            }
        }
        l.systems = lines
        l.reviewReasons = reasons.isEmpty ? nil : reasons
    }
    /// After excluding the mark, require an exact one-to-one assignment
    /// of every note to black ink, two simultaneous parts at every column,
    /// and independent equal spacing in the printed score.
    func resolve(_ l: Lesson, _ part: ScoreAudit.Bar, _ m: SourceMeasure, _ heads: [Head]) -> (
        bar: ScoreAudit.Bar, slots: [SourceSlot]
    )? {
        let start = Double((m.bar - 1) * l.meter)
        var left = Set(part.notes.indices)
        var ghost: StaffNote?
        var stray: Head?
        var bySlot = [Int: [(Head, StaffNote)]]()
        for h in heads {
            guard let sample = sample(h),
                let col = m.slots.indices.min(by: { abs(m.slots[$0].x - h.x) < abs(m.slots[$1].x - h.x) }),
                h.dx > 0, abs(m.slots[col].x - h.x) < h.dx * 2.05
            else { return nil }
            let onset = start + m.slots[col].beat
            let match = left.filter { index in
                let n = part.notes[index]
                return n.hand == h.hand && abs(n.beat - onset) < 0.001
                    && n.position - l.clef(for: h.hand, at: onset).middle == h.level
            }
            guard match.count == 1, let ix = match.first else { return nil }
            left.remove(ix)
            let note = part.notes[ix]
            if h.weak && sample.black < 0.09 && sample.color > 0.43 && sample.outer > 0.055 {
                guard ghost == nil, note.signs.isEmpty else { return nil }
                ghost = note
                stray = h
            } else {
                guard sample.black > 0.34 else { return nil }
                bySlot[col, default: []].append((h, note))
            }
        }
        guard left.isEmpty, let ghost, let stray else { return nil }
        var result = ScoreAudit.Bar()
        var slots = [SourceSlot]()
        for col in m.slots.indices {
            let at = m.slots[col].beat + start
            let time = Double(col)
            guard let group = bySlot[col], let d = group.first?.0.dx else { return nil }
            let center = median(group.map { $0.0.x })
            guard group.allSatisfy({ abs($0.0.x - center) < 0.28 * d }) else { return nil }
            if at == ghost.beat {
                let remaining = group.filter { $0.1.hand == ghost.hand }
                guard remaining.count >= 2, remaining.allSatisfy({ $0.1.voice != ghost.voice }),
                    abs(stray.x - center) > d * 1.2
                else { return nil }
            }
            var unit = false
            for hand in [Hand.left, .right] {
                let chord = group.map { $0.1 }.filter { $0.hand == hand }
                let rests = part.rests.filter { $0.hand == hand && $0.beat == at }
                guard
                    (rests.count == 1 && chord.isEmpty)
                        || (!chord.isEmpty && rests.isEmpty && Set(chord.map(\.length)).count == 1)
                else { return nil }
                for var r in rests {
                    r.beat = start + time
                    result.rests.append(r)
                    unit = true
                }
                for var n in chord {
                    if n.length == 1 { unit = true } else if at != ghost.beat || n.hand != ghost.hand { return nil }
                    n.beat = start + time
                    n.changeSymbols { $0.slurs.removeAll() }
                    n.key = Target(n.pitch, n.finger, 1)
                    result.notes.append(n)
                }
            }
            guard unit else { return nil }
            slots.append(SourceSlot(beat: time, x: center))
        }
        let gaps = zip(slots, slots.dropFirst()).map { $1.x - $0.x }
        guard let smallest = gaps.min(), let largest = gaps.max(), smallest > 0, largest < smallest * 1.12,
            result.notes.count + 1 == part.notes.count, result.rests.count == part.rests.count
        else { return nil }
        return (result, slots)
    }
}
