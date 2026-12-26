import Foundation

/// The same seven letters serve a major key and its relative natural minor.
/// Keep the score's enharmonic spelling when it agrees with the estimate.
struct TonalKey: Equatable {
    let tonic: Int
    let minor: Bool
    let fifths: Int
    init(tonic: Int, minor: Bool, signature: Int? = nil) {
        self.tonic = tonic
        self.minor = minor
        let major = (tonic + (minor ? 3 : 0)) % 12
        let conventional = [0, -5, 2, -3, 4, -1, 6, 1, -4, 3, -2, 5][major]
        if let signature, (-7...7).contains(signature), (signature * 7 + 60) % 12 == major {
            fifths = signature
        } else {
            fifths = conventional
        }
    }
    var scale: [String] {
        var letters = ["C", "D", "E", "F", "G", "A", "B"]
        let order = fifths >= 0 ? [3, 0, 4, 1, 5, 2, 6] : [6, 2, 5, 1, 4, 0, 3]
        for i in order.prefix(abs(fifths)) { letters[i] += fifths >= 0 ? "♯" : "♭" }
        let start = (4 * fifths + (minor ? 5 : 0) + 28) % 7
        return (0..<7).map { letters[(start + $0) % 7] }
    }
    var name: String { scale[0] + (minor ? " 小调" : " 大调") }
    var relative: TonalKey {
        TonalKey(tonic: (tonic + (minor ? 3 : 9)) % 12, minor: !minor, signature: fifths)
    }
    var degrees: [Int] {
        let steps = minor ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11]
        return steps.map { (tonic + $0) % 12 }
    }
    /// Correlation measures shape, even if every pitch is prominent. Check
    /// how much sounding time one scale actually explains as well. Compare
    /// natural, harmonic and ascending melodic minor separately so the union
    /// of all three cannot make a chromatic passage look diatonic.
    func coverage(of durations: [Double]) -> Double {
        let total = durations.reduce(0, +)
        guard total > 0 else { return 0 }
        let scale = degrees.map { durations[$0] }
        let natural = scale.reduce(0, +)
        guard minor else { return natural / total }
        let harmonic = natural - scale[6] + durations[(tonic + 11) % 12]
        let melodic = harmonic - scale[5] + durations[(tonic + 9) % 12]
        return max(natural, harmonic, melodic) / total
    }
    var labels: [String] {
        var result = fifths < 0 ? ["C", "D♭", "D", "E♭", "E", "F", "G♭", "G", "A♭", "A", "B♭", "B"] : names
        let letters = scale
        for (pc, letter) in zip(degrees, letters) { result[pc] = letter }
        // A raised seventh in minor is a leading tone, even in flat keys.
        if minor {
            let seventh = letters[6]
            result[(tonic + 11) % 12] = seventh.hasSuffix("♭") ? String(seventh.dropLast()) : seventh + "♯"
        }
        return result
    }
}

/// A histogram of sounding durations plus the boundaries of actual attacks.
/// A tie carried into a measure contributes duration but no new attack there.
private struct TonalProfile {
    var durations = [Double](repeating: 0, count: 12)
    var attacks = 0
    var groups = 0
    var firstBass: Int?
    var lastBass: Int?
    private var lastTime: Double?

    mutating func attack(_ pitch: Int, at time: Double, tolerance: Double = 0.00001) {
        attacks += 1
        if let lastTime, time - lastTime <= tolerance {
            lastBass = min(lastBass ?? pitch, pitch)
        } else {
            lastTime = time
            lastBass = pitch
            groups += 1
        }
        if groups == 1 { firstBass = lastBass }
    }
    mutating func append(_ other: TonalProfile) {
        for i in 0..<12 { durations[i] += other.durations[i] }
        attacks += other.attacks
        groups += other.groups
        firstBass = firstBass ?? other.firstBass
        lastBass = other.lastBass ?? lastBass
    }
}

