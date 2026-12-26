import Foundation

extension VectorDecoder {
    /// Associate printed arcs by both endpoints. A tie has to join contiguous
    /// notes of identical pitch, not just two notes with matching letter names.
    mutating func attach(
        _ page: PrintedGeometry, _ row: PrintedSystem, _ anchors: [Anchor], _ grace: [Anchor], first: Int,
        restHolds: [CGPoint], arcs: [[CGPoint]]
    ) {
        guard !anchors.isEmpty else { return }
        let marks = page.marks.filter { m in
            if let staff = m.staff { return staff == row.id || staff == row.id + 1 }
            if m.code == 0xe566 || m.code == 0xeaa4 { return m.y >= row.top - 10.5 && m.y < row.bottom - 2 }
            return m.y >= row.lo && m.y < row.hi
        }
        func candidate(_ x: Double, _ y: Double, near limit: Double = 1.35, hand: Hand? = nil, group: [Anchor]? = nil)
            -> Anchor?
        {
            var best: Anchor?
            var minimum = Double.infinity
            for q in group ?? anchors {
                if let hand, q.hand != hand { continue }
                let a = abs(x - q.x)
                let b = abs(y - q.y)
                if a > limit || b > 8.5 { continue }
                let distance = 3.2 * a + b
                if distance < minimum {
                    minimum = distance
                    best = q
                }
            }
            return best
        }
        // A vertical string of arpeggio segments belongs to one chord.
        let arpeggios = marks.filter { $0.code == 0xeaa9 }
        for group in Dictionary(grouping: arpeggios, by: { Int(($0.x * 50).rounded()) }).values {
            let low = group.map(\.y).max()!
            let high = group.map(\.y).min()!
            guard let first = candidate(group[0].x + 1.17, (low + high) / 2, near: 1.45),
                abs(first.y - (low + high) / 2) < 3.2
            else { continue }
            for a in anchors where a.hand == first.hand && notes[a.index].beat == notes[first.index].beat {
                notes[a.index].changeSymbols { $0.signs.insert(.arpeggiate) }
            }
        }
        for g in marks {
            if restHolds.contains(.init(x: g.x, y: g.y)) && (0xe4c0...0xe4c9).contains(g.code) { continue }
            if (0xe220...0xe224).contains(g.code) {
                // Only explicit measured SMuFL glyphs. A short diagonal
                // stroke alone could equally be a flag, beam or hairpin.
                if let a = candidate(g.x + 0.52, g.y, near: 1.5), abs(a.y - g.y) < 5.5 {
                    let mark = Tremolo(kind: .single, strokes: g.code - 0xe220 + 1)
                    for peer in anchors
                    where peer.hand == a.hand && notes[peer.index].beat == notes[a.index].beat
                        && notes[peer.index].voice == notes[a.index].voice
                    {
                        notes[peer.index].changeSymbols { $0.tremolo = mark }
                    }
                }
                continue
            }
            var signs = Set<ScoreSign>()
            switch g.code {
            case 0xe4c0...0xe4c9: signs.insert(g.code % 2 == 0 ? .fermata : .invertedFermata)
            case 0xe4a0, 0xe4a1: signs.insert(.accent)
            case 0xe4ac, 0xe4ad: signs.insert(.marcato)
            case 0xe4ae, 0xe4af: signs = [.marcato, .staccato]
            case 0xe4b2, 0xe4b3: signs.insert(.detachedLegato)
            case 0xe4b4, 0xe4b5: signs = [.accent, .tenuto]
            case 0xe4bc, 0xe4bd: signs = [.marcato, .tenuto]
            case 0xe4a2, 0xe4a3: signs.insert(.staccato)
            case 0xe4a6...0xe4ab: signs.insert(.staccatissimo)
            case 0xe4a4, 0xe4a5: signs.insert(.tenuto)
            case 0xe4b0, 0xe4b1: signs = [.accent, .staccato]
            case 0xe566:
                signs.insert(.trill)
                if marks.contains(where: {
                    $0.code == 0xeaa4 && abs($0.y - g.y) < 0.9 && $0.x > g.x && $0.x < g.x + 4
                }) {
                    signs.formUnion([.trembleStart, .trembleEnd])
                }
            case 0xe567: signs.insert(.turn)
            case 0xe568: signs.insert(.invertedTurn)
            case 0xe56c: signs.insert(.upperMordent)
            case 0xe56d: signs.insert(.mordent)
            default: continue
            }
            let large = signs.contains(.trill) || signs.contains(.fermata) || signs.contains(.invertedFermata)
            let target: Hand? = large ? (abs(g.y - row.top) < abs(g.y - row.bottom) ? .right : .left) : nil
            var nearest = candidate(g.x + (large ? 0.55 : 0.2), g.y, near: large ? 2.0 : 0.84, hand: target)
            if signs.contains(.fermata) || signs.contains(.invertedFermata) {
                // Cross-staff beaming can place a hold in the upper staff
                // directly above a lower-staff endpoint.
                if nearest == nil, let v = anchors.min(by: { abs($0.x - g.x - 1.1) < abs($1.x - g.x - 1.1) }),
                    abs(v.x - g.x - 1.1) < 0.6, abs(v.y - g.y) < 20
                {
                    nearest = v
                }
            }
            guard let a = nearest else { continue }
            notes[a.index].changeSymbols { $0.signs.formUnion(signs) }
        }
        let firstX = Dictionary(grouping: anchors, by: \.hand).mapValues { $0.map(\.x).min() ?? row.left }
        var deferred = [(Int, Int, Bool)]()
        var active = priorEndpoints
        priorEndpoints = []
        var paths = [[CGPoint]]()
        var copies = [[Int]: Int]()
        func key(_ path: [CGPoint]) -> [Int] {
            [path[0].x, path[0].y, path[3].x, path[3].y, path[1].y].map { Int(($0 * 100).rounded()) }
        }
        // Grace hooks are decorations of the principal attack. Do not turn
        // the incoming slur of a grace cluster into an extra practice note.
        for path in arcs {
            let code = key(path)
            if copies[code] == nil { paths.append(path) }
            copies[code, default: 0] += 1
        }
        // Resolve in reading order, including a tied accidental that carries
        // over two barlines. PDF painting order isn't necessarily time order.
        for path in paths.sorted(by: { $0[0].x < $1[0].x }) {
            let x0 = Double(path[0].x)
            let y0 = Double(path[0].y)
            let x1 = Double(path[3].x)
            let y1 = Double(path[3].y)
            let above = (path[1].y + path[2].y) < (y0 + y1)
            let cut = x1 >= row.right - 0.8
            func endpoint(_ x: Double, _ y: Double, start: Bool) -> Anchor? {
                var best: Anchor?
                var minimum = Double.infinity
                for a in anchors {
                    let dx = (x - a.x) * (start ? 1 : -1)
                    let dy = (a.y - y) * (above ? 1 : -1)
                    guard dx > -1.44, dx < 2.0, abs(dy) < 9.5 else { continue }
                    let distance = 3.2 * abs(dx - 0.28) + abs(dy) + (dy < -0.12 ? 4.5 : 0)
                    if distance < minimum {
                        minimum = distance
                        best = a
                    }
                }
                return best
            }
            var begin = endpoint(x0, y0, start: true)
            var end = endpoint(x1, y1, start: false)
            // Chords a second apart can have their heads on opposite
            // sides of the stem. The short horizontal bow is aligned to
            // the note's staff position, not necessarily its x coordinate.
            func aligned(_ x: Double, _ y: Double, _ original: Anchor?, left: Bool) -> Anchor? {
                guard let original, abs(y1 - y0) < 0.09 else { return original }
                let target = y + (above ? 0.18 : -0.18)
                let candidates = anchors.filter {
                    $0.hand == original.hand && notes[$0.index].beat == notes[original.index].beat
                        && abs($0.y - target) < 0.13 && abs(x - $0.x) < 2.25
                        && (left ? x - $0.x : $0.x - x) > -0.49
                }
                return candidates.count == 1 ? candidates.first : original
            }
            begin = aligned(x0, y0, begin, left: true)
            end = aligned(x1, y1, end, left: false)
            if let cue = candidate(x0 - 0.1, y0, near: 0.68, group: grace), let i = cue.cue,
                !notes[cue.index].graces[i].after, abs(cue.y - y0) < 2.2,
                end?.index == cue.index || abs((begin?.x ?? -9) - x0) > 0.8
            {
                connectGrace(cue.index, i, above: above, after: false)
                continue
            }
            if let a = begin, let cue = candidate(x1, y1, near: 0.98, group: grace),
                a.index == cue.index, let i = cue.cue, notes[a.index].graces[i].after,
                abs(cue.y - y1) < 4.5
            {
                connectGrace(a.index, i, above: above, after: true)
                continue
            }
            // A dotted chord reserves horizontal space for the dot column.
            // Look farther only for a level tie ending on its exact pitch.
            if begin == nil, let b = end, abs(y0 - y1) < 0.09 {
                let start = anchors.filter { q in
                    let distance = x0 - q.x
                    let n = notes[q.index]
                    let beats = n.length * 4 / Double(lesson.denominator)
                    return q.hand == b.hand && (1.95...2.94).contains(distance)
                        && abs(q.y - y0) < 0.31 && n.position == notes[b.index].position
                        && [0.1875, 0.375, 0.75, 1.5, 3.0].contains(beats) && adjacent(n, notes[b.index])
                }
                if start.count == 1 { begin = start[0] }
            }
            // Handle a printed fragment reaching the margin before
            // considering the last nearby head. Retain every chord tone,
            // and carry a phrase through a whole intervening system.
            let startX = firstX.values.min() ?? row.left
            let crosses = cut && x0 < startX - 0.45 && x1 - x0 > 0.65 * (row.right - row.left)
            if crosses {
                if let i = active.indices.min(by: {
                    func cost(_ p: Continuation) -> Double {
                        let mid = row.middle(notes[p.index].hand)
                        return abs(y0 - mid - p.height) + (above == p.above ? 0 : 5)
                    }
                    return cost(active[$0]) < cost(active[$1])
                }) {
                    var part = active.remove(at: i)
                    part.height = y1 - row.middle(notes[part.index].hand)
                    priorEndpoints.append(part)
                }
            } else if let a = begin, cut, x1 - a.x > 1.2 {
                priorEndpoints.append(.init(index: a.index, above: above, height: y1 - row.middle(a.hand)))
            } else if let b = end, x0 < (firstX[b.hand] ?? row.left) + (begin == nil ? 0.52 : -0.45),
                let i = incoming(active, end: b, y: y0 - row.middle(b.hand), above: above)
            {
                let prior = active.remove(at: i)
                addCurve(
                    prior.index, b.index, above: prior.above,
                    level: abs(y0 - row.middle(b.hand) - prior.height) < 0.18 && abs(y0 - y1) < 0.18)
            } else if let a = begin, let b = end, a.hand == b.hand, notes[b.index].beat > notes[a.index].beat {
                let level = abs(y0 - y1) < 0.18
                let copies = copies[key(path)] ?? 1
                if copies > 1 && level && repeatedChord(a, b, count: copies, anchors: anchors, above: above) {
                    continue
                }
                let from = notes[a.index]
                let to = notes[b.index]
                if level && from.pitch == to.pitch && from.beat + from.length < to.beat - 0.001
                    && abs(y0 - a.y) < 0.32 && abs(y1 - b.y) < 0.32 && x0 - a.x > 0.63 && b.x - x1 > 0.63
                {
                    deferred.append((a.index, b.index, above))
                } else {
                    addCurve(a.index, b.index, above: above, level: level)
                }
            } else {
                let local = first + row.edge.dropFirst().filter { $0 < x0 }.count
                let bar = (begin ?? end).map { Int(notes[$0.index].beat) / lesson.meter + 1 } ?? min(bars, local)
                reasons[bar] = "弧线的起止点不完整，请核对连奏和延音"
            }
        }
        for (from, to, above) in deferred {
            var context = lesson
            context.engraved = notes
            context.restMarks = rests
            context.shortBars = short
            if context.tieSpan(notes[from], notes[to]) && !notes[from].detached
                && !notes[to].detached
            {
                notes[from].tieOut = true
                notes[to].tieIn = true
            } else {
                addCurve(from, to, above: above, level: true)
            }
        }
        for unused in active {
            reasons[Int(notes[unused.index].beat) / lesson.meter + 1] = "换行处的连线没有接上，请核对原谱"
        }
        // Count completions, including before/after grace hooks, separately
        // from rendering. A left edge and right edge form a single bow.
        let expected = arcs.filter { $0[3].x < row.right - 0.8 }.count
        var completed = 0
        for q in anchors {
            let n = notes[q.index]
            if n.tieIn { completed += 1 }
            completed += n.slurs.filter { $0.kind == .stop }.count
            for g in n.graces { completed += (g.slurs ?? []).filter { $0.kind == .stop }.count }
        }
        if completed != expected && !(first...bars).contains(where: { reasons[$0] != nil }) {
            reasons[first] = "本行弧线数与原谱不一致，请核对换行、倚音与和弦"
        }
        collectPedals(page, row: row, anchors: anchors)
    }

