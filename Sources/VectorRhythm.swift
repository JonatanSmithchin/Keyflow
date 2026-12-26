import Foundation

/// A printed onset may be a chord, a rest, a displaced head or several
/// voices in unison. Use the actual ink that touches each stem to join
/// beams. Grace strokes and flags in a font are not connecting beams.
extension InkStaff {
    func beamIDs(_ e: PrintedEvent) -> [Int] {
        guard let stem = e.stem, !e.small, e.flags > 0 else { return [] }
        let y = e.stemUp ? stem.top : stem.bottom
        var candidates = [(Int, Double)]()
        for (i, beam) in beams.enumerated() where stem.x >= beam.x0 - 0.16 && stem.x <= beam.x1 + 0.16 {
            let depth = (beam.at(stem.x) - y) * (e.stemUp ? 1 : -1)
            if depth > -0.47 && depth < 5.8 { candidates.append((i, depth)) }
        }
        var result = [Int]()
        for (id, d) in candidates.sorted(by: { $0.1 < $1.1 }) where result.count < e.flags {
            if abs(d - 0.75 * Double(result.count)) < 0.41 { result.append(id) }
        }
        return result
    }
    func addRhythm(_ events: inout [PrintedEvent]) {
        let ids = events.map(beamIDs)
        var owners = [Int: [Int]]()
        for i in events.indices {
            for id in ids[i] { owners[id, default: []].append(i) }
        }
        for i in events.indices where !events[i].small {
            let e = events[i]
            var beats = [BeamMark]()
            for (level, id) in ids[i].enumerated() {
                guard let first = owners[id]?.first, let last = owners[id]?.last, let stem = e.stem else { continue }
                let kind: BeamMark.Kind
                if first == last {
                    guard level > 0, beams[id].x1 - beams[id].x0 < 2.7 else { continue }
                    kind = (beams[id].x1 + beams[id].x0) * 0.5 < stem.x ? .backward : .forward
                } else {
                    kind = first == i ? .begin : last == i ? .end : .middle
                }
                beats.append(.init(level: level + 1, kind: kind))
            }
            let nominal = NoteUnit.matching(quarters: e.duration)
            events[i].rhythm = Rhythm(
                unit: nominal?.0, dots: nominal?.1 ?? 0, elapsed: QuarterSpan(beats: e.duration, in: 4),
                beams: beats, stemUp: e.stem == nil ? nil : e.stemUp)
        }
    }

    /// An engraved bracket has two separated rules flanking the number.
    /// Test both ends so a slur, hairpin or a single ledger line is insufficient.
    func bracket(at x: Double, y: Double, from a: Double, to b: Double) -> Bool {
        var left = false
        var right = false
        for s in rules where s.dx > 0.65 && s.width < 0.2 {
            let low = s.a.x < s.b.x ? s.a : s.b
            let high = s.a.x < s.b.x ? s.b : s.a
            if abs(low.x - a) < 1.5 && (0.22...1.7).contains(x - high.x) && abs(high.y - y) < 1.32 { left = true }
            if abs(high.x - b) < 1.5 && (0.22...1.7).contains(low.x - x) && abs(low.y - y) < 1.32 { right = true }
            if left && right { return true }
        }
        return false
    }
}

struct EngravedTuplets {
    struct Pattern: Hashable {
        let ratio: TupletRatio
        let unit: NoteUnit
    }
    struct Candidate {
        var range: Range<Int>
        var pattern: Pattern
        var above: Bool
        var bracket: Bool
        var evidence: TupletMark.Evidence
    }

    let line: InkStaff
    let capacity: Double
    let firstID: Int
    let known: Set<Pattern>

