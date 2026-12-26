import Foundation

@main enum TonalityTests {
    static var checks = 0
    static func expect(_ condition: Bool, _ message: String) {
        checks += 1
        if !condition {
            print("FAIL \(message)")
            exit(1)
        }
    }
    static func exercise(_ pitches: [Int]) -> Lesson {
        Lesson(title: "音阶", caption: "", tempo: 80, targets: pitches.map { Target($0, 0) })
    }
    static func hit(_ p: Int, _ t: Double, _ d: Double = 0.5) -> Hit {
        Hit(pitch: p, time: t, duration: d, beat: t * 2, expected: 60)
    }
    static func take(_ pitches: [Int]) -> [Hit] {
        pitches.enumerated().map { hit($0.element, Double($0.offset) * 0.5) }
    }
    static func note(_ p: Int, _ t: Double, _ d: Double) -> StaffNote {
        StaffNote(beat: t, key: Target(p, 0, d), hand: .right)
    }
    static let major = [0, 2, 4, 5, 7, 9, 11, 12]
    static let minor = [0, 2, 3, 5, 7, 8, 10, 12]

    static func transpositions() {
        let harmonic = [0, 2, 3, 5, 7, 8, 11, 12]
        let melodic = [0, 2, 3, 5, 7, 9, 11, 12, 10, 8, 7, 5, 3, 2, 0]
        for root in 0..<12 {
            for (intervals, isMinor) in [(major, false), (minor, true), (harmonic, true), (melodic, true)] {
                let pitches = intervals.map { 48 + root + $0 }
                let target = TonalKey(tonic: root, minor: isMinor)
                let score = ScoreTonality(exercise(pitches))
                let result = score.analyze(score.bars)
                expect(result.key == target, "\(target.name) written scale")
                expect(result.strength == .clear, "\(target.name) clear scale")
                let performed = Tonality.performance(take(pitches).reversed())
                expect(performed.key == target, "\(target.name) uses actual pitches in time order")
                expect(performed.attacks == intervals.count, "number of real attacks")
                expect(result.candidates.count == 2 && result.candidates[1] != target, "alternative")
            }
        }
    }

    static func harmony() {
        // Root-position I, IV, V7, I and i, iv, V7, i, with rolled attacks.
        for root in 0..<12 {
            for minor in [false, true] {
                let triad = [0, minor ? 3 : 4, 7]
                let chords = [triad, triad.map { $0 + 5 }, [7, 11, 14, 17], triad]
                var hits = [Hit]()
                for (index, chord) in chords.enumerated() {
                    for (voice, degree) in chord.enumerated() {
                        hits.append(
                            hit(48 + root + degree, Double(index) + 0.012 * Double(voice), index == 3 ? 1 : 0.6))
                    }
                }
                let result = Tonality.performance(hits)
                expect(result.key == TonalKey(tonic: root, minor: minor), "cadence \(root) minor \(minor)")
                expect(result.lastBass == root, "final chord bass")
            }
        }
    }
    static func spelling() {
        let majorNames = ["C♭", "G♭", "D♭", "A♭", "E♭", "B♭", "F", "C", "G", "D", "A", "E", "B", "F♯", "C♯"]
        let minorNames = ["A♭", "E♭", "B♭", "F", "C", "G", "D", "A", "E", "B", "F♯", "C♯", "G♯", "D♯", "A♯"]
        for f in -7...7 {
            for small in [false, true] {
                let root = (60 + f * 7 + (small ? 9 : 0)) % 12
                let key = TonalKey(tonic: root, minor: small, signature: f)
                let name = (small ? minorNames : majorNames)[f + 7]
                expect(key.scale.first == name, "signature spelling \(name)")
                expect(key.relative.relative == key && key.relative.fifths == f, "relative \(name)")
                expect(Set(key.scale.map { $0.first }).count == 7, "diatonic letters \(name)")
                expect(Set(key.labels).count == 12, "distinct chromatic labels \(name)")
                for i in 0..<12 {
                    let label = key.labels[i]
                    let base = ScoreCodec.pitchTable[String(label.prefix(1))]!
                    let alter = label.dropFirst().reduce(0) { $0 + ($1 == "♯" ? 1 : -1) }
                    expect((12 + base + alter) % 12 == i, "pitch class of \(label) in \(key.name)")
                }
            }
        }
        expect(TonalKey(tonic: 5, minor: true).labels[4] == "E", "raised leading tone in F minor")
        expect(TonalKey(tonic: 6, minor: true).labels[5] == "E♯", "raised leading tone in F sharp minor")
    }

    static func boundaries() {
        // Pickup with an unwritten prefix and an incomplete second measure.
        var l = exercise([])
        l.barCount = 3
        l.shortBars = [.init(bar: 1, beats: 1, pickup: true), .init(bar: 2, beats: 2, pickup: false)]
        var a = note(60, 3, 1)
        var b = note(60, 4, 2)
        var c = note(60, 8, 1)
        a.tieOut = true
        b.tieIn = true
        b.tieOut = true
        c.tieIn = true
        c.changeSymbols { $0.graces = [.init(pitch: 61, slash: true)] }
        var unison = note(60, 3, 0.5)
        unison.hand = .left
        l.engraved = [a, unison, b, c, note(67, 9, 5)]
        let index = ScoreTonality(l)
        let all = index.analyze(1...3)
        expect(all.durations[0] == 4 && all.durations[7] == 3, "short bars, ties and score end")
        expect(all.attacks == 2 && all.durations[1] == 0, "shared key and grace notes")
        let middle = index.analyze(2...2)
        expect(middle.durations[0] == 2 && middle.attacks == 0, "carried tone inside selection")
        expect(index.analyze(3...3).durations[0] == 1, "carry into third bar")
        expect(index.analyze(4...4).distinct == 0, "out of bounds selection")
        expect(index.analyze(0...1).durations[0] == 1, "clamp selection to valid bars")
        expect(index.passages(in: 4...7).isEmpty, "no phantom section")
        l.engraved = [note(60, 3, 1), note(72, 9, 1)]
        expect(ScoreTonality(l).analyze(2...2).strength == .insufficient, "rests")
    }