    mutating func connectGrace(_ note: Int, _ index: Int, above: Bool, after: Bool) {
        let id = after ? 16 : 15
        notes[note]
            .changeSymbols { v in
                guard !v.slurs.contains(where: { $0.number == id }) else { return }
                v.graces[index].slurs = [.init(kind: after ? .stop : .start, number: id, above: above)]
                v.slurs.append(.init(kind: after ? .start : .stop, number: id, above: above))
            }
    }

    func incoming(_ active: [Continuation], end: Anchor, y: Double, above: Bool) -> Int? {
        let b = notes[end.index]
        func cost(_ p: Continuation) -> Double {
            let a = notes[p.index]
            let match = adjacent(a, b) && a.position == b.position
            return abs(y - p.height) + (p.above == above ? 0 : 3) + (match ? 0 : 5)
        }
        return active.indices.filter { notes[active[$0].index].hand == end.hand }
            .min { cost(active[$0]) < cost(active[$1]) }
    }

    // Some exporters paint one identical path for every member of a
    // held chord. Only distribute if ALL pitches and path counts agree.
    mutating func repeatedChord(_ a: Anchor, _ b: Anchor, count: Int, anchors: [Anchor], above: Bool) -> Bool {
        func group(_ q: Anchor) -> [Int] {
            let n = notes[q.index]
            return anchors.map(\.index)
                .filter {
                    notes[$0].hand == n.hand && notes[$0].beat == n.beat && notes[$0].voice == n.voice
                }
                .sorted { notes[$0].pitch < notes[$1].pitch }
        }
        let left = group(a)
        let right = group(b)
        guard left.count == count, right.count == count,
            zip(left, right)
                .allSatisfy({ i, j in
                    let x = notes[i]
                    let y = notes[j]
                    return x.pitch == y.pitch && adjacent(x, y) && !x.detached
                        && !y.detached
                })
        else { return false }
        for (i, j) in zip(left, right) { addCurve(i, j, above: above, level: true) }
        return true
    }

