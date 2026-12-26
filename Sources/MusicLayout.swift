import Foundation

/// A single horizontal map is shared by both hands, the cursor and hit-testing.
/// A long left-hand note must start at exactly the same x as a short right-hand note.
struct LineMap {
    let start: Double
    let end: Double
    let beats: Int
    let lead: Double
    let unit: Double
    let height: Double
    let spacing: Double
    let size: Double
    let positions: [Double: Double]
    let rooms: [Double: Double]
    let groups: [Hand: [ChordGroup]]
    let rests: [RestMark]
    let notes: [StaffNote]
    let staff: Bool
    let signature: Int
    let denominator: Int
    let clefs: [ClefChange]
    let upper: Double
    let lower: Double
    let arcs: [ScoreArc]
    let pedals: [PedalSign]
    let keyChanges: [KeyChange]
    let navigation: [NavigationMark]
    init(
        lesson: Lesson, notes: [StaffNote], rests: [RestMark], first: Int, count: Int, width: Double, height: Double,
        staff: Bool, labels: Bool, curves: [ScoreArc] = []
    ) {
        self.staff = staff
        self.notes = notes
        self.height = height
        denominator = lesson.denominator
        signature = staff ? cap(lesson.fifths(at: first + 1), -7, 7) : 0
        navigation = (lesson.navigation ?? []).filter { $0.bar > first && $0.bar <= first + count }
        let repeats = Set(navigation.filter { $0.kind == .forward }.map { ($0.bar - 1) * lesson.meter })
        let endings = Set(navigation.filter { $0.kind == .backward }.map { $0.bar * lesson.meter - 1 })
        let startT = Double(first * lesson.meter)
        let endT = Double((first + count) * lesson.meter)
        arcs = curves
        pedals = (lesson.pedalSigns ?? [])
            .filter {
                $0.beat >= startT && ($0.beat < endT || ($0.beat == endT && endT == lesson.length))
            }
        keyChanges = (lesson.keyChanges ?? [])
            .filter { $0.beat(lesson.meter) > startT && $0.beat(lesson.meter) < endT }
        var reading = [ClefChange]()
        for hand in [Hand.right, .left] {
            reading.append(ClefChange(beat: startT, hand: hand, clef: lesson.clef(for: hand, at: startT)))
        }
        reading += (lesson.clefs ?? []).filter { $0.beat > startT && $0.beat < endT }
        clefs = reading
        beats = lesson.meter
        start = Double(first * beats)
        end = start + Double(count * beats)
        size = cap(height / (labels ? 19.7 : 17.8), 4.9, 11.8)
        let x0 = (width > 920 ? 119.0 : 104.0)
        lead = x0 + Double(abs(signature)) * size * 0.95
        unit = max(1, (width - lead - 22) / (end - start))
        let preferred = min(size, max(3.9, unit * 0.76))
        let byStaff = Dictionary(grouping: notes, by: \.hand)
        let layers = byStaff.mapValues { VoiceLayer.split($0, staff: staff) }
        var top = 3.0
        var bottom = 3.0
        var innerA = 3.0
        var innerB = 3.0
        if staff {
            for n in notes {
                let key = reading.last(where: { $0.hand == n.hand && $0.beat <= n.beat })!.clef
                let points = [n.position] + n.graces.map { $0.note.position }
                let high = Double((points.max() ?? n.position) - key.middle) / 2
                let low = Double(key.middle - (points.min() ?? n.position)) / 2
                let signRoom = n.signs.contains(.trill) || n.signs.contains(.fermata) ? 1.4 : 0.0
                if n.hand == .right {
                    top = max(top, high + signRoom)
                    innerA = max(innerA, low)
                } else {
                    innerB = max(innerB, high + signRoom)
                    bottom = max(bottom, low)
                }
            }
        }
        // A second voice may require an outward stem. Budget for it
        // before computing the common interline for the grand staff.
        for parts in layers.values {
            for group in parts {
                guard let forced = group.notes.first?.rhythm?.stemUp ?? group.up,
                    let n = forced ? group.notes.last : group.notes.first,
                    n.length * 4 / Double(lesson.denominator) < 3.95
                else { continue }
                let mid = reading.last(where: { $0.hand == n.hand && $0.beat <= n.beat })!.clef.middle
                let distance = Double(n.position - mid) / 2
                if forced {
                    if n.hand == .right {
                        top = max(top, distance + 2.45)
                    } else {
                        innerB = max(innerB, distance + 2.45)
                    }
                } else {
                    if n.hand == .right {
                        innerA = max(innerA, 2.45 - distance)
                    } else {
                        bottom = max(bottom, 2.45 - distance)
                    }
                }
            }
        }
        if staff {
            let grouped = notes.filter { $0.rhythm?.groups.isEmpty == false }
            if grouped.contains(where: { $0.hand == .right && $0.rhythm?.groups.first?.above != false }) {
                top += 1.55
            }
            if grouped.contains(where: { $0.hand == .left && $0.rhythm?.groups.first?.above != true }) {
                bottom += 1.55
            }
            if grouped.contains(where: { $0.hand == .right && $0.rhythm?.groups.first?.above == false }) {
                innerA += 1.6
            }
            if grouped.contains(where: { $0.hand == .left && $0.rhythm?.groups.first?.above == true }) {
                innerB += 1.6
            }
        }
        let margin = labels ? 3.1 : 2.45
        let inside = innerA + innerB + 1.9
        let total = top + bottom + inside + margin * 2
        let stepSize = min(preferred, max(0.5, height / total))
        spacing = stepSize
        let extra = max(0, height - total * stepSize)
        upper = extra * 0.30 + (top + margin) * stepSize
        lower = height - (extra * 0.30 + (bottom + margin) * stepSize)
        let base = start
        let finish = end
        let marks = rests.filter { $0.beat >= base && $0.beat < finish }
        // Preserve explicit rests, including a silent voice under a held
        // note. For a scan, blank time alone is not proof of a rest.
        var silent = marks.filter { $0.hidden != true }
        for hand in [Hand.right, .left] where lesson.systems == nil {
            var occupied = (byStaff[hand] ?? []).map { ($0.beat, $0.beat + $0.length) }
            occupied += marks.filter { $0.hand == hand }.map { ($0.beat, $0.beat + $0.length) }
            for short in lesson.shortBars ?? [] where short.bar > first && short.bar <= first + count {
                let left = Double((short.bar - 1) * lesson.meter)
                let right = left + Double(lesson.meter)
                occupied.append(short.pickup ? (left, right - short.beats) : (left + short.beats, right))
            }
            for bar in first..<(first + count) {
                let begin = Double(bar * lesson.meter)
                let finish = begin + Double(lesson.meter)
                var cursor = begin
                var union = occupied.filter { $0.1 > begin && $0.0 < finish }.sorted { $0.0 < $1.0 }
                union.append((finish, finish))
                for interval in union {
                    let gap = interval.0 - cursor
                    if gap > 0.0002 {
                        if abs(gap - Double(lesson.meter)) < 0.0001 {
                            silent.append(RestMark(beat: cursor, length: gap, hand: hand, fullBar: true))
                        } else {
                            let choices = [4.0, 3, 2, 1.5, 1, 0.75, 0.5, 0.375, 0.25, 0.1875, 0.125, 0.0625]
                                .map { $0 * Double(lesson.denominator) / 4 }
                            while interval.0 - cursor > 0.0002 {
                                let left = interval.0 - cursor
                                let d = choices.first(where: { $0 <= left + 0.00001 }) ?? left
                                silent.append(RestMark(beat: cursor, length: d, hand: hand))
                                cursor += d
                            }
                        }
                    }
                    cursor = max(cursor, interval.1)
                }
            }
        }
        self.rests = silent.sorted { $0.beat < $1.beat }
        var xs = [Double: Double]()
        var widths = [Double: Double]()
        var beatsMap = [Int: Set<Double>]()
        for n in notes { beatsMap[Int(floor(n.beat)), default: []].insert(n.beat) }
        for r in silent { beatsMap[Int(floor(r.beat)), default: []].insert(r.beat) }
        let atBeat = Dictionary(grouping: notes, by: \.beat)
        for i in Int(base)..<Int(finish) {
            var pointSet = beatsMap[i] ?? []
            pointSet.insert(Double(i))
            let times = pointSet.sorted()
            var weights = [(before: Double, core: Double, after: Double)]()
            for (j, t) in times.enumerated() {
                let until = j + 1 < times.count ? times[j + 1] : Double(i + 1)
                let members = atBeat[t] ?? []
                let prior = members.map { $0.graces.filter { !$0.after }.count }.max() ?? 0
                let tail = members.map { $0.graces.filter { $0.after }.count }.max() ?? 0
                let switchHere = reading.contains { $0.beat == t && $0.beat > startT }
                let head = Double(prior) * 0.28 + (switchHere ? 0.58 : 0.0)
                let behind = Double(tail) * 0.28
                weights.append((head, 0.22 + 0.78 * sqrt(max(0.01, until - t)), behind))
            }
            let total = weights.reduce(0) { $0 + $1.0 + $1.1 + $1.2 }
            let clearance = staff ? min(unit * 0.22, spacing * 1.62) : 0
            let inset = repeats.contains(i) ? clearance : 0
            let tail = endings.contains(i) ? clearance : 0
            let scale = (unit - inset - tail) / total
            var cursor = lead + (Double(i) - base) * unit + inset
            for (j, t) in times.enumerated() {
                let w = weights[j]
                let span = (w.0 + w.1 + w.2) * scale
                xs[t] = cursor + (w.0 + w.1 / 2) * scale
                widths[t] = span
                cursor += span
            }
        }
        positions = xs
        rooms = widths
        var array = [Hand: [ChordGroup]]()
        for (hand, list) in layers {
            var collection = [ChordGroup]()
            for group in list {
                let beat = group.notes[0].beat
                let next = group.next ?? finish
                let x = xs[beat] ?? lead
                let room = cap((xs[next] ?? (lead + (next - base) * unit)) - x, 1, 2 * unit)
                collection.append(
                    ChordGroup(
                        beat: beat, notes: group.notes, x: x, room: room,
                        denominator: lesson.denominator, stemUp: group.notes.first?.rhythm?.stemUp ?? group.up,
                        labelNotes: group.labelNotes))
            }
            array[hand] = collection
        }
        self.groups = array
    }
    func x(_ beat: Double) -> Double { positions[beat] ?? lead + (beat - start + 0.5) * unit }
    func cursorX(_ beat: Double) -> Double {
        if let exact = positions[beat] { return exact }
        let a = positions.keys.filter { $0 <= beat }.max() ?? start
        let b = positions.keys.filter { $0 > beat }.min() ?? end
        let left = positions[a] ?? lead
        let right = positions[b] ?? (lead + (end - start) * unit)
        return left + (right - left) * cap((beat - a) / max(0.0000001, b - a), 0, 1)
    }
    func mid(_ hand: Hand) -> Double { hand == .right ? upper : lower }
    func clef(_ hand: Hand, _ t: Double) -> StaffClef {
        clefs.last(where: { $0.hand == hand && $0.beat <= t + 0.00001 })?.clef ?? .standard(hand)
    }
    func level(_ n: StaffNote) -> Int { n.position - clef(n.hand, n.beat).middle }
    func registerNotes(_ group: ChordGroup) -> [StaffNote] {
        (group.labelNotes ?? group.notes).distinctLabels.filter { abs(level($0)) >= 10 }
    }
    func level(_ group: ChordGroup) -> Int {
        let levels = group.notes.map { level($0) }
        return (levels.min() ?? 0) + (levels.max() ?? 0)
    }

