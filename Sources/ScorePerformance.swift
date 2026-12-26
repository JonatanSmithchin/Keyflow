import Foundation

struct Tremolo: Codable, Hashable {
    enum Kind: String, Codable { case single, start, stop, unmeasured }
    var kind: Kind
    var strokes: Int
    var paired: Bool { kind == .start || kind == .stop }
    var valid: Bool { kind == .unmeasured ? strokes == 0 : (1...8).contains(strokes) }
}
extension StaffNote {
    var tremolo: Tremolo? { symbols?.tremolo }

    /// The release is independent of the next attack. Pedal resonance
    /// belongs to CC64, never to the physical key-down duration.
    func gate(grace: Bool, forMIDI: Bool) -> Double {
        if grace { return 0.85 }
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
    let at: Double
    let pitch: Int
    let span: Double
    let grace: Bool
    func held(forMIDI: Bool) -> Double { span * note.gate(grace: grace, forMIDI: forMIDI) }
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

    /// Expand measured slashes only. Never convert a trill, an ordinary
    /// repeated pitch, a tie or an unmeasured roll into an invented rhythm.
    /// Each endpoint of a two-note tremolo owns half the span in MusicXML.
    func measured(_ notes: [StaffNote]) -> [StaffNote] {
        guard notes.contains(where: { $0.tremolo != nil }) else { return notes }
        let chords = Dictionary(grouping: notes.indices, by: { FingeredChord(notes[$0]) })
        var taken = Set<Int>()
        var result = [StaffNote]()
        var extra = 0
        for i in notes.indices where !taken.contains(i) {
            let n = notes[i]
            guard let sign = n.tremolo, sign.valid, sign.kind != .unmeasured, sign.kind != .stop,
                !n.tieIn, !n.tieOut
            else { continue }
            let first = chords[FingeredChord(n)] ?? [i]
            var second = [Int]()
            if sign.paired {
                guard let partners = chords[FingeredChord(n, at: n.beat + n.length)],
                    partners.contains(where: { notes[$0].tremolo == Tremolo(kind: .stop, strokes: sign.strokes) })
                else { continue }
                second = partners
            }
            let all = first + second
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
            for step in 0..<count {
                let source = sign.paired && !step.isMultiple(of: 2) ? second : first
                for owner in source {
                    var key = notes[owner]
                    key.beat = n.beat + Double(step) * unit
                    key.key = Target(key.pitch, key.finger, unit)
                    if key.tremolo == nil { key.changeSymbols { $0.tremolo = sign } }
                    result.append(key)
                }
            }
        }
        if taken.isEmpty { return notes }
        for i in notes.indices where !taken.contains(i) { result.append(notes[i]) }
        return result.sorted(by: StaffNote.order)
    }
    func attacks(_ notes: [StaffNote], from start: Double, to end: Double) -> [ScoreAttack] {
        var events = [ScoreAttack]()
        for n in sounding(notes, from: start, to: end) {
            let onset = span(from: start, to: n.beat)
            let length = span(from: n.beat, to: min(n.beat + n.length, end))
            guard length > 0 else { continue }
            for f in n.fragments(length) {
                events.append(.init(note: n, at: onset + f.offset, pitch: f.pitch, span: f.beats, grace: f.grace))
            }
        }
        return events.sorted { a, b in
            a.at == b.at ? a.pitch < b.pitch : a.at < b.at
        }
    }
}
