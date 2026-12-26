import Foundation

enum StaffClef: String, Codable, Hashable {
    case treble = "G"
    case bass = "F"
    var middle: Int { step(self == .treble ? 71 : 50) }
    static func standard(_ hand: Hand) -> Self { hand == .right ? .treble : .bass }
}
struct ClefChange: Hashable, Codable {
    var beat: Double
    var hand: Hand
    var clef: StaffClef
}

enum ScoreSign: String, Hashable, Codable {
    case fermata, invertedFermata, accent, staccato, tenuto, arpeggiate
    case staccatissimo
    case detachedLegato = "detached-legato"
    case marcato = "strong-accent"
    static let release: Set<Self> = [.tenuto, .staccato, .staccatissimo, .detachedLegato]
    static let emphasis: Set<Self> = [.accent, .marcato]
    case trill = "trill-mark"
    case mordent
    case upperMordent = "inverted-mordent"
    case turn
    case invertedTurn = "inverted-turn"
    case trembleStart, trembleEnd
    var isOrnament: Bool {
        switch self {
        case .trill, .mordent, .upperMordent, .turn, .invertedTurn, .trembleStart, .trembleEnd: return true
        default: return false
        }
    }
    var label: String {
        switch self {
        case .trill: return "颤音"
        case .mordent: return "下波音"
        case .upperMordent: return "上波音"
        case .turn: return "回音"
        case .invertedTurn: return "逆回音"
        case .fermata, .invertedFermata: return "延长"
        case .arpeggiate: return "琶音"
        case .tenuto: return "保持音"
        case .accent: return "重音"
        case .staccato: return "跳音"
        case .staccatissimo: return "极短跳音"
        case .detachedLegato: return "半断奏"
        case .marcato: return "强重音"
        default: return "颤音延续"
        }
    }
}
struct GraceNote: Hashable, Codable {
    var pitch: Int
    var slash: Bool
    var after: Bool = false
    var flags: Int = 1
    var spelling: String?
    var accidental: Int?
    var showAccidental: Bool? = nil
    var finger: Int? = nil
    var slurs: [SlurEnd]? = nil
    var note: StaffNote {
        var n = StaffNote(beat: 0, key: Target(pitch, finger ?? 0), hand: .right)
        n.spelling = spelling
        n.accidental = accidental
        return n
    }
}
struct SlurEnd: Hashable, Codable {
    enum Kind: String, Codable {
        case start, stop
        case middle = "continue"
    }
    var kind: Kind
    var number: Int
    var above: Bool?
}
struct NoteSymbols: Hashable, Codable {
    var signs = Set<ScoreSign>()
    var slurs = [SlurEnd]()
    var graces = [GraceNote]()
    var tremolo: Tremolo?
    var isEmpty: Bool { signs.isEmpty && slurs.isEmpty && graces.isEmpty && tremolo == nil }
}
extension StaffNote {
    var signs: Set<ScoreSign> { symbols?.signs ?? [] }
    var detached: Bool {
        signs.contains(.staccato) || signs.contains(.staccatissimo) || signs.contains(.detachedLegato)
    }
    var graces: [GraceNote] { symbols?.graces ?? [] }
    var slurs: [SlurEnd] { symbols?.slurs ?? [] }
    mutating func changeSymbols(_ edit: (inout NoteSymbols) -> Void) {
        var v = symbols ?? NoteSymbols()
        edit(&v)
        symbols = v.isEmpty ? nil : v
    }
}
struct PedalSign: Hashable, Codable {
    enum Kind: String, Codable { case start, stop, change, resume, discontinue, sostenuto }
    var beat: Double
    var kind: Kind
    var line: Bool
}
struct SourceSlot: Codable, Hashable {
    var beat: Double
    var x: Double
}
struct SourceMeasure: Codable, Hashable {
    var bar: Int
    var left: Double
    var right: Double
    var slots: [SourceSlot]
    var opticalHeads: Int? = nil
    var startsRepeat: Bool? = nil
    var endsRepeat: Bool? = nil
    func cursor(_ beat: Double, end: Double) -> Double {
        guard let a = slots.filter({ $0.beat <= beat }).max(by: { $0.beat < $1.beat }) else {
            return slots.first?.x ?? (left + right) / 2
        }
        let b = slots.filter({ $0.beat > beat }).min(by: { $0.beat < $1.beat })
        let stop = b?.beat ?? end
        return cap(
            a.x + ((b?.x ?? right) - a.x) * cap((beat - a.beat) / max(0.00001, stop - a.beat), 0, 1), left, right)
    }
    func position(_ localBeat: Double) -> Double {
        guard !slots.isEmpty else { return (left + right) / 2 }
        return cap(slots.min(by: { abs($0.beat - localBeat) < abs($1.beat - localBeat) })!.x, left, right)
    }
}
/// All measurements in the unscaled source are fractions of the page, with a top-left origin.
struct SourceLine: Codable, Hashable {
    var page: Int
    var top: Double
    var bottom: Double
    var staffTop: Double
    var staffBottom: Double
    var left: Double
    var right: Double
    var aspect: Double
    var measures: [SourceMeasure]
    var opticalStaves: Int? = nil
    func contains(_ bar: Int) -> Bool { measures.contains { $0.bar == bar } }
}
struct ScoreArc: Hashable {
    enum Kind: Hashable { case tie, slur, trill }
    let from: StaffNote
    let to: StaffNote
    let kind: Kind
    let above: Bool?
    var number: Int? = nil
}
extension Lesson {
    func clef(for hand: Hand, at beat: Double) -> StaffClef {
        clefs?.last(where: { $0.hand == hand && $0.beat <= beat + 0.00001 })?.clef ?? .standard(hand)
    }