    func ordinate(_ n: StaffNote) -> Double { mid(n.hand) - Double(level(n)) * spacing * 0.5 }
    // Distinct rest symbols in concurrent voices share a horizontal
    // anchor. Leave each one on a staff line, clear of the playing voice.
    func restLevel(_ r: RestMark) -> Double {
        let peers = rests.filter { $0.hand == r.hand && $0.beat == r.beat }
            .sorted { ($0.voice ?? 0) < ($1.voice ?? 0) }
        if peers.count > 1, let i = peers.firstIndex(of: r) {
            return peers.count == 2 ? (i == 0 ? -2 : 2) : cap(Double(i * 2 - peers.count + 1), -3, 3)
        }
        let sounding = notes.filter { $0.hand == r.hand && $0.beat <= r.beat && $0.beat + $0.length > r.beat }
        guard !sounding.isEmpty else { return 0 }
        let sign = (r.voice ?? 1) % 2 == 0 ? 1.0 : -1.0
        let offsets = [2 * sign, sign, 0, -sign, -2 * sign, 3 * sign, -3 * sign]
        let levels = sounding.map { -Double(level($0)) / 2 }
        return offsets.first { z in levels.allSatisfy { abs(z - $0) > 1.48 } } ?? 3 * sign
    }
    func restPoint(_ r: RestMark) -> CGPoint {
        let full = r.fullBar == true || r.length == Double(beats)
        let px = full ? lead + (r.beat - start + r.length / 2) * unit : x(r.beat)
        let value = ValueStyle(quarters: r.length * 4 / Double(denominator), rhythm: r.rhythm)
        let shift = full || value.base >= 3.98 ? -0.75 : value.base > 1.93 ? -0.25 : 0.0
        return CGPoint(x: px, y: mid(r.hand) + (staff ? restLevel(r) + shift : 0) * spacing)
    }
    func nearestRest(_ x: Double, _ y: Double) -> RestMark? {
        func distance(_ r: RestMark) -> Double {
            let p = restPoint(r)
            return hypot(p.x - x, p.y - y)
        }
        guard let r = rests.min(by: { distance($0) < distance($1) }), distance(r) <= max(11, spacing * 1.6) else {
            return nil
        }
        if let n = nearest(x, y), hypot(self.x(n.beat) - x, ordinate(n) - y) <= distance(r) { return nil }
        return r
    }
    func nearest(_ x: Double, _ y: Double) -> StaffNote? {
        func distance(_ note: StaffNote) -> Double {
            hypot(self.x(note.beat) - x, ordinate(note) - y)
        }
        return notes.min { distance($0) < distance($1) }
    }
    var signatureOrder: [String] {
        signature >= 0 ? ["F", "C", "G", "D", "A", "E", "B"] : ["B", "E", "A", "D", "G", "C", "F"]
    }
    func signatureAlter(_ letter: String, at beat: Double) -> Int {
        let fifths = keyChanges.last(where: { $0.beat(beats) <= beat + 0.00001 })?.fifths ?? signature
        let order = fifths >= 0 ? ["F", "C", "G", "D", "A", "E", "B"] : ["B", "E", "A", "D", "G", "C", "F"]
        return order.prefix(abs(fifths)).contains(letter) ? (fifths > 0 ? 1 : -1) : 0
    }
}
struct ValueStyle {
    let quarters: Double
    var rhythm: Rhythm? = nil
    var written: Rhythm? {
        if let rhythm, abs(rhythm.elapsed.quarters - quarters) < 0.0001 { return rhythm }
        return nil
    }
    var dots: Int { written?.dots ?? NoteUnit.matching(quarters: quarters)?.1 ?? 0 }
    var dotted: Bool { dots > 0 }
    var base: Double { written?.unit?.quarters ?? quarters / (2 - pow(0.5, Double(dots))) }
    var flags: Int {
        if let unit = written?.unit { return max(0, unit.power) }
        return base >= 0.98 ? 0 : base >= 0.49 ? 1 : base >= 0.24 ? 2 : base >= 0.12 ? 3 : 4
    }
    var open: Bool { base >= 1.95 }
    var stem: Bool { base < 3.95 }
}
extension Array where Element == StaffNote {
    /// Same printed name on two stems still needs two selectable events.
    /// Only the caption shares its text; keep octaves and spelling intact.
    var distinctLabels: [StaffNote] {
        guard count > 1 else { return self }
        var seen = Set<String>()
        return filter { seen.insert($0.printedName).inserted }
    }
}