    static func chromaticBackground() {
        // The normalised contour stays similar while the share of unrelated
        // pitches increases. A strong correlation alone is not sufficient.
        for intervals in [major, minor, [0, 2, 3, 5, 7, 8, 11, 12], [0, 2, 3, 5, 7, 9, 11, 12]] {
            func estimate(_ background: Double) -> Tonality {
                var hits = [hit(60, 0, 0.4)]
                for i in 1...11 {
                    hits.append(hit(60 + i, Double(i), intervals.contains(i) ? 0.8 : background))
                }
                hits.append(hit(72, 12, 0.4))
                return Tonality.performance(hits)
            }
            let clear = estimate(0.08)
            expect(clear.strength == .clear && clear.key?.minor == (intervals != major), "brief passing notes")
            expect(estimate(0.3).strength == .tentative, "mixed chromatic material")
            expect(estimate(0.5).key == nil, "pervasive chromatic background")
        }
    }
    static func material() {
        let uniform = Array(60...71)
        for notes in [[], [60], [60, 72, 84, 96], [60, 64, 67, 60, 64, 67]] {
            let result = Tonality.performance(take(notes))
            expect(result.strength == .insufficient && result.candidates.isEmpty, "sparse material")
        }
        for notes in [uniform, Array(60...72), [60, 62, 64, 66, 68, 70, 72]] {
            let result = Tonality.performance(take(notes))
            expect(result.strength == .unclear && result.key == nil, "do not invent a tonal centre")
        }
        let jitter = uniform.enumerated().map { hit($0.element, Double($0.offset), $0.offset % 2 == 0 ? 0.5 : 0.52) }
        expect(Tonality.performance(jitter).strength == .unclear, "tiny changes in an even distribution")
        let chord = uniform.prefix(7).map { hit($0, 0) }
        expect(Tonality.performance(chord).strength == .insufficient, "single chord")
        let incomplete = Tonality.performance(take([60, 62, 64, 67, 60]))
        expect(incomplete.strength == .tentative && incomplete.key?.tonic == 0, "short example is tentative")
        var grace = hit(66, 0.3)
        grace.grace = true
        var wrong = hit(68, 0.6)
        wrong.extra = true
        let raw = [
            hit(60, 0), grace, wrong, hit(64, 1.0), hit(48, 1.03), hit(66, 1.1, .nan),
            hit(-1, 1.2), hit(128, 1.3), hit(58, .infinity), hit(59, 1.4, 0),
        ]
        let valid = Tonality.performance(raw)
        expect(valid.attacks == 4 && valid.distinct == 3, "ignore graces and invalid hits, keep extras")
        expect(valid.durations[8] == 0.5 && valid.lastBass == 0, "real chord bass and accidental")
    }

    static func sections() throws {
        var l = exercise(major.map { $0 + 60 } + minor.map { $0 + 66 })
        l.keySignature = 5  // mismatching signature must not force B major
        l.keyChanges = [.init(bar: 2, fifths: 3, offset: 4), .init(bar: 4, fifths: -3, offset: 2)]
        let index = ScoreTonality(l)
        expect(index.passages(in: index.bars) == [1...2, 3...3, 4...4], "split at written changes")
        expect(index.signature(at: 3) == 3 && index.signature(at: 4) == 3, "boundary and mid-bar changes")
        expect(index.changes.last?.offset == 2, "preserve mid-bar offset")
        expect(index.analyze(1...2).key?.name == "C 大调", "local major despite conflicting signature")
        expect(index.analyze(3...4).key?.name == "F♯ 小调", "local minor")
        l.keyChanges = nil
        let unmarked = ScoreTonality(l)
        expect(unmarked.analyze(3...4).key?.name == "F♯ 小调", "unmarked local change")
        let reread = try MIDIFile.read(MIDIFile.score(l), title: "调性")
        expect(ScoreTonality(reread).analyze(3...4).key?.name == "F♯ 小调", "imported MIDI notes")
        let many = ScoreTonality(Lesson.library[0])
        expect(many.passages(in: 2...10) == [2...5, 6...9, 10...10], "non-overlapping windows")
        for lesson in Lesson.library {
            let score = ScoreTonality(lesson)
            expect(score.analyze(score.bars).key?.name == "C 大调", lesson.title)
        }
        for file in ["chords.musicxml", "duet.musicxml", "duet-pdf.mxl", "chords-png.mxl"] {
            let lesson = try ScoreCodec.readFile(URL(fileURLWithPath: "tests/Fixtures/" + file))
            let score = ScoreTonality(lesson)
            expect(score.analyze(score.bars).key?.name == "C 大调", file)
        }
    }
    static func main() throws {
        transpositions()
        harmony()
        spelling()
        boundaries()
        material()
        chromaticBackground()
        try sections()
        print("PASS \(checks) tonality checks · keys, ranges, ties, signatures, actual takes, MIDI, MusicXML and MXL")
    }
}