struct Tonality {
    enum Strength: String {
        case insufficient = "素材不足"
        case unclear = "调性不明确"
        case tentative = "仅供参考"
        case clear = "倾向明显"
    }
    let strength: Strength
    let candidates: [TonalKey]
    let durations: [Double]
    let attacks: Int
    let lastBass: Int?
    var key: TonalKey? { candidates.first }
    var distinct: Int { durations.filter { $0 > 0 }.count }

    /// Compare the square-rooted duration profile to each rotated template by
    /// Pearson correlation. The weights are local heuristics: tonic, dominant
    /// and third get priority. Allow a raised seventh / sixth in minor.
    private static let templates: [(minor: Bool, weights: [Double])] = [
        (false, [1.6, 0, 0.86, 0, 1.14, 0.91, 0, 1.3, 0, 0.87, 0, 0.8]),
        (true, [1.6, 0, 0.86, 1.14, 0, 0.91, 0, 1.3, 0.87, 0, 0.8, 0]),
        (true, [1.6, 0, 0.86, 1.14, 0, 0.91, 0, 1.3, 0.87, 0, 0, 0.8]),
        (true, [1.6, 0, 0.86, 1.14, 0, 0.91, 0, 1.3, 0, 0.87, 0, 0.8]),
    ]
    .map { ($0.0, normalized($0.1)) }

    private static func normalized(_ values: [Double]) -> [Double] {
        let mean = values.reduce(0, +) / 12
        let centered = values.map { $0 - mean }
        let norm = sqrt(centered.reduce(0) { $0 + $1 * $1 })
        // Almost uniform chromatic material can have a high correlation
        // after normalisation even if it only contains tiny timing errors.
        return norm <= mean * 0.35 ? [] : centered.map { $0 / norm }
    }

    fileprivate init(_ profile: TonalProfile, signature: Int? = nil) {
        durations = profile.durations
        attacks = profile.attacks
        lastBass = profile.lastBass.map { $0 % 12 }
        let classes = durations.filter { $0 > 0 }.count
        guard classes >= 4, profile.groups >= 4 else {
            strength = .insufficient
            candidates = []
            return
        }
        let vector = Self.normalized(durations.map { sqrt($0) })
        var ranked = [(key: TonalKey, score: Double, fit: Double)]()
        if !vector.isEmpty {
            for tonic in 0..<12 where durations[tonic] > 0 {
                for minor in [false, true] {
                    var fit = -1.0
                    for template in Self.templates where template.minor == minor {
                        var correlation = 0.0
                        for i in 0..<12 { correlation += vector[(tonic + i) % 12] * template.weights[i] }
                        fit = max(fit, correlation)
                    }
                    // A cadence can distinguish relatives with the same scale.
                    // Do not assign points merely for matching the signature:
                    // absent signatures are also represented by zero in Lesson.
                    let start = profile.firstBass.map { $0 % 12 } == tonic
                    let third = durations[(tonic + (minor ? 3 : 4)) % 12] > 0
                    let score = fit + (start ? 0.08 : 0) + (lastBass == tonic ? 0.16 : 0) + (third ? 0.05 : 0)
                    ranked.append((TonalKey(tonic: tonic, minor: minor, signature: signature), score, fit))
                }
            }
        }
        ranked.sort { $0.score > $1.score }
        let coverage = ranked.first?.key.coverage(of: durations) ?? 0
        guard ranked.count >= 2, let best = ranked.first, best.fit >= 0.48, coverage >= 0.72,
            best.score - ranked[1].score > 0.01
        else {
            strength = .unclear
            candidates = []
            return
        }
        let margin = best.score - ranked[1].score
        let thirdPresent = durations[best.key.degrees[2]] > 0
        strength =
            classes >= 5 && profile.groups >= 8 && best.fit >= 0.68 && coverage >= 0.85
                && margin >= 0.1 && thirdPresent
            ? .clear : .tentative
        candidates = ranked.prefix(2).map(\.key)
    }

