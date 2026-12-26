import Foundation

struct Tremolo: Codable, Hashable {
    enum Kind: String, Codable { case single, start, stop, unmeasured }
    var kind: Kind
    var strokes: Int
    static let review = "震音的起止、划数或时值不一致，示范暂按写出的音符演奏"
    var paired: Bool { kind == .start || kind == .stop }
    var valid: Bool { kind == .unmeasured ? strokes == 0 : (1...8).contains(strokes) }
}
extension StaffNote {
    var tremolo: Tremolo? { symbols?.tremolo }

    /// The release is independent of the next attack. Pedal resonance
    /// belongs to CC64, never to the physical key-down duration.
    func gate(grace: Bool, forMIDI: Bool) -> Double {
        if grace { return 0.85 }
        if signs.contains(.staccatissimo) { return 0.32 }
        if signs.contains(.detachedLegato) || (signs.contains(.staccato) && signs.contains(.tenuto)) { return 0.78 }
        if signs.contains(.staccato) { return 0.58 }
        if tremolo?.kind != .unmeasured && tremolo != nil { return 0.82 }
        if signs.contains(.tenuto) { return 1 }
        return forMIDI ? 1 : 0.94
    }
}

/// Shared, relative clock for note-ons in an excerpt. The times are in
/// denominator beats until the final conversion to seconds or MIDI ticks.
struct ScoreAttack {
    let note: StaffNote
    var at: Double
    let pitch: Int
    let span: Double
    let grace: Bool
    private var emphasis: Int {
        grace ? 0 : note.signs.contains(.marcato) ? 26 : note.signs.contains(.accent) ? 16 : 0
    }
    func velocity(_ base: Int) -> Int { cap(base + emphasis, 1, 127) }
    var pianoHold: Double?
    var midiHold: Double?
    func held(forMIDI: Bool) -> Double {
        (forMIDI ? midiHold : pianoHold) ?? span * note.gate(grace: grace, forMIDI: forMIDI)
    }

    /// One key can have only one active note-on in a performance stream.
    /// At a re-strike retire the older attack and carry forward any part
    /// of its hold which would otherwise be lost when the new voice ends.
    static func physical(_ ordered: [ScoreAttack]) -> [ScoreAttack] {
        var last = [Int: Int]()
        var result = [ScoreAttack]()
        result.reserveCapacity(ordered.count)
        for var hit in ordered {
            if let i = last[hit.pitch] {
                let previous = result[i]
                let gap = hit.at - previous.at
                let piano = previous.held(forMIDI: false)
                let midi = previous.held(forMIDI: true)
                if gap < 1e-9 {
                    // Articulation has already been propagated within each
                    // chord. One physical strike takes the stronger emphasis,
                    // independently of which voice sustains the key longer.
                    let useHit =
                        previous.grace != hit.grace ? previous.grace : hit.emphasis > previous.emphasis
                    var combined = useHit ? hit : previous
                    combined.pianoHold = max(piano, hit.held(forMIDI: false))
                    combined.midiHold = max(midi, hit.held(forMIDI: true))
                    result[i] = combined
                    continue
                }
                if piano > gap {
                    result[i].pianoHold = gap
                    hit.pianoHold = max(hit.held(forMIDI: false), piano - gap)
                }
                if midi > gap {
                    result[i].midiHold = gap
                    hit.midiHold = max(hit.held(forMIDI: true), midi - gap)
                }
            }
            last[hit.pitch] = result.count
            result.append(hit)
        }
        return result
    }
}

extension Lesson {
    private struct FingeredChord: Hashable {
        let t: Int
        let hand: Hand
        let voice: Int
        init(_ n: StaffNote, at beat: Double? = nil) {
            t = Int(((beat ?? n.beat) * 10080).rounded())
            hand = n.hand
            voice = n.voice
        }
    }

    private struct Roll {
        let first: [Int]
        let second: [Int]
        let sign: Tremolo
        let start: Double
        let count: Int
        let unit: Double
    }

