import CoreGraphics
import Foundation
import PDFKit

/// Read only what was actually printed. Missing registration marks, unsupported
/// systems or ambiguous polyphony must never silently turn into a clean score.
struct VectorDecoder {
    var lesson: Lesson
    var bars = 0
    var notes = [StaffNote]()
    var rests = [RestMark]()
    var clefs = [ClefChange]()
    var keys = [KeyChange]()
    var navigation = [NavigationMark]()
    var systems = [SourceLine]()
    var short = [ShortBar]()
    var doubt = Set<Int>()
    var reasons = [Int: String]()
    var shortUncertain = Set<Int>()
    var pedals = [PedalSign]()
    var currentKey = 0
    var patterns = [Hand: Set<EngravedTuplets.Pattern>]()
    struct Continuation {
        let index: Int
        let above: Bool
        var height: Double
    }
    var priorEndpoints = [Continuation]()
    var serial = 0
    var firstPage = 1
    var suppliedMeter: Bool = false
    init(title: String, firstPage: Int = 1) {
        lesson = Lesson(title: title, caption: "", tempo: Lesson.initialPracticeTempo, targets: [])
        lesson.referenceID = UUID().uuidString
        self.firstPage = firstPage
    }
    static func read(_ url: URL, first: Int, last: Int) throws -> Lesson? {
        guard let file = CGPDFDocument(url as CFURL), first >= 1, last >= first, last <= file.numberOfPages else {
            return nil
        }
        var engine = VectorDecoder(title: url.deletingPathExtension().lastPathComponent, firstPage: first)
        // The time signature is generally only reprinted when it changes.
        if first > 1, let firstSheet = file.page(at: 1), let ink = PrintedPage.read(firstSheet),
            let signature = PrintedGeometry(ink)?.signature()
        {
            engine.lesson.meter = signature.0
            engine.lesson.denominator = signature.1
            engine.suppliedMeter = true
        }
        for page in first...last {
            try Task.checkCancellation()
            guard let pdf = file.page(at: page), let ink = PrintedPage.read(pdf), let geometry = PrintedGeometry(ink)
            else { return nil }
            guard engine.append(geometry, page: page) else { return nil }
        }
        if first == 1, let text = PDFDocument(url: url)?.page(at: 0)?.string {
            engine.lesson.tempoWord =
                text.prefix(480).split(whereSeparator: \.isNewline).prefix(12)
                .compactMap { TempoMark.term(String($0)) }.first
        }
        return engine.finish()
    }
    mutating func finish() -> Lesson? {
        guard !notes.isEmpty, bars > 0, bars <= 1400, notes.count <= 50000 else { return nil }
        // Some printed upbeat passages are split across a double barline.
        // Keep their actual durations when both staves agree on both sides.
        for (left, right) in zip(short, short.dropFirst())
        where left.bar + 1 == right.bar && abs(left.beats + right.beats - Double(lesson.meter)) < 0.0001 {
            shortUncertain.remove(left.bar)
            shortUncertain.remove(right.bar)
        }
        doubt.formUnion(shortUncertain)
        lesson.barCount = bars
        lesson.addNavigation(navigation)
        lesson.engraved = notes.sorted(by: StaffNote.order)
        lesson.restMarks = rests.sorted { $0.beat < $1.beat }
        lesson.sourceFirst = firstPage
        lesson.sourceTurn = 0
        lesson.clefs = clefs.sorted { $0.beat < $1.beat }
        lesson.keyChanges = keys
        lesson.shortBars = short.isEmpty ? nil : short
        lesson.pedalSigns = pedals.isEmpty ? nil : pedals.sorted { $0.beat < $1.beat }
        lesson.systems = systems
        for endpoint in priorEndpoints {
            let bar = 1 + Int(notes[endpoint.index].beat) / lesson.meter
            reasons[bar] = "连线延伸到了所选页之外，需核对下一行"
        }
        doubt.formUnion(reasons.keys)
        lesson.reviewReasons = reasons.isEmpty ? nil : reasons
        lesson.checkBars = doubt.sorted()
        lesson.verifiedBars = (1...bars).filter { !doubt.contains($0) }
        if !suppliedMeter { lesson.warnings.append("没有读到起始拍号。按前几小节的时值估计，请对照原谱确认。") }
        if !doubt.isEmpty {
            lesson.warnings.append("有 \(doubt.count) 小节时值或声部待核对，建议对照原谱。")
        }
        if notes.contains(where: { !(36...96).contains($0.pitch) }) {
            lesson.warnings.append("部分音符超出 CT-S300 的默认音域。")
        }
        lesson.caption = "矢量谱 · \(bars) 小节 · \(notes.count) 个音"
        return lesson
    }
    mutating func append(_ page: PrintedGeometry, page number: Int) -> Bool {
        if bars == 0 {
            if let pair = page.signature() {
                lesson.meter = pair.0
                lesson.denominator = pair.1
                suppliedMeter = true
            } else if !suppliedMeter {
                let row = page.systems[0]
                let line = InkStaff(page, row, .right)
                let totals = zip(row.edge, row.edge.dropFirst())
                    .map { a, b in
                        line.events(a, b).filter { !$0.small }.reduce(0.0) { $0 + $1.duration }
                    }
                let most = median(totals)
                if (1...8).contains(most), most.rounded() == most { lesson.meter = Int(most) }
            }
            if let tempo = Self.startTempo(page.marks, top: page.systems[0].top) { lesson.adoptTempo(tempo) }
        } else {
            lesson.sourcePages.append(bars + 1)
        }
        let before = notes.count
        let restCount = rests.count
        let octaves = page.octaves()
        let arcs = page.arcsBySystem()
        for row in page.systems {
            var source = SourceLine(
                page: number, top: row.cropTop / page.height, bottom: row.cropBottom / page.height,
                staffTop: (row.top - 2) / page.height, staffBottom: (row.bottom + 2) / page.height,
                left: max(0, (row.left - 2.3) / page.width), right: min(1, (row.right + 0.8) / page.width),
                aspect: page.height / page.width, measures: [])
            let pair = [InkStaff(page, row, .right), InkStaff(page, row, .left)]
            var anchors = [Anchor]()
            var rowGraces = [Anchor]()
            var restHolds = [CGPoint]()
            let firstBar = bars + 1
            let travel = page.marks.filter {
                ($0.code == 0xe1e7 || (0xe040...0xe04f).contains($0.code)) && $0.y >= row.cropTop
                    && $0.y < row.cropBottom
            }
            for (a, b) in zip(row.edge, row.edge.dropFirst()) {
                if bars >= 1400 || notes.count > 50000 { return false }
                let meter = Double(lesson.meter)
                let factor = Double(lesson.denominator) / 4
                let capacity = meter / factor
                let base = Double(bars) * meter
                bars += 1
                var lists = pair.map { $0.events(a, b) }
                if !travel.isEmpty {
                    navigation += Self.printedNavigation(
                        travel, row: row, bar: bars, from: a, to: b, events: lists.flatMap { $0 })
                }
                let sharedHeads = SharedHead.split(&lists, staff: pair)
                var lengths = (0...1)
                    .map { j in time(&lists[j], capacity: capacity, staff: pair[j], left: a, right: b) }
                for item in lists.flatMap({ $0 }) {
                    guard let r = item.rhythm, let group = r.groups.first, let unit = r.normalUnit else { continue }
                    if group.evidence == .numeral {
                        patterns[item.hand, default: []].insert(.init(ratio: group.ratio, unit: unit))
                    } else if group.evidence == .inferred {
                        reasons[bars] = "原谱省略连音数字，按符杠和拍长推定为 \(group.ratio.label)，请核对分组"
                    }
                }
                let shared = reconcile(&lists, lengths: &lengths, capacity: capacity, beams: page.beams)
                for overlay in sharedHeads { overlay.restore(&lists, lengths: &lengths) }
                var lead = 0.0
                if !shared && lengths[0] > 0 && abs(lengths[0] - lengths[1]) < 0.001 && lengths[0] < capacity - 0.001
                {
                    let pickup = bars == 1
                    if pickup { lead = meter - lengths[0] * factor }
                    short.append(ShortBar(bar: bars, beats: lengths[0] * factor, pickup: pickup))
                    if !pickup
                        && !pair[0].marks
                            .contains(where: {
                                $0.code == 0xe044 && abs($0.x - a) < 10 || $0.code == 0xe044 && abs($0.x - b) < 7
                            })
                    {
                        shortUncertain.insert(bars)
                    }
                } else if !shared && lengths.contains(where: { abs($0 - capacity) > 0.002 }) {
                    doubt.insert(bars)
                }
                let allKeys = readKeys(pair, a, b, events: lists.flatMap { $0 }, factor: factor, lead: lead)
                func location(_ g: PrintGlyph) -> SourceAnchor {
                    .init(
                        page: number, x: cap(g.center / page.width, 0, 1), y: cap(g.y / page.height, 0, 1),
                        span: g.size * 0.3 / page.width)
                }
                var slots = [Double: [Double]]()
                for j in 0...1 {
                    let line = pair[j]
                    let list = lists[j]
                    let shifts = octaves.filter { $0.staff == row.id + j && $0.left < b && ($0.right ?? 10000) > a }
                    let length = lengths[j]
                    if shared, let first = list.first, let last = list.last {
                        // These are layout gaps for a single voice moving
                        // between staves, never additional written rests.
                        if first.beat > 0.001 {
                            rests.append(
                                RestMark(beat: base, length: first.beat * factor, hand: line.hand, hidden: true))
                        }
                        if last.end < capacity - 0.001 {
                            rests.append(
                                RestMark(
                                    beat: base + last.end * factor, length: (capacity - last.end) * factor,
                                    hand: line.hand, hidden: true))
                        }
                    }
                    // Preserve relative order in a voice that needs review. Do
                    // not lose its final notes at the next barline.
                    let correction = length > capacity + 0.001 ? capacity / length : 1.0
                    var held = [Int: Int]()
                    var grace = [(GraceNote, PrintGlyph)]()
                    var lastIndex: Int?
                    var consumed = Set<Double>()
                    let printed = line.glyphs.filter { g in
                        g.x >= a - 0.02 && g.x < b - 0.02 && g.alteration != nil
                            && !allKeys.used.contains(where: { abs($0 - g.x) < 0.08 })
                    }
                    var activeKey = allKeys.initial
                    for ev in list {
                        let signature = allKeys.changes.last(where: { $0.x < ev.x })?.fifths ?? allKeys.initial
                        if activeKey != signature {
                            held.removeAll()
                            activeKey = signature
                        }
                        let correction =
                            ev.hand == line.hand
                            ? correction : (lengths[1 - j] > capacity + 0.001 ? capacity / lengths[1 - j] : 1.0)
                        let t = cap((ev.beat * correction * factor + lead).roundedToTick, 0, meter - 1 / 10080)
                        let length = min(meter - t, max(1 / 10080, (ev.duration * correction * factor).roundedToTick))
                        let onset = (base + t).roundedToTick
                        if !ev.small { slots[t, default: []].append(ev.x / page.width) }
                        let clef = line.clef(ev.x)
                        let previousClef = clefs.last(where: { $0.hand == line.hand })?.clef
                        if previousClef != clef {
                            clefs.append(.init(beat: previousClef == nil ? 0 : onset, hand: line.hand, clef: clef))
                        }
                        if ev.rest {
                            var mark = RestMark(beat: onset, length: length, hand: line.hand, voice: ev.voice)
                            mark.anchor = location(ev.glyphs[0])
                            mark.rhythm = ev.rhythm
                            if ev.glyphs[0].code == 0xe4e3 && length == meter { mark.fullBar = true }
                            if let f = line.glyphs.first(where: {
                                (0xe4c0...0xe4c9).contains($0.code) && abs($0.x + 1.1 - ev.x) < 1.45
                                    && !restHolds.contains(CGPoint(x: $0.x, y: $0.y))
                            }) {
                                mark.fermata = f.code % 2 == 0
                                restHolds.append(.init(x: f.x, y: f.y))
                            }
                            rests.append(mark)
                            continue
                        }
                        for glyph in ev.glyphs {
                            let raw = (line.mid - glyph.y) * 2
                            if abs(raw.rounded() - raw) > 0.15 { doubt.insert(bars) }
                            let level = clef.middle + Int(raw.rounded())
                            guard (0...75).contains(level) else { return false }
                            let letter = level % 7
                            let natural = [0, 2, 4, 5, 7, 9, 11][letter] + 12 * (level / 7)
                            let written = ["C", "D", "E", "F", "G", "A", "B"][letter]
                            let accidental = printed.last(where: { g in
                                g.x < glyph.x - 0.04 && glyph.x - g.x < 3.1 && abs(g.y - glyph.y) < 0.12
                                    && !consumed.contains(g.x + g.y * 1000)
                                    && !line.glyphs.contains(where: {
                                        $0.isHead && $0.x > g.x && $0.x < glyph.x - 0.26 && abs($0.y - glyph.y) < 0.08
                                    })
                            })
                            var cancellation = false
                            if let acc = accidental, let v = acc.alteration {
                                // In older engravings a single sharp after a
                                // double sharp can be printed as natural + sharp.
                                if abs(v) == 1,
                                    let reset = printed.last(where: {
                                        $0.alteration == 0 && (0.38...1.34).contains(acc.x - $0.x)
                                            && abs($0.y - acc.y) < 0.08 && !consumed.contains($0.x + $0.y * 1000)
                                    })
                                {
                                    consumed.insert(reset.x + reset.y * 1000)
                                    cancellation = true
                                }
                                held[level] = v
                                consumed.insert(acc.x + acc.y * 1000)
                            }
                            let keyOrder = activeKey >= 0 ? [3, 0, 4, 1, 5, 2, 6] : [6, 2, 5, 1, 4, 0, 3]
                            let alt =
                                held[level]
                                ?? (keyOrder.prefix(abs(activeKey)).contains(letter) ? (activeKey > 0 ? 1 : -1) : 0)
                            let shift = shifts.last(where: {
                                $0.left <= glyph.x + 0.13 && ($0.right ?? 10000) > glyph.x
                            })
                            if let shift, shift.right == nil { doubt.insert(bars) }
                            let p = natural + alt + (shift?.right == nil ? 0 : shift!.semitones)
                            guard (0...127).contains(p) else { return false }
                            if ev.small {
                                let slash =
                                    ev.flags == 0
                                    || line.marks.contains(where: {
                                        ($0.code == 0xe563 || $0.code == 0xe564) && abs($0.x - glyph.x) < 1.5
                                    })
                                grace.append(
                                    (
                                        .init(
                                            pitch: p, slash: slash, flags: max(ev.flags, 1), spelling: written,
                                            accidental: alt, showAccidental: accidental != nil), glyph
                                    ))
                                continue
                            }
                            let finger =
                                Int(
                                    line.marks
                                        .filter { g in
                                            (49...53).contains(g.code) && abs(g.x - glyph.x - 0.28) < 0.5
                                                && abs(g.y - glyph.y) < 6
                                        }
                                        .min(by: { abs($0.y - glyph.y) < abs($1.y - glyph.y) })?
                                        .code ?? 48) - 48
                            var n = StaffNote(beat: onset, key: Target(p, finger, length), hand: ev.hand)
                            n.voice = ev.voice
                            n.anchor = location(glyph)
                            n.rhythm = ev.rhythm
                            n.spelling = written
                            n.accidental = alt
                            n.printedAccidental = accidental == nil ? nil : true
                            n.cancelBeforeAlteration = cancellation ? true : nil
                            if !grace.isEmpty {
                                n.changeSymbols { $0.graces = grace.map(\.0) }
                                for (idx, entry) in grace.enumerated() {
                                    let g = entry.1
                                    rowGraces.append(
                                        Anchor(
                                            index: notes.count, x: g.center, y: g.y, hand: line.hand, stemUp: true,
                                            cue: idx)
                                    )
                                }
                                grace.removeAll()
                            }
                            anchors.append(
                                Anchor(
                                    index: notes.count, x: glyph.center, y: glyph.y, hand: line.hand,
                                    stemUp: ev.stemUp))
                            lastIndex = notes.count
                            notes.append(n)
                        }
                    }
                    if printed.contains(where: { !consumed.contains($0.x + $0.y * 1000) }) { doubt.insert(bars) }
                    if let lastIndex, !grace.isEmpty {
                        let count = notes[lastIndex].graces.count
                        for (idx, entry) in grace.enumerated() {
                            rowGraces.append(
                                .init(
                                    index: lastIndex, x: entry.1.center, y: entry.1.y, hand: line.hand, stemUp: true,
                                    cue: count + idx))
                        }
                        notes[lastIndex]
                            .changeSymbols { v in
                                v.graces += grace.map {
                                    var g = $0.0
                                    g.after = true
                                    return g
                                }
                            }
                    } else if !grace.isEmpty {
                        doubt.insert(bars)
                    }
                }
                let events = slots.keys.sorted().map { t in SourceSlot(beat: t, x: median(slots[t]!)) }
                source.measures.append(.init(bar: bars, left: a / page.width, right: b / page.width, slots: events))
            }
            systems.append(source)
            guard anchors.count <= 2000 else { return false }
            attach(page, row, anchors, rowGraces, first: firstBar, restHolds: restHolds, arcs: arcs[row.id] ?? [])
        }
        let full = page.marks.filter { $0.isHead && $0.size >= 3.3 }.count
        let cues = notes.dropFirst(before).reduce(0) { $0 + $1.graces.count }
        let silent = rests.dropFirst(restCount).filter { $0.hidden != true }.count
        guard full == notes.count - before,
            cues == page.marks.filter({ $0.isHead && $0.size < 3.3 }).count,
            silent == page.marks.filter({ $0.isRest }).count
        else { return false }
        return full + silent > 0
    }
    /// A beam actually touching stems on both staves is strong evidence
    /// for one continuous voice. Mere proximity is insufficient.
    mutating func reconcile(
        _ lists: inout [[PrintedEvent]], lengths: inout [Double], capacity: Double, beams: [InkBeam]
    ) -> Bool {
        if let first = lists[0].first, let second = lists[1].first,
            abs(lengths[0] + lengths[1] - capacity) < 0.001, lengths[0] > 0, lengths[1] > 0
        {
            let earlier = first.x < second.x ? 0 : 1
            let later = 1 - earlier
            if let tail = lists[earlier].last, let head = lists[later].first, tail.x < head.x,
                let a = tail.stem, let b = head.stem, tail.flags > 0, head.flags > 0,
                beams.contains(where: { q in
                    q.x0 <= a.x + 0.1 && q.x1 >= b.x - 0.1 && abs(q.at(a.x) - (tail.stemUp ? a.top : a.bottom)) < 0.48
                        && abs(q.at(b.x) - (head.stemUp ? b.top : b.bottom)) < 0.48
                })
            {
                for k in lists[later].indices { lists[later][k].beat += lengths[earlier] }
                return true
            }
        }
        // A hidden gap in a secondary voice can put it ahead of the main
        // voice. Re-anchor a common column only when both other endpoints
        // agree and the new span cannot overlap its neighbours.
        for j in 0...1 where abs(lengths[1 - j] - capacity) < 0.001 {
            let other = lists[1 - j].filter { !$0.small && !$0.rest }
            for k in lists[j].indices {
                let e = lists[j][k]
                guard !e.small, !e.rest, let ref = other.first(where: { abs($0.x - e.x) < 0.18 }),
                    abs(ref.beat - e.beat) > 0.002
                else { continue }
                let end = ref.beat + e.duration
                let same = lists[j]
                    .contains { v in
                        !v.small && v.voice != e.voice && abs(v.x - e.x) < 0.18 && abs(v.beat - ref.beat) < 0.002
                    }
                if same && end <= capacity + 0.001 && abs(ref.beat - e.beat) <= 0.51
                    && !lists[j].indices
                        .contains(where: { i in
                            let v = lists[j][i]
                            return i != k && !v.small && v.voice == e.voice && v.beat < end - 0.001
                                && v.end > ref.beat + 0.001
                        })
                {
                    lists[j][k].beat = ref.beat
                    lengths[j] = lists[j].filter { !$0.small }.map(\.end).max() ?? 0
                } else {
                    doubt.insert(bars)
                }
            }
        }
        return false
    }
    /// Read simultaneous signatures on both staves in the circle-of-fifths
    /// order, including cancellations, mid-measure changes and courtesy signs.
    mutating func readKeys(
        _ pair: [InkStaff], _ a: Double, _ b: Double, events: [PrintedEvent], factor: Double, lead: Double
    )
        -> (initial: Int, changes: [(x: Double, fifths: Int)], used: [Double])
    {
        let startsRow = a == pair[0].row.left
        let regular = events.filter { !$0.small }
        let first = events.map(\.x).min() ?? b
        var initial = startsRow ? 0 : currentKey
        var changes = [(x: Double, fifths: Int)]()
        var used = [Double]()
        let possible = pair[0].glyphs
            .filter { g in
                g.x >= a - 0.02 && g.x < b - 0.02 && g.alteration != nil && abs(g.y - pair[0].mid) < 3.01
            }
        func letter(_ g: PrintGlyph, _ staff: InkStaff) -> Int? {
            let offset = (staff.mid - g.y) * 2
            if abs(offset - offset.rounded()) > 0.12 { return nil }
            return (staff.clef(g.x).middle + Int(offset.rounded())) % 7
        }
        var groups = [[PrintGlyph]]()
        for g in possible {
            guard let change = g.alteration, abs(change) <= 1, let name = letter(g, pair[0]),
                pair[1].glyphs
                    .contains(where: { h in
                        h.code == g.code && abs(h.x - g.x) < 0.08 && abs(h.y - pair[1].mid) < 3.01
                            && letter(h, pair[1]) == name
                    })
            else { continue }
            if let previous = groups.last?.last, g.x - previous.x < 1.92 {
                groups[groups.count - 1].append(g)
            } else {
                groups.append([g])
            }
        }
        for group in groups {
            let start = group[0].x
            let stop = group.last!.x
            let previous = changes.last?.fifths ?? (start < first ? currentKey : initial)
            let cancel = group.prefix(while: { $0.alteration == 0 })
            let sig = group.dropFirst(cancel.count)
            if !cancel.isEmpty && cancel.count > abs(previous) { continue }
            let size = sig.compactMap(\.alteration).reduce(0, +)
            guard abs(size) == sig.count, sig.count <= 7,
                zip(group, group.dropFirst()).allSatisfy({ $1.x - $0.x > 0.41 })
            else { continue }
            func order(_ fifths: Int) -> [Int] { fifths >= 0 ? [3, 0, 4, 1, 5, 2, 6] : [6, 2, 5, 1, 4, 0, 3] }
            guard sig.enumerated().allSatisfy({ i, g in letter(g, pair[0]) == order(size)[i] }),
                cancel.enumerated().allSatisfy({ i, g in letter(g, pair[0]) == order(previous)[i] })
            else { continue }
            let next = regular.filter { $0.x > stop }.min { $0.x < $1.x }
            if group.count == 1 && (next?.x ?? b) - stop < 2.28 { continue }
            if group.count == 1 && !startsRow && size == previous { continue }
            if stop < first {
                initial = size
            } else if let next {
                if group.count < 2 || next.beat <= 0.00001 { continue }
                let offset = (lead + next.beat * factor).roundedToTick
                if offset >= Double(lesson.meter) { continue }
                if size != previous { changes.append((stop, size)) }
            } else if b < pair[0].row.right - 0.05 || group.count < 2 {
                continue
            }
            used += group.map(\.x)
        }
        if bars == 1 {
            lesson.keySignature = initial
        } else if initial != currentKey {
            keys.append(.init(bar: bars, fifths: initial))
        }
        for item in changes {
            if let next = regular.filter({ $0.x > item.x }).min(by: { $0.x < $1.x }) {
                keys.append(.init(bar: bars, fifths: item.fifths, offset: (lead + next.beat * factor).roundedToTick))
            }
        }
        currentKey = changes.last?.fifths ?? initial
        return (initial, changes, used)
    }
    func time(_ list: inout [PrintedEvent], capacity: Double, staff: InkStaff, left: Double, right: Double) -> Double
    {
        if list.isEmpty { return 0 }
        if list.count == 1, list[0].glyphs.first?.code == 0xe4e3 { list[0].duration = capacity }
        EngravedTuplets(
            line: staff, capacity: capacity, firstID: bars * 2048 + (staff.hand == .right ? 1 : 1025),
            known: patterns[staff.hand] ?? []
        )
        .resolve(&list, left: left, right: right)
        var t = 0.0
        var ends = [Double]()
        var i = 0
        var separated = false
        let voice = staff.hand == .left ? 5 : 1
        var lastUp = 0.0
        var lastDown = 0.0
        while i < list.count {
            if list[i].small {
                list[i].beat = t
                i += 1
                continue
            }
            var j = i + 1
            while j < list.count && !list[j].small && abs(list[j].x - list[i].x) < 0.48 { j += 1 }
            if j > i + 1 && list[i..<j].contains(where: { $0.stemUp }) && list[i..<j].contains(where: { !$0.stemUp })
            {
                separated = true
            }
            // When independent voices share a printed column, advance
            // both to its onset. In particular a displaced rest must not
            // make the next chord steal a sixteenth from its neighbour.
            let aligned =
                separated && j == i + 2 && abs(list[i].x - list[i + 1].x) < 0.14
                && (list[i].rest ? list[i].y < staff.mid : list[i].stemUp)
                    != (list[i + 1].rest ? list[i + 1].y < staff.mid : list[i + 1].stemUp)
            let common = aligned ? max(t, lastUp, lastDown) : t
            for k in i..<j {
                let up = list[k].rest ? list[k].y < staff.mid : list[k].stemUp
                // Independent voices can finish at different times. A
                // shorter lower voice must not steal time from the melody.
                let start = separated ? max(common, up ? lastUp : lastDown) : t
                list[k].beat = start
                list[k].voice = voice + (separated && !up ? 1 : 0)
                if up { lastUp = list[k].end } else { lastDown = list[k].end }
                ends.append(list[k].end)
            }
            ends.removeAll { $0 <= t + 0.0001 }
            t = ends.min() ?? t
            i = j
        }
        return max(t, ends.max() ?? 0)
    }
    struct Anchor {
        var index: Int
        var x: Double
        var y: Double
        var hand: Hand
        var stemUp: Bool
        var cue: Int? = nil
    }
}