    /// Use the performed pitches, including mistakes. The expected notes and
    /// the output synthesizer's transpose setting are deliberately independent.
    static func performance(_ hits: [Hit]) -> Self {
        let valid =
            hits.filter {
                $0.grace != true && (0...127).contains($0.pitch) && $0.time.isFinite
                    && $0.duration.isFinite && $0.duration > 0
            }
            .sorted { $0.time < $1.time }
        var profile = TonalProfile()
        for hit in valid {
            profile.durations[hit.pitch % 12] += hit.duration
            profile.attack(hit.pitch, at: hit.time, tolerance: 0.055)
        }
        return Self(profile)
    }
}

/// Index the score once. All range queries use written, one-based bars and
/// include both staves even while the player is practising a single hand.
struct ScoreTonality {
    private let profiles: [TonalProfile]
    private let signatures: [Int]
    let changes: [KeyChange]
    let meter: Int
    var bars: ClosedRange<Int> { 1...profiles.count }

    init(_ lesson: Lesson, notes: [StaffNote]? = nil) {
        meter = lesson.meter
        let count = max(1, lesson.bars)
        let width = Double(lesson.meter)
        var active = (0..<count).map { i in Double(i) * width..<Double(i + 1) * width }
        for short in lesson.shortBars ?? [] where (1...count).contains(short.bar) {
            let i = short.bar - 1
            let bar = active[i]
            active[i] =
                short.pickup
                ? (bar.upperBound - short.beats)..<bar.upperBound
                : bar.lowerBound..<(bar.lowerBound + short.beats)
        }
        var profiles = [TonalProfile](repeating: TonalProfile(), count: count)
        for note in notes ?? lesson.playable(.both) {
            let start = note.beat
            let end = min(note.beat + note.length, Double(count) * width)
            var i = Int(start / width)
            while i < count && Double(i) * width < end {
                let duration = min(end, active[i].upperBound) - max(start, active[i].lowerBound)
                if duration > 0.000001 {
                    profiles[i].durations[note.pitch % 12] += duration
                    if active[i].contains(start) { profiles[i].attack(note.pitch, at: start) }
                }
                i += 1
            }
        }
        self.profiles = profiles
        var events = [KeyChange]()
        var current = lesson.keySignature
        for var change in lesson.keyChanges ?? [] where change.fifths != current {
            if let offset = change.offset, offset >= width - 0.00001 {
                change.bar += 1
                change.offset = nil
            }
            guard change.bar <= count else { continue }
            current = change.fifths
            events.append(change)
        }
        changes = events
        current = lesson.keySignature
        var cursor = 0
        signatures = (1...count)
            .map { bar in
                while cursor < events.count && events[cursor].beat(lesson.meter) <= Double(bar - 1) * width + 0.00001
                {
                    current = events[cursor].fifths
                    cursor += 1
                }
                return current
            }
    }
    func analyze(_ range: ClosedRange<Int>) -> Tonality {
        guard range.overlaps(bars) else { return Tonality(TonalProfile()) }
        let bounds = range.clamped(to: bars)
        var combined = TonalProfile()
        for bar in bounds { combined.append(profiles[bar - 1]) }
        return Tonality(combined, signature: signatures[bounds.lowerBound - 1])
    }
    func signature(at bar: Int) -> Int { signatures[bar - 1] }

    /// Short windows provide a practice map, not assertions of modulation.
    /// Split at written changes as well, leaving a mid-bar change in its bar.
    func passages(in range: ClosedRange<Int>) -> [ClosedRange<Int>] {
        guard range.overlaps(bars) else { return [] }
        let bounds = range.clamped(to: bars)
        let splits = Set(changes.map(\.bar))
        var result = [ClosedRange<Int>]()
        var start = bounds.lowerBound
        for bar in bounds.dropFirst() where bar - start == 4 || splits.contains(bar) {
            result.append(start...(bar - 1))
            start = bar
        }
        result.append(start...bounds.upperBound)
        return result
    }
}
