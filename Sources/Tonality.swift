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
        // Prefer a nearby spelling on the same side of the circle, e.g.
        // C♯ major after C♯ minor (four sharps), D♭ major after five flats.
        let other = conventional < 0 ? conventional + 12 : conventional - 12
        if let signature, (-7...7).contains(other), abs(other - signature) < abs(conventional - signature) {
            fifths = other
        } else {
            fifths = conventional
        }
    }
    var state: Int { tonic + (minor ? 12 : 0) }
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

    /// A short region can be ambiguous in isolation. Keep the decoded key
    /// and its detail view consistent, and downgrade disagreement to tentative.
    fileprivate init(local: Tonality, context: TonalKey, supported: Bool) {
        durations = local.durations
        attacks = local.attacks
        lastBass = local.lastBass
        if local.key == context {
            candidates = local.candidates
            strength = supported ? local.strength : .tentative
        } else if local.strength == .insufficient || durations[context.tonic] == 0
            || context.coverage(of: durations) < 0.72
        {
            candidates = []
            strength = local.strength == .insufficient ? .insufficient : .unclear
        } else {
            candidates = [context] + local.candidates.prefix(1)
            strength = .tentative
        }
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
    private let pendingReviews: Set<Int>
    let changes: [KeyChange]
    let meter: Int
    var bars: ClosedRange<Int> { 1...profiles.count }

    init(_ lesson: Lesson, notes: [StaffNote]? = nil) {
        pendingReviews = Set(lesson.checkBars)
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
        for note in notes ?? lesson.playable(.both, expandRolls: true) {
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

}

/// Regions refer to notated bar numbers, never to expanded playback order.
struct TonalRegion: Identifiable {
    let bars: ClosedRange<Int>
    let analysis: Tonality
    let previous: TonalKey?
    var key: TonalKey? { analysis.key }
    var id: Int { bars.lowerBound }
}

struct TonalMap {
    let bars: ClosedRange<Int>
    let overview: Tonality
    let regions: [TonalRegion]
    var modulations: Int { regions.count(where: { $0.previous != nil }) }
}

extension ScoreTonality {
    /// The confidence shown in the score tab is also used when choosing
    /// examples for a student. A high share of unresolved reader warnings
    /// is a reason to ask for confirmation even for a clear pitch profile.
    private func needsReview(_ range: ClosedRange<Int>) -> Bool {
        !pendingReviews.isEmpty && range.count(where: { pendingReviews.contains($0) }) * 4 >= range.count
    }

    /// The first and last pairs of measures and the bass of the final
    /// attack can distinguish a home key from a long contrasting middle.
    /// Do not use this fallback on selections, ambiguous or sparse scores.
    private func overview(in bounds: ClosedRange<Int>) -> Tonality {
        let raw = analyze(bounds)
        guard let key = raw.key else { return raw }
        if bounds == bars, bars.count >= 16, raw.strength == .tentative,
            let signature = signatures.first, signature != 0, signatures.last == signature,
            key.fifths != signature, let final = raw.lastBass
        {
            let major = (signature * 7 + 60) % 12
            let home = TonalKey(tonic: final, minor: final != major, signature: signature)
            if home.fifths == signature, home.coverage(of: raw.durations) >= 0.72,
                KeyPathDecoder.supports(home, in: profiles.prefix(2)),
                KeyPathDecoder.supports(home, in: profiles.suffix(2))
            {
                return Tonality(local: raw, context: home, supported: false)
            }
        }
        return needsReview(bounds) ? Tonality(local: raw, context: key, supported: false) : raw
    }

    private func decodedPath(in bounds: ClosedRange<Int>, home: TonalKey?) -> [Int] {
        let indices = (bounds.lowerBound - 1)..<bounds.upperBound
        return KeyPathDecoder.decode(Array(profiles[indices]), signatures: Array(signatures[indices]), home: home)
    }

    /// Decode the whole requested range together. A selected practice range
    /// must not borrow a cadence from a measure outside the selection.
    func map(in range: ClosedRange<Int>) -> TonalMap {
        guard range.overlaps(bars) else {
            return TonalMap(bars: range, overview: analyze(range), regions: [])
        }
        let bounds = range.clamped(to: bars)
        let overview = overview(in: bounds)
        let path = decodedPath(in: bounds, home: overview.key)
        var regions = [TonalRegion]()
        var start = 0
        var last: TonalKey?
        for i in 1...path.count where i == path.count || path[i] != path[start] {
            let section = (start + bounds.lowerBound)...(i + bounds.lowerBound - 1)
            let state = path[start]
            let key = TonalKey(tonic: state % 12, minor: state >= 12, signature: signature(at: section.lowerBound))
            let local: Tonality
            if section == bounds {
                local = overview
            } else {
                let supported = corroborated(key, in: section, after: regions.last)
                local = Tonality(local: analyze(section), context: key, supported: supported)
            }
            var previous: TonalKey?
            if let current = local.key {
                if let last, current.state != last.state { previous = last }
                last = current
            }
            regions.append(TonalRegion(bars: section, analysis: local, previous: previous))
            start = i
        }
        return TonalMap(bars: bounds, overview: overview, regions: regions)
    }

    /// Estimate only the notes in the range the reader requested. A mixed
    /// passage can have a strong aggregate profile. Internal disagreement
    /// can lower confidence, never replace the reader's key or range.
    private func reading(in range: ClosedRange<Int>) -> Tonality {
        let result = overview(in: range)
        guard result.strength == .clear, let key = result.key else { return result }
        guard range.count >= 4, decodedPath(in: range, home: key).allSatisfy({ $0 == key.state }) else {
            return Tonality(local: result, context: key, supported: false)
        }
        return result
    }

    /// Only notated key signature changes at a barline split the display.
    /// Mid-bar changes keep their precise position in the signature menu.
    func presentation(in range: ClosedRange<Int>) -> TonalMap {
        guard range.overlaps(bars) else {
            return TonalMap(bars: range, overview: analyze(range), regions: [])
        }
        let bounds = range.clamped(to: bars)
        let marks = changes.compactMap { change -> Int? in
            guard change.bar > bounds.lowerBound, bounds.contains(change.bar),
                (change.offset ?? 0) == 0
            else { return nil }
            return change.bar
        }
        var regions = [TonalRegion]()
        if !marks.isEmpty {
            let edges = [bounds.lowerBound] + Set(marks).sorted() + [bounds.upperBound + 1]
            for (start, end) in zip(edges, edges.dropFirst()) {
                let section = start...(end - 1)
                regions.append(TonalRegion(bars: section, analysis: reading(in: section), previous: nil))
            }
        }
        return TonalMap(bars: bounds, overview: reading(in: bounds), regions: regions)
    }

    /// A clear key across an entire region is not necessarily evidence of
    /// its arrival. Check the measures on both sides independently, without
    /// borrowing any notes from outside the selected range.
    private func corroborated(
        _ key: TonalKey, in section: ClosedRange<Int>, after previous: TonalRegion?
    ) -> Bool {
        guard section.count >= 4, !needsReview(section) else { return false }
        guard let previous else { return true }
        let first = section.lowerBound
        if KeyPathDecoder.anchored(profiles[(first - 1)..<section.upperBound], tonic: key.tonic) {
            return true
        }
        guard let source = previous.key, previous.bars.count >= 4, !needsReview(previous.bars),
            [2, 4].contains(where: { analyze((first - $0)...(first - 1)).key?.state == source.state }),
            [2, 4].contains(where: { analyze(first...(first + $0 - 1)).key?.state == key.state })
        else { return false }
        if signature(at: first - 1) != signature(at: first), key.fifths == signature(at: first) { return true }
        // A relative key uses the same signature. Do not assert a move
        // away from a disputed starting mode on this evidence alone.
        if source.relative.state == key.state && previous.analysis.strength != .clear { return false }
        func agrees(_ range: ClosedRange<Int>, with expected: TonalKey) -> Bool {
            guard range.count >= 8 else { return false }
            let middle = range.lowerBound + range.count / 2
            return analyze(range.lowerBound...(middle - 1)).key?.state == expected.state
                && analyze(middle...range.upperBound).key?.state == expected.state
        }
        return agrees(previous.bars, with: source) && agrees(section, with: key)
    }
}

/// A Viterbi path over major (0...11) and minor (12...23). The values
/// are relative heuristic weights, not calibrated probabilities.
private enum KeyPathDecoder {
    static let weights: [[Double]] = [
        [1, -1.8, 0.25, -1.5, 0.65, 0.3, -1.45, 0.85, -1.8, 0.16, -1.5, 0.08],
        [1, -1.8, 0.25, 0.65, -1.5, 0.3, -1.45, 0.85, 0.15, -1.05, -0.27, -0.1],
    ]
    static let states = 0..<24
    static let circle = states.map { (($0 % 12 + 3 * ($0 / 12)) * 7) % 12 }
    static let costs: [[Double]] = states.map { i in
        states.map { j in
            if i % 12 == j % 12 { return 1.55 }  // Parallel major/minor
            let d = abs(circle[i] - circle[j])
            switch min(d, 12 - d) {
            case 0: return 1.0  // Relatives
            case 1: return 1.85
            case 2: return 2.2
            default: return 2.65
            }
        }
    }

    /// Score each measure on a comparable scale. Cap the influence of a
    /// long pedal, dense accompaniment or isolated pickup note. A written
    /// signature is weak evidence for two keys, never a forced mode.
    static func evidence(_ bar: TonalProfile, signature: Int?) -> [Double] {
        let mass = bar.durations.map { sqrt($0) }
        let total = mass.reduce(0, +)
        guard total > 0 else { return [Double](repeating: 0, count: 24) }
        let classes = mass.filter { $0 > 0 }.count
        let confidence = min(1, Double(classes) / 4)
        return states.map { state in
            let root = state % 12
            let weights = Self.weights[state / 12]
            var sum = 0.0
            for d in 0..<12 { sum += mass[(root + d) % 12] * weights[d] }
            var score = sum / total
            if bar.firstBass.map({ $0 % 12 }) == root {
                score += 0.2
                if (6...7).contains(classes), bar.lastBass.map({ $0 % 12 }) == root { score += 0.5 }
            }
            if let signature, circle[state] == (signature + 12) % 12 { score += 0.02 }
            return confidence * score
        }
    }

    /// Reward a resolution only when both measures share this key. A
    /// secondary dominant is not by itself a reason to start a new region.
    static func resolution(_ before: TonalProfile, _ bar: TonalProfile, tonic: Int) -> Double {
        // A single-voice phrase may outline a scale over two measures.
        if before.groups == before.attacks, bar.groups == bar.attacks,
            before.groups >= 3, bar.groups >= 3,
            before.firstBass.map({ $0 % 12 }) == tonic, bar.lastBass.map({ $0 % 12 }) == tonic,
            (0..<12).filter({ before.durations[$0] + bar.durations[$0] > 0 }).count == 7
        {
            return 0.85
        }
        let v = (tonic + 7) % 12
        let leading = before.durations[(tonic + 11) % 12]
        let second = before.durations[(tonic + 2) % 12]
        guard bar.firstBass.map({ $0 % 12 }) == tonic, before.durations[v] > 0,
            leading > 0, second > 0
        else { return 0 }
        let dominant = before.durations[v] + leading + second
        let total = before.durations.reduce(0, +)
        guard dominant > 0.55 * total else { return 0 }
        if before.firstBass.map({ $0 % 12 }) != v { return 0.15 }
        // With only two vertical chords, V–I and I–IV share the same
        // interval. Look for the extra tritone of a dominant seventh.
        if before.groups == 1 && bar.groups == 1 {
            return before.durations[(tonic + 5) % 12] > 0.1 * total ? 1.4 : 0.1
        }
        return 1.25
    }

    static func supports(_ key: TonalKey, in pair: ArraySlice<TonalProfile>) -> Bool {
        guard pair.count == 2, pair.contains(where: { $0.durations[key.degrees[2]] > 0 }) else { return false }
        let scores = pair.map { evidence($0, signature: nil) }
        func sum(_ state: Int) -> Double { scores[0][state] + scores[1][state] }
        return states.allSatisfy { $0 == key.state || sum($0) < sum(key.state) }
    }

    /// Borrowing a sixth or seventh can shift the scale fit towards the
    /// parallel mode. If the expected third is entirely missing, check
    /// whether the other mode explains both the third and the signature.
    private static func checkMode(
        _ path: [Int], bars: [TonalProfile], signatures: [Int]
    ) -> [Int] {
        var result = path
        for run in runs(in: path) {
            let span = run.span
            let start = span.lowerBound
            let state = run.state
            if span.count == 1 {
                // In a rapid sequence, a single bar read as the relative
                // major/minor between two identical keys is weak evidence.
                if start > 0, start + 1 < path.count, result[start - 1] == path[start + 1],
                    circle[state] == circle[result[start - 1]],
                    signatures[start - 1] == signatures[start] && signatures[start] == signatures[start + 1]
                {
                    result[start] = result[start - 1]
                }
                continue
            }
            let alternative = (state + 12) % 24
            let signature = signatures[start]
            guard signature != 0,
                circle[alternative] == (signature + 12) % 12,
                signatures[span].allSatisfy({ $0 == signature })
            else { continue }
            let other = TonalKey(tonic: state % 12, minor: alternative >= 12, signature: signature)
            var profile = TonalProfile()
            for i in span { profile.append(bars[i]) }
            let absent = (state + (state >= 12 ? 3 : 4)) % 12
            if profile.durations[absent] == 0, profile.durations[other.degrees[2]] > 0,
                other.coverage(of: profile.durations) >= 0.85
            {
                for i in span { result[i] = alternative }
            }
        }
        return result
    }

    /// Estimate the larger tonal areas first. A chain of short phrases
    /// with independent dominant and tonic evidence can support faster
    /// movement than the normal two-bar minimum. Keep those cues tentative.
    static func decode(_ bars: [TonalProfile], signatures: [Int], home: TonalKey?) -> [Int] {
        let hasSignatures = signatures.contains { $0 != 0 }
        let likelihood = bars.indices.map { evidence(bars[$0], signature: hasSignatures ? signatures[$0] : nil) }
        var result = track(bars, signatures: signatures, home: home, likelihood: likelihood)
        guard bars.count >= 3 else { return result }

        func single(_ i: Int) -> Int? {
            let bar = bars[i]
            guard bar.groups >= 4, let best = states.max(by: { likelihood[i][$0] < likelihood[i][$1] }) else {
                return nil
            }
            let key = TonalKey(tonic: best % 12, minor: best >= 12)
            // Union of V7 and I (or i). Missing third, leading tone or
            // seventh of the dominant leaves the apparent change ambiguous.
            guard [0, 2, key.minor ? 3 : 4, 5, 7, 11].allSatisfy({ bar.durations[(best + $0) % 12] > 0 }),
                key.coverage(of: bar.durations) >= 0.90
            else { return nil }
            return best
        }

        func pair(_ i: Int) -> Int? {
            let first = bars[i]
            let second = bars[i + 1]
            guard first.groups > 0, first.groups + second.groups >= 4, let bass = second.firstBass else { return nil }
            let root = bass % 12
            // An isolated V7 occupying one bar, then a root-position tonic.
            let dominant = [2, 5, 7, 11].map { first.durations[(root + $0) % 12] }
            guard dominant.allSatisfy({ $0 > 0 }), first.durations.count(where: { $0 > 0 }) == 4,
                second.durations[(root + 7) % 12] > 0
            else { return nil }
            let major = likelihood[i][root] + likelihood[i + 1][root]
            let minor = likelihood[i][root + 12] + likelihood[i + 1][root + 12]
            guard major != minor, second.durations[(root + (major > minor ? 4 : 3)) % 12] > 0 else { return nil }
            return root + (major > minor ? 0 : 12)
        }

        // An isolated resolution, even a repeated secondary dominant,
        // cannot establish a chain of three distinct local keys.
        func follow(stride: Int, at offset: Int, reading: (Int) -> Int?) {
            var start = offset
            while start + stride <= bars.count {
                var next = start
                var chain = [Int]()
                var keys = Set<Int>()
                while next + stride <= bars.count, let state = reading(next) {
                    keys.insert(state)
                    chain.append(contentsOf: repeatElement(state, count: stride))
                    next += stride
                }
                if keys.count >= 3 {
                    // Do not leave an artificial one-bar transition at
                    // either side of a newly resolved sequence.
                    if start >= 2, result[start - 1] == result[start] && result[start - 1] != result[start - 2] {
                        result[start - 1] = result[start - 2]
                    }
                    if next + 1 < bars.count, result[next - 1] == result[next] && result[next] != result[next + 1] {
                        result[next] = result[next + 1]
                    }
                    result.replaceSubrange(start..<next, with: chain)
                }
                start = next + stride
            }
        }
        follow(stride: 1, at: 0, reading: single)
        follow(stride: 2, at: 0, reading: pair)
        follow(stride: 2, at: 1, reading: pair)
        return checkMode(result, bars: bars, signatures: signatures)
    }

    private static func track(
        _ bars: [TonalProfile], signatures: [Int], home: TonalKey?, likelihood: [[Double]]
    ) -> [Int] {
        let initial = home?.state
        // Short excerpts have less time to accumulate evidence for a move.
        let scale = min(1.0, max(0.3, Double(bars.count) / 20))
        let anchor = 0.75 * scale
        var previous = states.map { $0 == initial ? anchor : 0.0 }
        var older = previous
        var lastEvidence = [Double](repeating: 0, count: 24)
        var links = [[Int]]()
        for (index, bar) in bars.enumerated() {
            let written = index >= 2 && signatures[index - 1] != signatures[index - 2]
            let evidence = likelihood[index]
            var next = evidence
            var from = [Int](states)
            for state in states {
                let root = state % 12
                var best = previous[state]
                // A move consumes two bars, so a single isolated chord cannot
                // become an intervening region, even at a written change.
                if index >= 3 && bars[index - 1].groups > 0 {
                    let agrees = circle[state] == (signatures[index - 1] + 12) % 12
                    for source in states where source != state {
                        let cost = written && agrees ? 0.1 : costs[state][source] * scale
                        let candidate = older[source] - cost + lastEvidence[state]
                        if candidate > best {
                            from[state] = source
                            best = candidate
                        }
                    }
                }
                next[state] = best + evidence[state]
                if index > 0 { next[state] += resolution(bars[index - 1], bar, tonic: root) }
                if index + 1 == bars.count && state == initial { next[state] += anchor }
            }
            links.append(from)
            lastEvidence = evidence
            older = previous
            previous = next
        }
        var state = states.max { previous[$0] < previous[$1] }!
        var result = [Int](repeating: 0, count: bars.count)
        var bar = bars.count - 1
        while bar >= 0 {
            result[bar] = state
            let parent = links[bar][state]
            if parent != state {
                bar -= 1
                result[bar] = state
            }
            bar -= 1
            state = parent
        }
        let sustained = consolidate(result, bars: bars, signatures: signatures, home: initial)
        return refine(sustained, bars: bars, signatures: signatures)
    }

    /// Repeated, complete phrases that both begin and end on this tonic
    /// can establish even a short unmarked change in scale exercises.
    static func anchored(_ bars: ArraySlice<TonalProfile>, tonic: Int) -> Bool {
        let count = bars.count(where: { bar in
            bar.firstBass.map { $0 % 12 } == tonic && bar.lastBass.map { $0 % 12 } == tonic
                && (6...7).contains(bar.durations.count(where: { $0 > 0 }))
        })
        return count >= 2 && count * 2 >= bars.count
    }

    private struct Run {
        let span: Range<Int>
        let state: Int
        var root: Int { state % 12 }
    }

    private static func runs(in path: [Int]) -> [Run] {
        var result = [Run]()
        var start = 0
        for end in 1...path.count where end == path.count || path[end] != path[start] {
            result.append(Run(span: start..<end, state: path[start]))
            start = end
        }
        return result
    }

    /// A pivot chord can fit either side of an unmarked change. Around an
    /// uncertain boundary between two long regions, use the original note
    /// lengths to compare the two tonic triads and dominant functions. Do
    /// not move a written change, a tonic bass or an audible resolution.
    private static func refine(
        _ path: [Int], bars: [TonalProfile], signatures: [Int]
    ) -> [Int] {
        func support(_ bar: TonalProfile, _ key: Run) -> Double {
            let total = bar.durations.reduce(0, +)
            guard total > 0 else { return 0 }
            func mass(_ d: Int) -> Double { bar.durations[(key.root + d) % 12] / total }
            let third = key.state < 12 ? 4 : 3
            let tonic = 1.5 * mass(0) + mass(third) + mass(7) - mass(7 - third)
            let dominant = mass(11) + (mass(5) > 0 && mass(7) > 0 && mass(11) > 0 ? 0.5 : 0)
            return tonic + dominant
        }

        let regions = runs(in: path)
        var result = path
        var earliest = 0
        for (left, right) in zip(regions, regions.dropFirst()) {
            let edge = right.span.lowerBound
            guard left.span.count >= 8, right.span.count >= 8,
                bars[edge].firstBass.map({ $0 % 12 }) != right.root,
                resolution(bars[edge - 1], bars[edge], tonic: right.root) <= 0.1
            else { continue }
            // Never let refinements of adjacent boundaries cross or erase
            // an intervening region. Move at most halfway into either
            // original span and leave two bars after the previous move.
            let radius = min(6, left.span.count / 2, right.span.count / 2, edge - earliest)
            guard radius > 0 else { continue }
            guard signatures[(edge - radius - 1)...(edge + radius)].allSatisfy({ $0 == signatures[edge] }) else {
                continue
            }
            var best = edge
            var advantage = 1.0
            for direction in [-1, 1] {
                var gain = 0.0
                for i in 1...radius {
                    let j = edge + direction * i
                    let bar = bars[direction < 0 ? j : j - 1]
                    guard bar.groups > 0 else { break }
                    gain += Double(direction) * (support(bar, left) - support(bar, right))
                    if gain > advantage {
                        advantage = gain
                        best = j
                    }
                }
            }
            earliest = best + 2
            if best != edge {
                for i in min(edge, best)..<max(edge, best) { result[i] = best < edge ? right.state : left.state }
            }
        }
        return result
    }

    /// A short tonicization, a dominant preparing an arrival and a
    /// borrowed parallel mode can all win the local profile without being
    /// separate structural keys. Reconsider only interior runs with an
    /// unchanged signature. A decision never changes its neighbors' evidence.
    private static func consolidate(
        _ path: [Int], bars: [TonalProfile], signatures: [Int], home: Int?
    ) -> [Int] {
        let runs = runs(in: path)
        guard runs.count >= 3 else { return path }
        var result = path
        let writtenKeys = signatures.contains { $0 != 0 }
        for i in 1..<(runs.count - 1) {
            let current = runs[i]
            let previous = runs[i - 1]
            let next = runs[i + 1]
            let a = current.span.lowerBound
            let b = current.span.upperBound
            let count = current.span.count
            let signature = signatures[a]
            guard next.span.count >= 3,
                signatures[(a - 1)...b].allSatisfy({ $0 == signature }),
                !anchored(bars[current.span], tonic: current.root)
            else { continue }

            let resolves = (a + 1..<b)
                .contains { j in
                    resolution(bars[j - 1], bars[j], tonic: current.root) >= 1
                }
            let hasBass = current.span.contains { bars[$0].firstBass.map { $0 % 12 } == current.root }
            let preparation =
                count <= 4 && next.span.count > 2 * count && previous.state != next.state
                && current.root == (next.root + 7) % 12
            var absorb = preparation
            if count == 2 {
                // A short return needs both a resolution and evidence for
                // this key over the alternative readings of the two bars.
                let left = evidence(bars[a], signature: signature)
                let right = evidence(bars[a + 1], signature: signature)
                let best = states.max { left[$0] + right[$0] < left[$1] + right[$1] }
                absorb = absorb || !resolves || best != current.state
            }
            if current.state != home {
                let key = TonalKey(tonic: current.root, minor: current.state >= 12, signature: signature)
                var profile = TonalProfile()
                for bar in current.span { profile.append(bars[bar]) }
                if writtenKeys && current.root == next.root && !resolves {
                    func distance(_ state: Int) -> Int {
                        let delta = (circle[state] - signature + 12) % 12
                        return min(delta, 12 - delta)
                    }
                    if distance(next.state) < distance(current.state)
                        && (count < next.span.count || key.coverage(of: profile.durations) < 0.88)
                    {
                        absorb = true
                    }
                }
                if previous.state == next.state && count <= 12 {
                    let brief =
                        count <= min(previous.span.count, next.span.count)
                        && 4 * count <= previous.span.count + next.span.count
                    let local = Tonality(profile, signature: signature)
                    absorb = absorb || !hasBass || local.strength != .clear || local.key != key || brief
                }
            }
            if absorb {
                for bar in current.span { result[bar] = next.state }
            }
        }
        return result
    }
}