    func adjacent(_ a: StaffNote, _ b: StaffNote) -> Bool {
        var clock = lesson
        clock.shortBars = short
        return abs(clock.musicalBeat(a.beat + a.length) - clock.musicalBeat(b.beat)) < 0.001
    }
    mutating func addCurve(_ from: Int, _ to: Int, above: Bool, level: Bool) {
        let a = notes[from]
        let b = notes[to]
        // A change of bar resets the written accidental, but an actual tie
        // sustains it until release. Do not change a later re-articulation.
        let continuation =
            level && Int(a.beat) / lesson.meter < Int(b.beat) / lesson.meter
            && b.printedAccidental != true && a.position == b.position && abs(a.pitch - b.pitch) <= 2
        if a.pitch == b.pitch || continuation, adjacent(a, b), !a.detached,
            !b.detached
        {
            if a.pitch != b.pitch {
                notes[to].key = Target(a.pitch, b.finger, b.length)
                notes[to].accidental = a.accidental
            }
            notes[from].tieOut = true
            notes[to].tieIn = true
        } else {
            serial = serial % 14 + 1
            let id = serial
            notes[from].changeSymbols { $0.slurs.append(.init(kind: .start, number: id, above: above)) }
            notes[to].changeSymbols { $0.slurs.append(.init(kind: .stop, number: id, above: above)) }
        }
    }
    mutating func collectPedals(_ page: PrintedGeometry, row: PrintedSystem, anchors: [Anchor]) {
        let lines = page.strokes.filter { $0.y > row.bottom + 3 && $0.y < row.hi }
        let hooks = lines.filter { $0.dy > 0.65 && $0.dy < 1.95 && $0.dx < 0.8 }
        let lower = anchors.filter { $0.hand == .left }
        // A text-style Ped. or release star may sit below the vertical
        // midpoint of the following system. Use the staff above it.
        let sources = lower.isEmpty ? anchors : lower
        for sign in page.marks where sign.code == 0xe650 || sign.code == 0xe655 {
            guard sign.y > row.bottom + 1.7 && sign.y - row.bottom < 14,
                page.systems.last(where: { $0.bottom + 1.7 < sign.y })?.id == row.id
            else { continue }
            let press = sign.code == 0xe650
            let x = sign.x + sign.size * (press ? 0.58 : 0.34)
            guard let a = sources.min(by: { abs($0.x - x) < abs($1.x - x) }),
                abs(a.x - x) < 2.7
            else { continue }
            let n = notes[a.index]
            let beat = press ? n.beat : n.beat + n.length
            pedals.append(.init(beat: beat.roundedToTick, kind: press ? .start : .stop, line: false))
        }
        guard !hooks.isEmpty, !lower.isEmpty else { return }
        for s in lines where s.dy < 0.02 && s.dx > 1.5 {
            let a = min(s.a.x, s.b.x)
            let b = max(s.a.x, s.b.x)
            func hook(_ x: Double) -> Bool {
                hooks.contains { min(abs($0.a.x - x), abs($0.b.x - x)) < 0.18 && abs($0.bottom - s.y) < 0.18 }
            }
            guard hook(a), hook(b),
                let first = lower.min(by: { abs($0.x - a) < abs($1.x - a) }),
                let last = lower.filter({ $0.x < b + 0.5 && $0.x >= first.x - 0.2 }).max(by: { $0.x < $1.x }),
                abs(first.x - a) < 2.2
            else { continue }
            let onset = notes[first.index].beat
            let stop = notes[last.index].beat + notes[last.index].length
            guard stop > onset else { continue }
            pedals.append(.init(beat: onset, kind: .start, line: true))
            pedals.append(.init(beat: stop.roundedToTick, kind: .stop, line: true))
        }
    }
}