    /// Recognition and performance must agree on whether both endpoints
    /// form an unambiguous roll. Keep uncertain marks for proofreading.
    private func rollPlan(_ notes: [StaffNote]) -> (rolls: [Roll], used: Set<Int>) {
        guard notes.contains(where: { $0.tremolo != nil }) else { return ([], []) }
        var rolls = [Roll]()
        let chords = Dictionary(grouping: notes.indices, by: { FingeredChord(notes[$0]) })
        var taken = Set<Int>()
        var extra = 0
        for i in notes.indices where !taken.contains(i) {
            let n = notes[i]
            guard let sign = n.tremolo, sign.valid, sign.kind != .unmeasured, sign.kind != .stop,
                !n.tieIn, !n.tieOut
            else { continue }
            let first = chords[FingeredChord(n)] ?? [i]
            var second = [Int]()
            if sign.paired {
                guard let partners = chords[FingeredChord(n, at: n.beat + n.length)] else { continue }
                let ending = Tremolo(kind: .stop, strokes: sign.strokes)
                let marks = partners.compactMap { notes[$0].tremolo }
                guard !marks.isEmpty, marks.allSatisfy({ $0 == ending }) else { continue }
                second = partners
            }
            guard first.compactMap({ notes[$0].tremolo }).allSatisfy({ $0 == sign }) else { continue }
            let all = first + second
            if sign.paired {
                // Each endpoint occupies half its written length, possibly
                // combined with an independent tuplet modification.
                let lengths = all.compactMap { notes[$0].rhythm?.writtenQuarters }
                guard Set(lengths).count <= 1,
                    all.allSatisfy({ index in
                        guard let r = notes[index].rhythm, let written = r.writtenQuarters else { return true }
                        let factor = r.modification ?? TupletRatio(2, 1)
                        let expected = written * Double(factor.normal) / Double(factor.actual)
                        return abs(r.elapsed.quarters - expected) < 0.0001
                            && r.matches(notes[index].length, denominator: denominator)
                    })
                else { continue }
            }
            guard
                all.allSatisfy({
                    !taken.contains($0) && abs(notes[$0].length - n.length) < 0.00001 && !notes[$0].tieIn
                        && !notes[$0].tieOut && notes[$0].graces.isEmpty
                })
            else { continue }
            let written = n.rhythm?.writtenQuarters ?? n.length * 4 / Double(denominator) * (sign.paired ? 2 : 1)
            let flags = max(0, n.rhythm?.unit?.power ?? NoteUnit.matching(quarters: written)?.0.power ?? 0)
            let divisions = 1 << (sign.strokes + flags)
            let exact = written * Double(divisions)
            let count = Int(exact.rounded())
            guard abs(exact - Double(count)) < 0.0001, (2...512).contains(count),
                !sign.paired || count.isMultiple(of: 2), extra + count * all.count <= 150000
            else { continue }
            let duration = n.length * (sign.paired ? 2 : 1)
            let unit = duration / Double(count)
            taken.formUnion(all)
            extra += count * all.count
            rolls.append(.init(first: first, second: second, sign: sign, start: n.beat, count: count, unit: unit))
        }
        return (rolls, taken)
    }
    var unresolvedTremoloIndices: Set<Int> {
        let notes = parts
        guard notes.contains(where: { $0.tremolo != nil }) else { return [] }
        let plan = rollPlan(notes)
        return Set(
            notes.indices.filter { i in
                guard let mark = notes[i].tremolo else { return false }
                return mark.kind != .unmeasured && !plan.used.contains(i)
            })
    }
    var unresolvedTremolos: Set<Int> {
        let notes = parts
        return Set(unresolvedTremoloIndices.map { Int(notes[$0].beat) / meter + 1 })
    }

    /// Measured slashes only. Trills and free rolls don't imply a pulse.
    func measured(_ notes: [StaffNote]) -> [StaffNote] {
        let plan = rollPlan(notes)
        if plan.used.isEmpty { return notes }
        var result = [StaffNote]()
        for roll in plan.rolls {
            for step in 0..<roll.count {
                let alternate = roll.sign.paired && !step.isMultiple(of: 2)
                for owner in alternate ? roll.second : roll.first {
                    var key = notes[owner]
                    key.beat = roll.start + Double(step) * roll.unit
                    key.key = Target(key.pitch, key.finger, roll.unit)
                    if key.tremolo == nil { key.changeSymbols { $0.tremolo = roll.sign } }
                    result.append(key)
                }
            }
        }
        for i in notes.indices where !plan.used.contains(i) { result.append(notes[i]) }
        return result.sorted(by: StaffNote.order)
    }
    func attacks(_ notes: [StaffNote], from start: Double, to end: Double) -> [ScoreAttack] {
        var events = [ScoreAttack]()
        let clipped = sounding(notes, from: start, to: end)
        // A chord often carries one printed accent or dot. Copy touch
        // to performance events only, never to the paper or another voice.
        struct Chord: Hashable {
            let onset: FingeredChord
            let length: Double
            init(_ n: StaffNote) {
                onset = FingeredChord(n)
                length = n.length.roundedToTick
            }
        }
        // A single printed grace cluster can decorate a unison. Align its
        // principal key across the voices without copying the grace notes.
        struct Key: Hashable {
            let beat: Double
            let pitch: Int
            init(_ note: StaffNote) {
                beat = note.beat
                pitch = note.pitch
            }
        }
        var graceDelay = [Key: Double]()
        for n in clipped where n.graces.contains(where: { !$0.after }) {
            let length = span(from: n.beat, to: min(n.beat + n.length, end))
            if let main = n.fragments(length).first(where: { !$0.grace }) {
                graceDelay[Key(n)] = max(graceDelay[Key(n)] ?? 0, main.offset)
            }
        }
        var shared = [Chord: Set<ScoreSign>]()
        for n in clipped where !n.signs.isEmpty && !n.tieIn && !n.tieOut {
            let touch = n.signs.intersection(ScoreSign.release.union(ScoreSign.emphasis))
            if !touch.isEmpty { shared[Chord(n), default: []].formUnion(touch) }
        }
        for var n in clipped {
            if !n.tieIn && !n.tieOut, let signs = shared[Chord(n)] {
                let own = n.signs
                n.changeSymbols {
                    if own.isDisjoint(with: ScoreSign.release) {
                        $0.signs.formUnion(signs.intersection(ScoreSign.release))
                    }
                    if own.isDisjoint(with: ScoreSign.emphasis) {
                        $0.signs.formUnion(signs.intersection(ScoreSign.emphasis))
                    }
                }
            }
            let onset = span(from: start, to: n.beat)
            let length = span(from: n.beat, to: min(n.beat + n.length, end))
            guard length > 0 else { continue }
            for f in n.fragments(length) {
                let delay = f.grace ? f.offset : graceDelay[Key(n)] ?? f.offset
                let duration = f.beats + (f.offset - delay)
                guard duration > 0 else { continue }
                events.append(.init(note: n, at: onset + delay, pitch: f.pitch, span: duration, grace: f.grace))
            }
        }
        events.sort { a, b in
            a.at == b.at ? a.pitch < b.pitch : a.at < b.at
        }
        return ScoreAttack.physical(events)
    }
}