/// Lay out optional captions using the actual rendered text width. The
/// marker positions and the shared time grid are never moved to fit text.
struct StaffCaption {
    let x: Double
    let width: Double
    let priority: Int

    static func positions(
        _ items: [StaffCaption], within bounds: ClosedRange<Double>,
        reserved: [ClosedRange<Double>]
    ) -> [Int: Double] {
        var ink = IndexSet()
        func interval(_ lo: Double, _ hi: Double) -> Range<Int> {
            max(0, Int(floor(lo)))..<max(0, Int(ceil(hi)))
        }
        for range in reserved { ink.insert(integersIn: interval(range.lowerBound, range.upperBound)) }
        let ranks = items.indices.sorted {
            items[$0].priority == items[$1].priority ? $0 < $1 : items[$0].priority > items[$1].priority
        }
        var locations = [Int: Double]()
        for i in ranks {
            let a = items[i]
            let half = a.width * 0.5 + 1
            guard bounds.upperBound - bounds.lowerBound >= 2 * half else { continue }
            let x = cap(a.x, bounds.lowerBound + half, bounds.upperBound - half)
            let span = interval(x - half, x + half)
            if ink.intersects(integersIn: span) { continue }
            ink.insert(integersIn: span)
            locations[i] = x
        }
        return locations
    }
}