extension PrintedGeometry {
    /// Source strips intentionally overlap to keep ledger lines visible.
    /// Resolve an arc to exactly one system using the notes on either end.
    /// Looking only at the start misses continuations with an empty margin.
    func arcsBySystem() -> [Int: [[CGPoint]]] {
        var result = [Int: [[CGPoint]]]()
        let heads = Dictionary(grouping: marks.filter(\.isHead), by: { Int($0.center) })
        for contour in curves where contour.count >= 7 && abs(contour[3].x - contour[0].x) > 0.52 {
            // A filled ribbon may begin at either end. Reverse *both* control
            // points with the endpoints so the side of the slur is preserved.
            var path = contour
            if path[3].x < path[0].x {
                path.swapAt(0, 3)
                path.swapAt(1, 2)
            }
            let from = path[0]
            let to = path[3]
            let above = path[1].y + path[2].y < from.y + to.y
            let possible = systems.filter {
                from.x > $0.left - 0.5 && to.x < $0.right + 0.8 && from.y >= $0.cropTop - 1.8
                    && from.y < $0.cropBottom + 1.8
            }
            if possible.count == 1 {
                result[possible[0].id, default: []].append(path)
                continue
            }
            func anchor(_ p: CGPoint, on row: PrintedSystem, start: Bool) -> Double {
                var best = 9.0
                for k in Int(p.x) - 2...Int(p.x) + 2 {
                    for h in heads[k] ?? [] where h.staff == row.id || h.staff == row.id + 1 {
                        let dx = (p.x - h.center) * (start ? 1 : -1)
                        let dy = (h.y - p.y) * (above ? 1 : -1)
                        if dx > -1.44 && dx < 2.0 {
                            let d = abs(dx - 0.34) * 1.8 + abs(dy) + (dy < -0.12 ? 4.5 : 0)
                            best = min(best, d)
                        }
                    }
                }
                return best
            }
            func cost(_ row: PrintedSystem) -> Double {
                let a = anchor(from, on: row, start: true)
                let b = to.x >= row.right - 0.8 ? 9.0 : anchor(to, on: row, start: false)
                let within = from.y >= row.lo && from.y < row.hi
                return min(a, b) + 0.38 * max(a, b) + (within ? 0 : 0.48)
            }
            if let r = possible.min(by: { cost($0) < cost($1) }) {
                result[r.id, default: []].append(path)
            }
        }
        return result
    }
}