    /// One exceptional written tie can keep an earlier bass note ringing
    /// through a second note into the same chord. Accept only when another
    /// explicit tie spans the intervening duration to that exact chord.
    func tieSpan(_ a: StaffNote, _ b: StaffNote) -> Bool {
        guard a.hand == b.hand, a.pitch == b.pitch, b.beat > a.beat else { return false }
        let end = a.beat + a.length
        if abs(musicalBeat(end) - musicalBeat(b.beat)) < 0.005 { return true }
        let gap = b.beat - end
        guard gap > 0, gap <= Double(denominator) / 8 + 0.001,
            Int(a.beat) / meter == Int(b.beat) / meter
        else { return false }
        let playing = parts.filter { $0.hand == b.hand && $0.beat >= end - 0.001 && $0.beat <= b.beat + 0.001 }
        guard !playing.contains(where: { $0.pitch == a.pitch && $0.beat < b.beat - 0.001 }),
            !restMarks.contains(where: {
                $0.hand == a.hand && $0.beat >= end - 0.001 && $0.beat < b.beat && $0.voice == a.voice
            })
        else { return false }
        let chord = Set(playing.filter { $0.tieIn && abs($0.beat - b.beat) < 0.001 }.map(\.pitch))
        return playing.contains {
            $0.pitch != a.pitch && $0.tieOut && chord.contains($0.pitch)
                && abs($0.beat - end) < 0.001 && abs($0.beat + $0.length - b.beat) < 0.001
        }
    }

    /// A single key can be written in several voices with different tails.
    /// Resolve an entire onset before opening new ties. A continuation with
    /// a changed voice number is valid only when both ends are unambiguous.
    func tiePredecessors(_ notes: [StaffNote]) -> [Int: Int] {
        guard notes.contains(where: \.tieIn) else { return [:] }
        struct Key: Hashable {
            let pitch: Int
            let hand: Hand
            init(_ n: StaffNote) {
                pitch = n.pitch
                hand = n.hand
            }
        }
        var open = [Key: [Int: Int]]()
        var result = [Int: Int]()
        var start = 0
        while start < notes.count {
            var end = start + 1
            while end < notes.count && notes[end].beat == notes[start].beat { end += 1 }
            var other = [Key: [Int]]()
            for i in start..<end where notes[i].tieIn {
                let n = notes[i]
                let key = Key(n)
                if let prior = open[key]?[n.voice], tieSpan(notes[prior], n) {
                    result[i] = prior
                    open[key]?[n.voice] = nil
                } else {
                    other[key, default: []].append(i)
                }
            }
            for (key, indices) in other where indices.count == 1 {
                guard let from = open[key], let i = indices.first else { continue }
                let matches = from.values.filter { tieSpan(notes[$0], notes[i]) }
                if matches.count == 1, let prior = matches.first {
                    result[i] = prior
                    open[key]?[notes[prior].voice] = nil
                }
            }
            for i in start..<end {
                let n = notes[i]
                let key = Key(n)
                if n.tieOut { open[key, default: [:]][n.voice] = i } else { open[key]?[n.voice] = nil }
            }
            start = end
        }
        return result
    }