struct ChordGroup {
    let beat: Double
    let notes: [StaffNote]
    let x: Double
    let room: Double
    let denominator: Int
    var stemUp: Bool? = nil
    var labelNotes: [StaffNote]? = nil
    var hand: Hand { notes[0].hand }

    var value: ValueStyle {
        let head = notes.min { $0.length < $1.length }
        return ValueStyle(quarters: (head?.length ?? 1) * 4 / Double(denominator), rhythm: head?.rhythm)
    }
    func label(compact: Bool) -> String {
        let notes = (labelNotes ?? self.notes).distinctLabels
        guard !notes.isEmpty else { return "" }
        if notes.count > 1 {
            let full = notes.map { solfege[$0.pitch % 12] }.joined(separator: "·")
            let short = notes.map { digits[$0.pitch % 12] }.joined(separator: "·")
            if room >= Double(full.count) * 6.7 { return full }
            return room >= Double(short.count) * 5.5 ? short : ""
        }
        let n = notes[0]
        let syllable = solfege[n.pitch % 12]
        if n.finger > 0 && room >= 37 && !compact { return "\(n.finger) · " + syllable }
        if n.finger > 0 && room < 34 { return String(n.finger) }
        return room > 17 ? syllable : ""
    }
}

/// Simultaneous layers share an x coordinate, but a whole-note chord
/// cannot inherit the stem, beams, or flags of a second moving voice.
private struct VoiceLayer {
    let notes: [StaffNote]
    let next: Double?
    let up: Bool?
    let labelNotes: [StaffNote]?
    private struct Key: Hashable {
        let voice: Int
        let length: Double
    }
    static func split(_ notes: [StaffNote], staff: Bool) -> [VoiceLayer] {
        let grouped = Dictionary(grouping: notes, by: \.beat)
        let times = grouped.keys.sorted()
        var held = [StaffNote]()
        var output = [VoiceLayer]()
        for (i, t) in times.enumerated() {
            let all = grouped[t]!.sorted { $0.position < $1.position }
            let next = i + 1 < times.count ? times[i + 1] : nil
            if !staff {
                output.append(.init(notes: all, next: next, up: nil, labelNotes: nil))
                continue
            }
            held.removeAll { $0.beat + $0.length <= t + 0.00001 }
            let ranks = Dictionary(grouping: all) { Key(voice: $0.voice, length: $0.length) }.values
                .sorted {
                    if $0[0].pitch != $1[0].pitch { return $0[0].pitch < $1[0].pitch }
                    if $0[0].voice != $1[0].voice { return $0[0].voice < $1[0].voice }
                    return $0[0].length > $1[0].length
                }
            for (j, part) in ranks.enumerated() {
                var up: Bool?
                if ranks.count > 1 {
                    up = j >= ranks.count / 2
                } else if !held.isEmpty {
                    let z = part.first!.position + part.last!.position
                    let other = held.map(\.position)
                    up = z >= (other.min()! + other.max()!)
                }
                output.append(
                    .init(notes: part, next: next, up: up, labelNotes: ranks.count == 1 ? nil : j == 0 ? all : []))
            }
            held += all
        }
        return output
    }
}