extension VectorDecoder {
    /// A repeat dot can share a glyph with an augmentation dot. Require
    /// a full column on *both* staves and no intervening notehead/rest.
    static func printedNavigation(
        _ marks: [PrintGlyph], row: PrintedSystem, bar: Int,
        from a: Double, to b: Double, events: [PrintedEvent]
    ) -> [NavigationMark] {
        var output = [NavigationMark]()
        let first = events.map(\.x).min() ?? (a + b) / 2
        let last = events.map(\.x).max() ?? (a + b) / 2
        let inside = marks.filter { $0.x >= a && $0.x < b }
        let dots = inside.filter { $0.code == 0xe044 || $0.code == 0xe1e7 || $0.code == 0xe043 }
        func column(_ g: PrintGlyph, _ y: Double) -> Bool {
            let ys = dots.filter { abs($0.x - g.x) <= 0.14 && abs($0.y - y) < 1.2 && $0.code == g.code }
                .map { $0.y - y }.sorted()
            if g.code == 0xe043 { return ys.count == 1 }
            guard ys.count == 2, abs((ys[1] - ys[0]) - 1) < 0.15 else { return false }
            return abs((ys[1] + ys[0]) / 2) <= (g.code == 0xe044 ? 0.6 : 0.14)
        }
        func add(_ kind: NavigationMark.Kind) {
            if !output.contains(where: { $0.kind == kind }) { output.append(.init(bar: bar, kind: kind)) }
        }
        // A font may reuse the augmentation dot. Once a chord owns any
        // dot in a column, the other dots in that column aren't a repeat.
        let attached = dots.filter { g in
            g.code == 0xe1e7
                && events.contains { event in
                    event.dot
                        && event.glyphs.contains { head in
                            let dx = g.x - head.x
                            return dx > 0.74 && dx < 2.55 && abs(g.y - head.y) < 0.62
                        }
                }
        }
        for g in dots where abs(g.y - row.top) < 1.2 {
            guard column(g, row.top), column(g, row.bottom) else { continue }
            if g.code == 0xe1e7 && attached.contains(where: { abs($0.x - g.x) <= 0.14 }) { continue }
            if g.x < first && g.x - a < 16 { add(.forward) }
            if g.x > last && b - g.x < 7 { add(.backward) }
        }
        // A single barline glyph may be drawn at the seam itself. The
        // repeat end belongs to the previous bar and the start to the next.
        if marks.contains(where: { $0.code == 0xe040 && $0.x >= a - 0.18 && $0.x < first }) { add(.forward) }
        if marks.contains(where: { $0.code == 0xe041 && $0.x <= b + 0.18 && $0.x > last }) { add(.backward) }
        for g in inside {
            switch g.code {
            case 0xe045: add(.dalSegno)
            case 0xe046: add(.daCapo)
            case 0xe047, 0xe04a: add(.segno)
            case 0xe048, 0xe049: add(.coda)
            default: break
            }
        }
        if marks.contains(where: { $0.code == 0xe042 && abs($0.x - a) < 2.2 }) { add(.forward) }
        if marks.contains(where: { $0.code == 0xe042 && abs($0.x - b) < 2.2 }) { add(.backward) }
        return output
    }
}