    func resolve(_ events: inout [PrintedEvent], left: Double, right: Double) {
        line.addRhythm(&events)
        guard events.count >= 2, events.count <= 512 else { return }
        let indices = events.indices.filter { !events[$0].small }
        let items = indices.map { events[$0] }
        let total = items.reduce(0.0) { $0 + $1.duration }
        guard items.count > 1, total > capacity + 0.0001 else { return }
        var found = [Candidate]()
        var used = Set<Int>()
        var afterMarks = total
        for mark in line.marks where mark.x >= left && mark.x < right {
            // Plain text measure numbers and unrelated staff digits must
            // not become tuplets, even with identical rhythmic spacing.
            let n: Int
            if (0xe882...0xe889).contains(mark.code) {
                n = mark.code - 0xe880
            } else if (0x10032...0x10039).contains(mark.code), (1.2...3.2).contains(mark.size) {
                n = mark.code - 0x10030
            } else {
                continue
            }
            let distance = abs(mark.y - line.mid)
            let other = line.hand == .left ? line.row.top : line.row.bottom
            guard distance < 10, [3, 5, 6, 7, 9].contains(n) else { continue }
            let x = mark.x + (mark.code >= 0x10000 ? mark.size * 0.30 : mark.size * 0.15)
            let above = mark.y < line.mid
            let close = distance < abs(mark.y - other)
            // A very long beam can carry just one numeral at its centre.
            // Require the number, exact fit, constant written unit and the
            // same uninterrupted beam. Neither the count nor a 2/3
            // correction alone is sufficient evidence of any grouping.
            if used.isEmpty, items.count > n, items.count % n == 0,
                let unit = items.first?.rhythm?.unit, let a = items.first, let b = items.last,
                abs((a.x + b.x) * 0.5 - x) < 1.65, oneBeam(items, items.indices),
                items.allSatisfy({ abs($0.duration - unit.quarters) < 0.00001 && $0.stemUp == above }),
                abs(total * Double(n == 3 ? 2 : n == 9 ? 8 : 4) / Double(n) - capacity) < 0.00001,
                let outer = a.stem, abs(mark.y - (above ? outer.top : outer.bottom)) < 3.5
            {
                let pattern = Pattern(ratio: TupletRatio(n, n == 3 ? 2 : n == 9 ? 8 : 4), unit: unit)
                for i in stride(from: 0, to: items.count, by: n) {
                    found.append(
                        Candidate(
                            range: i..<(i + n), pattern: pattern, above: above, bracket: false,
                            evidence: i == 0 ? .numeral : .repeated))
                }
                break
            }
            guard let match = matchNumeral(mark, n, items, excluding: used, total: afterMarks) else { continue }
            if !close {
                // A bracket following long downward stems can be closer
                // to the lower staff than to the staff that owns it.
                guard match.bracket, match.range.allSatisfy({ items[$0].rest || items[$0].stemUp == above }) else {
                    continue
                }
            } else if !match.bracket && match.range.allSatisfy({ !items[$0].rest && items[$0].stemUp != above }),
                let otherMark = line.marks.first(where: {
                    $0.code == mark.code && abs($0.x - mark.x) < 1.6 && ($0.y < line.mid) != above
                        && abs($0.y - line.mid) < 9.8
                })
            {
                if (otherMark.y < line.mid) == items[match.range.lowerBound].stemUp { continue }
            }
            found.append(match)
            used.formUnion(match.range)
            afterMarks -= Double(n - match.pattern.ratio.normal) * match.pattern.unit.quarters
        }
        // Never merge two explicitly marked threes, even if they share a
        // single beam. An unnumbered recurrence requires one voice, an
        // exact metric fit and independent evidence from the beam pattern.
        if afterMarks > capacity + 0.0001 {
            let patterns = known.union(found.map(\.pattern))
            if let extra = continuing(items, excluding: used, total: afterMarks, patterns: patterns) {
                found += extra
            }
        }
        for (ordinal, c) in found.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }).enumerated() {
            for i in c.range {
                let index = indices[i]
                guard var rhythm = events[index].rhythm, let unit = rhythm.unit else { continue }
                let ratio = c.pattern.ratio
                let mark = TupletMark(
                    id: firstID + ordinal, ratio: ratio, start: i == c.range.lowerBound,
                    stop: i + 1 == c.range.upperBound, bracket: c.bracket, above: c.above, evidence: c.evidence)
                rhythm.groups = [mark]
                rhythm.modification = ratio
                rhythm.normalUnit = c.pattern.unit
                rhythm.elapsed = unit.duration(dots: rhythm.dots, scaledBy: ratio)
                events[index].rhythm = rhythm
                events[index].duration = rhythm.elapsed.quarters
            }
        }
    }

    func matchNumeral(_ mark: PrintGlyph, _ n: Int, _ v: [PrintedEvent], excluding used: Set<Int>, total: Double)
        -> Candidate?
    {
        let x = mark.x + (mark.code >= 0x10000 ? mark.size * 0.30 : mark.size * 0.15)
        let above = mark.y < line.mid
        var winner: Candidate?
        var cost = 2.15
        // A numeral supplies the actual count. Check its printed span in
        // written units (a dotted eighth + a sixteenth can stand for two
        // eighths), not the number of notes in the window.
        for i in v.indices where !used.contains(i) && v[i].x < x {
            var sum = 0.0
            for j in i..<min(v.count, i + 32) {
                if used.contains(j) || v[j].rhythm?.unit == nil || (j > i && v[j].x - v[j - 1].x < 0.4) { break }
                sum += v[j].duration
                guard j > i && v[j].x > x else { continue }
                let center = (v[i].x + v[j].x) / 2
                if center - x > 2.2 { break }
                guard abs(center - x) < 1.8, let (unit, dots) = NoteUnit.matching(quarters: sum / Double(n)),
                    dots == 0
                else { continue }
                let interval = i..<(j + 1)
                if interval.allSatisfy({ abs(v[$0].duration - v[i].duration) < 0.00001 })
                    && abs(v[i].duration - unit.quarters) > 0.00001
                {
                    continue
                }
                let shared = oneBeam(v, interval)
                let bracket = line.bracket(at: x, y: mark.y, from: v[i].x, to: v[j].x)
                let natural = n == 3 ? 2 : n <= 7 ? 4 : 8
                let choices = n > 4 ? [natural, n == 9 ? 6 : 3] : [natural]
                for normal in choices where normal < n {
                    let residual = total - Double(n - normal) * unit.quarters - capacity
                    guard residual >= -0.00001 else { continue }
                    var d = abs(x - center) + (shared || bracket ? 0.0 : 0.37) + (normal == natural ? 0 : 0.31)
                    if abs(residual) < 0.0001 { d -= 0.4 }
                    if v[i].rhythm?.beam(1)?.toLeft == true || v[j].rhythm?.beam(1)?.toRight == true { d += 0.32 }
                    guard d < cost else { continue }
                    cost = d
                    winner = Candidate(
                        range: interval, pattern: Pattern(ratio: TupletRatio(n, normal), unit: unit),
                        above: above, bracket: bracket, evidence: .numeral)
                }
            }
        }
        return winner
    }
    func oneBeam(_ v: [PrintedEvent], _ part: Range<Int>) -> Bool {
        part.count > 1
            && part.dropFirst()
                .allSatisfy {
                    v[$0 - 1].rhythm?.beam(1)?.toRight == true && v[$0].rhythm?.beam(1)?.toLeft == true
                }
    }
    func continuing(_ v: [PrintedEvent], excluding used: Set<Int>, total: Double, patterns: Set<Pattern>)
        -> [Candidate]?
    {
        guard zip(v, v.dropFirst()).allSatisfy({ $0.x + 0.42 < $1.x }) else { return nil }
        var groups = [Candidate]()
        var end = total
        var i = 0
        while i < v.count {
            if used.contains(i) {
                i += 1
                continue
            }
            let first = v[i]
            guard let unit = first.rhythm?.unit, unit.power >= 1, !first.dot else { return nil }
            // An isolated flagged chord can start the same recurring
            // figure when its other stems form one uninterrupted beam.
            let separate = first.rhythm?.beam(1) == nil && first.flags > 0
            let start = separate ? i + 1 : i
            guard start < v.count, v[start].rhythm?.beam(1) == .begin else { return nil }
            var j = start + 1
            while j < v.count && v[j].rhythm?.beam(1) == .middle { j += 1 }
            guard j < v.count, v[j].rhythm?.beam(1) == .end else { return nil }
            let range = i..<(j + 1)
            guard range.allSatisfy({ !used.contains($0) && abs(v[$0].duration - unit.quarters) < 0.00001 }) else {
                return nil
            }
            let n = range.count
            guard [3, 5, 6, 7].contains(n) else { return nil }
            let pattern = Pattern(ratio: TupletRatio(n, n == 3 ? 2 : 4), unit: unit)
            let established = patterns.contains(pattern)
            if !established && (separate || !(n == 3 || n == 6)) { return nil }
            end -= Double(n - pattern.ratio.normal) * unit.quarters
            groups.append(
                .init(
                    range: range, pattern: pattern, above: v[start].stemUp,
                    bracket: separate, evidence: established ? .repeated : .inferred))
            i = j + 1
        }
        guard abs(end - capacity) < 0.00001 else { return nil }
        // One unmarked span alone is ambiguous. For a new pattern require
        // independent repetitions, all fitting the same metrical division.
        for group in groups where group.evidence == .inferred {
            guard groups.filter({ $0.pattern == group.pattern }).count >= 2 else { return nil }
        }
        return groups
    }
}