/// Beam consecutive attacks in each voice. Mixed eighths and sixteenths
/// share the primary beam. Isolated shorter values get partial beams.
struct BeamLayout {
    let up: Bool
    let y: Double
    let next: CGPoint?
    let flags: Int
    let hooks: Range<Int>
    let hookLength: Double
    private static func joined(_ a: ChordGroup, _ b: ChordGroup, level: Int, fallback: Bool) -> Bool {
        let from = a.value.written?.beam(level)
        let to = b.value.written?.beam(level)
        if from != nil || to != nil { return from?.toRight == true && to?.toLeft == true }
        if level == 1 {
            let left = a.value.written?.groups.last
            let right = b.value.written?.groups.last
            if left != nil || right != nil {
                return left?.id == right?.id && a.value.written?.stemUp == b.value.written?.stemUp
            }
        }
        return fallback
    }
    private static func depth(_ a: ChordGroup?, _ b: ChordGroup?) -> Int {
        guard let a, let b else { return 0 }
        let maxLevel = min(a.value.flags, b.value.flags)
        var n = 0
        while n < maxLevel && joined(a, b, level: n + 1, fallback: true) { n += 1 }
        return n
    }
    static func groups(_ notes: [ChordGroup], _ map: LineMap) -> [Int: BeamLayout] {
        var beams = [Int: BeamLayout]()
        let s = map.spacing
        let compound = map.denominator == 8 && [6, 9, 12].contains(map.beats)
        let step = compound ? 3.0 : 1.0
        let lanes = Dictionary(grouping: notes.indices, by: { notes[$0].notes[0].voice })
        for lane in lanes.values {
            var i = 0
            while i < lane.count {
                let first = notes[lane[i]]
                if first.value.flags == 0 {
                    i += 1
                    continue
                }
                let end = (floor(first.beat / step) + 1) * step
                var j = i + 1
                var forced = first.stemUp
                while j < lane.count {
                    let entry = notes[lane[j]]
                    let last = notes[lane[j - 1]]
                    guard joined(last, entry, level: 1, fallback: entry.beat < end - 0.0001), entry.value.flags > 0,
                        abs(entry.beat - last.beat - last.notes[0].length) < 0.003,
                        forced == nil || entry.stemUp == nil || entry.stemUp == forced
                    else { break }
                    forced = forced ?? entry.stemUp
                    j += 1
                }
                if j - i >= 2 {
                    let members = lane[i..<j].flatMap { notes[$0].notes }
                    let up = forced ?? (members.reduce(0) { $0 + map.level($1) } < 0)
                    let sign = up ? 1.0 : -1.0
                    let addresses = members.map { map.ordinate($0) }
                    let y = (up ? addresses.min()! : addresses.max()!) - sign * s * 2.83
                    for k in i..<j {
                        let item = notes[lane[k]]
                        let previous = k == i ? nil : notes[lane[k - 1]]
                        let forward = k == j - 1 ? nil : notes[lane[k + 1]]
                        let next = forward.map { CGPoint(x: $0.x + sign * s * 0.582, y: y) }
                        let count = item.value.flags
                        let right = depth(item, forward)
                        let left = depth(previous, item)
                        let dx = (forward?.x ?? previous!.x) - item.x
                        let hook = item.value.written?.beam(max(left, right) + 1)
                        let backward = hook == .backward || (hook != .forward && dx < 0)
                        let length = min(abs(dx) * 0.42, 1.48 * s) * (backward ? -1.0 : 1.0)
                        beams[lane[k]] = BeamLayout(
                            up: up, y: y, next: next, flags: right, hooks: max(left, right)..<count,
                            hookLength: length)
                    }
                }
                i = j
            }
        }
        return beams
    }
}