    /// A slur is a phrasing instruction. Only a matched pair of tied notes
    /// suppresses a second attack. Keep both endpoints for split systems.
    func curves() -> [ScoreArc] {
        let notes = parts
        let predecessors = tiePredecessors(notes)
        var trills = [Hand: StaffNote]()
        var starts = [Int: (StaffNote, Bool?)]()
        var arcs = [ScoreArc]()
        for (i, n) in notes.enumerated() {
            if let previous = predecessors[i] {
                arcs.append(.init(from: notes[previous], to: n, kind: .tie, above: nil))
            }
            for s in n.slurs
            where !n.graces.contains(where: { g in
                (g.slurs ?? []).contains { $0.number == s.number && $0.kind != s.kind }
            }) {
                let id = s.number + (n.hand == .left ? 1024 : 0)
                if s.kind == .stop, let pair = starts.removeValue(forKey: id), pair.0.beat < n.beat {
                    arcs.append(.init(from: pair.0, to: n, kind: .slur, above: pair.1 ?? s.above, number: s.number))
                }
                if s.kind == .start { starts[id] = (n, s.above) }
            }
            if n.signs.contains(.trembleStart) { trills[n.hand] = n }
            if n.signs.contains(.trembleEnd), let a = trills.removeValue(forKey: n.hand) {
                arcs.append(.init(from: a, to: n, kind: .trill, above: true))
            }
        }
        for (_, a) in trills { arcs.append(.init(from: a, to: a, kind: .trill, above: true)) }
        return arcs
    }
    var ornamentCount: Int {
        parts.reduce(0) { sum, n in
            sum + n.graces.count + n.signs.filter { $0.isOrnament && $0 != .trembleStart && $0 != .trembleEnd }.count
        }
    }
}
struct ShortBar: Hashable, Codable {
    var bar: Int
    var beats: Double
    var pickup: Bool
}
struct KeyChange: Hashable, Codable {
    var bar: Int
    var fifths: Int
    var offset: Double? = nil
    func beat(_ meter: Int) -> Double { Double((bar - 1) * meter) + (offset ?? 0) }
}
extension Lesson {
    func fifths(at bar: Int, offset: Double = 0) -> Int {
        keyChanges?.last(where: { $0.bar < bar || ($0.bar == bar && ($0.offset ?? 0) <= offset + 0.00001) })?.fifths
            ?? keySignature
    }
    func musicalBeat(_ beat: Double) -> Double {
        guard let shortBars else { return beat }
        var t = beat
        for short in shortBars {
            let base = Double((short.bar - 1) * meter)
            if beat <= base { break }
            let missing = Double(meter) - short.beats
            t -= cap(beat - base - (short.pickup ? 0 : short.beats), 0, missing)
        }
        return t
    }
}

/// Written coordinates stay at bar * meter for drawing and review. The
/// actual practice clock skips only the unwritten part of shortened bars.
struct SoundFragment {
    let pitch: Int
    let offset: Double
    let beats: Double
    let grace: Bool
}
extension StaffNote {
    func fragments(_ duration: Double) -> [SoundFragment] {
        let before = graces.filter { !$0.after }
        let after = graces.filter { $0.after }
        let count = before.count + after.count
        let step = min(0.125, duration * 0.42 / Double(max(1, count)))
        var fragments = [SoundFragment]()
        func append(_ p: Int, _ offset: Double, _ d: Double, _ cue: Bool) {
            fragments.append(.init(pitch: p, offset: offset, beats: max(0.00001, d), grace: cue))
        }
        for (i, g) in before.enumerated() { append(g.pitch, Double(i) * step, step, true) }
        append(pitch, Double(before.count) * step, duration - step * Double(count), false)
        for (i, g) in after.enumerated() { append(g.pitch, duration - Double(after.count - i) * step, step, true) }
        return fragments
    }
}
extension Lesson {
    func span(from a: Double, to b: Double) -> Double { max(0, musicalBeat(b) - musicalBeat(a)) }
    func sustain(from first: Double, to end: Double, seconds: Double) -> [Pedal] {
        var output = [Pedal]()
        guard end > first, seconds > 0 else { return [] }
        let signs = pedalSigns ?? []
        let prior = signs.last { $0.beat <= first && $0.kind != .sostenuto }
        var held = prior.map { [.start, .resume, .change].contains($0.kind) } ?? false
        if held { output.append(.init(time: 0, down: true)) }
        for event in signs where event.beat > first && event.beat < end {
            let t = span(from: first, to: event.beat) * seconds
            func set(_ state: Bool) {
                if state != held {
                    output.append(.init(time: t, down: state))
                    held = state
                }
            }
            switch event.kind {
            case .start, .resume: set(true)
            case .stop, .discontinue: set(false)
            case .change:
                set(false)
                set(true)
            case .sostenuto: break
            }
        }
        if held { output.append(.init(time: span(from: first, to: end) * seconds, down: false)) }
        return output
    }
}

extension Lesson {
    /// Written bars have room for a complete meter. Convert actual elapsed
    /// beats back into that space, skipping only the unprinted portion of
    /// a pickup or a shortened repeat ending. Printed rests take real time.
    func writtenBeat(from start: Double, elapsed: Double, until end: Double) -> Double {
        var t = musicalBeat(start) + max(0, elapsed)
        for short in shortBars ?? [] {
            let offset = Double((short.bar - 1) * meter)
            let boundary = offset + (short.pickup ? 0 : short.beats)
            if t < boundary - 0.000001 { break }
            t += Double(meter) - short.beats
        }
        return cap(t, start, end)
    }
    /// Auditioning a selected passage may begin in a held note. Give it
    /// its remaining duration, without grading an extra attack or replaying
    /// a grace group that belonged to an earlier measure.
    func sounding(_ notes: [StaffNote], from start: Double, to end: Double) -> [StaffNote] {
        var result = [StaffNote]()
        for var n in notes where n.beat < end && n.beat + n.length > start + 0.000001 {
            if n.beat < start {
                let remaining = (n.beat + n.length - start).roundedToTick
                n.beat = start
                n.key = Target(n.pitch, n.finger, remaining)
                n.changeSymbols { $0.graces.removeAll() }
            }
            result.append(n)
        }
        return result
    }
}