/// Some engravers paint a unison twice at the same point. A stem ending
/// on the opposite staff's beam gives the rhythmic owner, while the
/// notehead's staff still supplies clef, accidentals and octave shifts.
struct SharedHead {
    let printed: Int
    let owner: Int
    let unmeasured: PrintedEvent

    static func split(_ lists: inout [[PrintedEvent]], staff: [InkStaff]) -> [SharedHead] {
        var overlays = [SharedHead]()
        for j in 0...1 {
            let line = staff[j]
            for k in lists[j].indices.reversed() {
                let event = lists[j][k]
                guard event.glyphs.count == 2, !event.small, !event.rest, event.glyphs[0].code == 0xe0a4,
                    abs(event.glyphs[0].x - event.glyphs[1].x) < 0.03,
                    abs(event.glyphs[0].y - event.glyphs[1].y) < 0.03
                else { continue }
                let g = event.glyphs[0]
                guard
                    let up = line.stems.first(where: {
                        abs($0.x - g.x - 1.23) < 0.21 && abs(g.y - $0.bottom - 0.2) < 0.27
                    }),
                    let down = line.stems.first(where: {
                        abs($0.x - g.x - 0.07) < 0.21 && abs($0.top - g.y - 0.2) < 0.27
                    })
                else { continue }
                let u = line.flags(up, true, false)
                let d = line.flags(down, false, false)
                guard (u > 0) != (d > 0), !event.dot else { continue }
                var sequence = event
                sequence.glyphs = [g]
                sequence.stem = u > 0 ? up : down
                sequence.stemUp = u > 0
                sequence.flags = max(u, d)
                sequence.duration = pow(0.5, Double(sequence.flags))
                guard let mainBeam = line.beamIDs(sequence).first else { continue }
                let connected = (0...1)
                    .map { h in
                        lists[h]
                            .contains { peer in
                                abs(peer.x - event.x) > 0.45 && line.beamIDs(peer).first == mainBeam
                            }
                    }
                guard connected[0] != connected[1] else { continue }
                let owner = connected[0] ? 0 : 1
                sequence.hand = staff[owner].hand
                sequence.printedOn = line.hand
                var retained = event
                retained.glyphs = [event.glyphs[1]]
                retained.stem = u > 0 ? down : up
                retained.stemUp = u == 0
                retained.flags = 0
                retained.voice = line.hand == .right ? 2 : 6
                retained.duration = 1
                retained.rhythm = .init(unit: .quarter, elapsed: QuarterSpan(1, 1), stemUp: retained.stemUp)
                lists[j].remove(at: k)
                lists[owner].append(sequence)
                overlays.append(.init(printed: j, owner: owner, unmeasured: retained))
            }
        }
        if !overlays.isEmpty {
            for j in 0...1 { lists[j].sort { $0.x < $1.x } }
        }
        return overlays
    }

    func restore(_ lists: inout [[PrintedEvent]], lengths: inout [Double]) {
        guard
            let index = lists[owner]
                .firstIndex(where: {
                    $0.printedOn == unmeasured.hand && abs($0.x - unmeasured.x) < 0.015
                })
        else { return }
        let main = lists[owner][index]
        if owner != printed {
            lists[owner].remove(at: index)
            lists[printed].append(main)
        }
        var other = unmeasured
        other.beat = main.beat
        lengths[printed] = max(lengths[printed], other.end)
        lists[printed].append(other)
        lists[printed].sort { $0.x < $1.x }
    }
}