extension VectorDecoder {
    /// Only digits aligned with a metronome note count as printed tempo.
    /// Isolated catalog numbers, title text and tuplets are never candidates.
    static func startTempo(_ marks: [PrintGlyph], top: Double) -> TempoMark? {
        let units: [NoteUnit] = [
            .whole, .half, .quarter, .eighth, .sixteenth, .thirtySecond, .sixtyFourth, .oneTwentyEighth,
            .twoFiftySixth,
        ]
        for mark in marks where (0xeca2...0xecb2).contains(mark.code) && mark.y < top - 1.5 && mark.y > top - 18 {
            let nearby = marks.filter { $0.x > mark.x && $0.x < mark.x + 12 && abs($0.y - mark.y) < 1.45 }
            let digits = nearby.filter { (0x10030...0x10039).contains($0.code) }.sorted { $0.x < $1.x }
            guard (2...3).contains(digits.count), digits[0].x - mark.x < 8,
                zip(digits, digits.dropFirst())
                    .allSatisfy({ abs($1.y - $0.y) < 0.35 && (0.26...2.4).contains($1.x - $0.x) })
            else { continue }
            let dots = nearby.filter { $0.code == 0xecb7 && $0.x < digits[0].x }.count
            let number = digits.reduce(0) { $0 * 10 + $1.code - 0x10030 }
            if (15...400).contains(number) && dots <= 3 {
                return .init(source: .pdf, value: Double(number), unit: units[(mark.code - 0xeca1) / 2], dots: dots)
            }
        }
        return nil
    }
}