/// Numbers and brackets follow the semantic span, independently of the
/// number of primary beams. This also covers chords, rests and line breaks.
struct TupletLayout {
    let mark: TupletMark
    let x0: Double
    let x1: Double
    let y: Double
    let above: Bool
    let bracket: Bool
    let starts: Bool
    let ends: Bool
    let first: Double
    let last: Double

    var label: String {
        guard starts else { return "" }
        switch mark.display {
        case .none: return ""
        case .actual: return String(mark.ratio.actual)
        case .both: return mark.ratio.label
        }
    }
    private struct Point {
        let mark: TupletMark
        let beat: Double
        let x: Double
        let top: Double
        let bottom: Double
        let up: Bool?
        let joined: Bool
        let depth: Int
    }
    static func groups(_ map: LineMap, hand: Hand, beams: [Int: BeamLayout]) -> [TupletLayout] {
        let s = map.spacing
        let mid = map.mid(hand)
        var events = [Int: [Point]]()
        for (index, chord) in (map.groups[hand] ?? []).enumerated() {
            guard let value = chord.value.written, !value.groups.isEmpty else { continue }
            let stem = beams[index]
            let up = stem?.up ?? chord.stemUp ?? (map.level(chord) < 0)
            let ys = chord.notes.map(map.ordinate)
            let top = ys.min() ?? mid
            let bottom = ys.max() ?? mid
            let tip = stem?.y ?? (up ? top - s * 3.04 : bottom + s * 3.04)
            for (depth, m) in value.groups.enumerated() {
                events[m.id, default: []]
                    .append(
                        Point(
                            mark: m, beat: chord.beat, x: chord.x,
                            top: up ? tip : top - s * 0.5, bottom: up ? bottom + s * 0.5 : tip, up: up,
                            joined: stem?.next != nil, depth: depth))
            }
        }
        for r in map.rests where r.hand == hand {
            guard let rhythm = r.rhythm, rhythm.matches(r.length, denominator: map.denominator) else { continue }
            let p = map.restPoint(r)
            for (depth, m) in rhythm.groups.enumerated() {
                events[m.id, default: []]
                    .append(
                        Point(
                            mark: m, beat: r.beat, x: p.x,
                            top: p.y - s * 1.6, bottom: p.y + s * 1.6, up: nil, joined: false, depth: depth))
            }
        }
        var result = [TupletLayout]()
        for entries in events.values {
            let v = entries.sorted { $0.beat < $1.beat }
            guard let first = v.first, let last = v.last else { continue }
            let mark = first.mark
            let above = mark.above ?? v.compactMap(\.up).first ?? (hand == .right)
            let direction = above ? -1.0 : 1.0
            let outer = above ? min(mid - 2.35 * s, v.map(\.top).min()!) : max(mid + 2.35 * s, v.map(\.bottom).max()!)
            let nested = Double(first.depth)
            let y = cap(outer + direction * s * (1.07 + nested * 1.4), 6.0, map.height - 6)
            let lineStart = map.lead
            let lineEnd = map.lead + (map.end - map.start) * map.unit
            let x0 = mark.start ? max(lineStart, first.x - 0.54 * s) : lineStart
            let x1 = last.mark.stop ? min(lineEnd, last.x + 0.54 * s) : lineEnd
            let bracket = mark.bracket ?? (v.count < 2 || v.dropLast().contains { !$0.joined })
            result.append(
                .init(
                    mark: mark, x0: x0, x1: x1, y: y, above: above, bracket: bracket,
                    starts: mark.start, ends: last.mark.stop, first: first.beat, last: last.beat))
        }
        return result.sorted { $0.first == $1.first ? $0.mark.id < $1.mark.id : $0.first < $1.first }
    }
}
