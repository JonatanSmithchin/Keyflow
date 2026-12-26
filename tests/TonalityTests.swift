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
        expect(index.map(in: 4...7).regions.isEmpty, "no phantom section")
        l.engraved = [note(60, 3, 1), note(72, 9, 1)]
        expect(ScoreTonality(l).analyze(2...2).strength == .insufficient, "rests")
    }

    static func unisonTremolo() {
        // One voice sustains C while another restrikes the same key four
        // times. The tab receives the already expanded practice notes.
        var lesson = exercise([])
        lesson.barCount = 3
        let held = StaffNote(beat: 4, key: Target(60, 0, 2), hand: .right, voice: 1)
        var roll = StaffNote(beat: 4, key: Target(60, 0, 1), hand: .right, voice: 2)
        roll.changeSymbols { $0.tremolo = .init(kind: .single, strokes: 2) }
        for voices in [[held, roll], [roll, held]] {
            lesson.engraved =
                [note(61, 0, 1)] + voices
                + [note(64, 6, 0.5), note(67, 6.5, 0.5), note(71, 7, 0.5), note(72, 7.5, 0.5), note(63, 8, 1)]
            let offline = ScoreTonality(lesson).presentation(in: 2...2).overview
            let tab = ScoreTonality(lesson, notes: lesson.playable(.both, expandRolls: true))
                .presentation(in: 2...2).overview
            expect(tab.attacks == 8 && tab.key != nil, "only the selected bar and its four measured strokes")
            expect(offline.attacks == tab.attacks && offline.durations == tab.durations, "shared-key range profile")
            expect(
                offline.candidates == tab.candidates && offline.strength == tab.strength, "shared-key range reading")
        }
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
        expect(index.changes.map(\.bar) == [3, 4], "preserve signature positions")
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
        expect(many.map(in: 2...10).regions.flatMap(\.bars) == Array(2...10), "original numbering")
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

    static func modulation() throws {
        // Three two-bar phrases, with both boundaries away from the old
        // four-measure grid. The middle can use the same signature as I.
        for p in 0..<12 {
            let home = TonalKey(tonic: p, minor: false)
            let phrase = major.map { 48 + p + $0 }
            for (step, mode) in [(7, false), (9, true), (0, true), (2, false), (6, false)] {
                let middle = (mode ? minor : major).map { 48 + p + step + $0 }
                let other = TonalKey(tonic: (p + step) % 12, minor: mode)
                let index = ScoreTonality(exercise(phrase + middle + phrase))
                let path = index.map(in: index.bars)
                expect(path.regions.map(\.bars) == [1...2, 3...4, 5...6], "phrase boundaries \(home) to \(other)")
                expect(path.regions.compactMap(\.key) == [home, other, home], "local key and return")
                expect(path.modulations == 2, "both directions counted")
                expect(path.regions.map(\.previous) == [nil, home, other], "source of each move")
                let excerpt = index.map(in: 3...4)
                expect(excerpt.overview.key == other && excerpt.modulations == 0, "independent excerpt")
                expect(excerpt.regions.first?.bars == 3...4, "keep original numbers")
            }
        }

        func blocks(_ sequence: [(count: Int, root: Int, minor: Bool)]) -> Lesson {
            var l = exercise([])
            var notes = [StaffNote]()
            var bar = 0
            for item in sequence {
                let intervals = item.minor ? [0, 2, 3, 5, 7, 8, 11, 12] : major
                for _ in 0..<item.count {
                    for (j, p) in intervals.enumerated() {
                        notes.append(note(48 + item.root + p, Double(bar * 4) + Double(j) / 2, 0.5))
                    }
                    bar += 1
                }
            }
            l.barCount = bar
            l.engraved = notes
            return l
        }
        // Parallel minor and major with different enharmonic spellings.
        var multi = blocks([(5, 1, true), (6, 1, false), (5, 1, true), (8, 1, false)])
        multi.keySignature = 4
        multi.keyChanges = [.init(bar: 6, fifths: -5), .init(bar: 12, fifths: 4)]
        let index = ScoreTonality(multi)
        let path = index.map(in: index.bars)
        expect(path.regions.map(\.id) == [1, 6, 12, 17], "written and inferred positions")
        expect(path.regions.map { $0.key?.name } == ["C♯ 小调", "D♭ 大调", "C♯ 小调", "C♯ 大调"], "spelling follows context")
        expect(path.modulations == 3 && index.changes.count == 2, "signature count is independent")
        let excerpt = index.map(in: 6...16)
        expect(excerpt.regions.map(\.bars) == [6...11, 12...16], "excerpt boundaries")
        expect(excerpt.regions.first?.previous == nil, "no preceding context imported")
        let midi = try MIDIFile.read(MIDIFile.score(multi), title: "调号")
        let midiIndex = ScoreTonality(midi)
        expect(midiIndex.map(in: midiIndex.bars).regions.map(\.id) == [1, 6, 12, 17], "read MIDI key timeline")
        var same = blocks([(12, 6, false)])
        same.keySignature = 6
        same.keyChanges = [.init(bar: 5, fifths: -6), .init(bar: 9, fifths: 6)]
        let respelled = ScoreTonality(same)
        expect(respelled.changes.count == 2 && respelled.map(in: respelled.bars).modulations == 0, "respelling only")
        same.keyChanges = [.init(bar: 6, fifths: 1)]
        expect(ScoreTonality(same).map(in: 1...12).modulations == 0, "do not force contradictory signature")

        let brief = blocks([(16, 0, false), (4, 7, false), (16, 0, false)])
        let stable = ScoreTonality(brief).map(in: 1...36)
        expect(stable.regions.map(\.id) == [1, 17, 21], "repeated phrases outweigh a short duration")
        expect(stable.regions[1].analysis.strength == .clear, "repeated scale anchors")
        var certain = blocks([(12, 0, false), (3, 5, false), (12, 0, false)])
        certain.keyChanges = [.init(bar: 13, fifths: -1), .init(bar: 16, fifths: 0)]
        expect(ScoreTonality(certain).map(in: 1...27).modulations == 2, "honor supported short written moves")
        let shortMap = ScoreTonality(exercise(major.map { 48 + $0 } + major.map { 55 + $0 })).map(in: 1...4)
        expect(shortMap.regions.last?.analysis.strength == .tentative, "unconfirmed brief move is tentative")

        let passing = blocks([(5, 0, false), (1, 6, false), (6, 0, false)])
        expect(ScoreTonality(passing).map(in: 1...12).modulations == 0, "one chromatic bar")
        var tonicization = blocks([(6, 0, false), (2, 7, false), (6, 0, false)])
        tonicization.engraved = tonicization.engraved!.filter { $0.beat < 24 || $0.beat >= 32 }
        for p in [50, 54, 57, 60] { tonicization.engraved?.append(note(p, 24, 4)) }
        for p in [55, 59, 62] { tonicization.engraved?.append(note(p, 28, 4)) }
        expect(ScoreTonality(tonicization).map(in: 1...14).modulations == 0, "one secondary dominant and resolution")

        var rests = exercise([])
        rests.barCount = 12
        rests.keyChanges = [.init(bar: 4, fifths: -3)]
        let sparse = ScoreTonality(rests).map(in: 1...12)
        expect(sparse.regions.count == 1 && sparse.overview.strength == .insufficient, "rests cannot imply a key")
        for notes in [Array(repeating: 60, count: 32), Array(repeating: Array(60...71), count: 4).flatMap { $0 }] {
            let score = ScoreTonality(exercise(notes))
            let map = score.map(in: score.bars)
            expect(map.modulations == 0 && map.regions.allSatisfy { $0.key == nil }, "unpitched or uniform")
        }
        for lesson in Lesson.library + [multi, passing, same, rests, tonicization] {
            let score = ScoreTonality(lesson)
            let map = score.map(in: 0...999)
            expect(map.regions.flatMap(\.bars) == Array(score.bars), "no gaps or overlaps")
            expect(map.regions.allSatisfy { $0.bars.count >= 2 || map.regions.count == 1 }, "avoid single-bar flips")
            expect(map.regions.reduce(0) { $0 + $1.analysis.attacks } == map.overview.attacks, "no double counts")
            expect(score.map(in: 1000...1002).regions.isEmpty, "ignore disjoint request")
        }
    }
    /// Compact, transposable theory exercises, with either one full
    /// resolution in a bar or a dominant and tonic in consecutive bars.
    static func cadences(_ keys: [TonalKey], paired: Bool = false, pickup: Bool = false) -> Lesson {
        var l = exercise([])
        var notes = [StaffNote]()
        var bar = 0
        if pickup {
            notes += [note(48 + keys[0].tonic, 3, 1)]
            l.shortBars = [.init(bar: 1, beats: 1, pickup: true)]
            bar += 1
        }
        for key in keys {
            let start = Double(bar * 4)
            let unit = paired ? 1.0 : 0.5
            let root = 48 + key.tonic
            let dominant = [7, 11, 14, 17]
            let tonic = [0, key.minor ? 3 : 4, 7, 12]
            if paired {
                for p in dominant { notes.append(note(root + p, start, 4)) }
            } else {
                for (i, p) in dominant.enumerated() {
                    notes.append(note(root + p, start + Double(i) * unit, unit))
                }
            }
            for (i, p) in tonic.enumerated() {
                notes.append(note(root + p, start + Double(i + 4) * unit, unit))
            }
            bar += paired ? 2 : 1
        }
        l.barCount = bar
        l.engraved = notes
        return l
    }

    static func rapidChanges() {
        for root in 0..<12 {
            let keys = [(0, false), (2, false), (4, true), (7, false)]
                .map {
                    TonalKey(tonic: (root + $0.0) % 12, minor: $0.1)
                }
            for paired in [false, true] {
                let stride = paired ? 2 : 1
                let index = ScoreTonality(cadences(keys, paired: paired))
                let path = index.map(in: index.bars)
                expect(path.regions.compactMap(\.key) == keys, "a sequence resolves in several keys")
                expect(path.regions.allSatisfy { $0.bars.count == stride }, "phrase lengths")
                expect(
                    path.regions.allSatisfy { $0.analysis.strength == .tentative }, "rapid moves need confirmation")
                expect(path.modulations == keys.count - 1, "rapid sequence count")
                let offset = ScoreTonality(cadences(keys, paired: paired, pickup: true))
                let excerpt = offset.map(in: 2...offset.bars.upperBound)
                expect(excerpt.regions.map(\.id) == keys.indices.map { 2 + stride * $0 }, "selection numbering")
                expect(excerpt.regions.compactMap(\.key) == keys, "selected quick sequence")
                if paired {
                    let whole = offset.map(in: offset.bars)
                    expect(whole.regions.map(\.id) == [1, 4, 6, 8], "pair alignment after a pickup")
                }
            }
            let a = keys[0]
            let b = keys[3]
            let noMove = ScoreTonality(cadences([a, a, a, b, a, a, a]))
            expect(noMove.map(in: noMove.bars).modulations == 0, "isolated resolution is not a sequence")
            let neighbors = ScoreTonality(cadences([a, b, b.relative, b, keys[1]]))
            let readings = neighbors.map(in: neighbors.bars)
            expect(
                readings.regions.compactMap(\.key) == [a, b, keys[1]], "ignore an isolated relative in a sequence")
            expect(readings.regions.map(\.bars) == [1...1, 2...4, 5...5], "retain neighbors when merging")
            var unresolved = cadences(Array(repeating: a, count: 8))
            unresolved.checkBars = [3, 4]
            let index = ScoreTonality(unresolved)
            expect(index.map(in: index.bars).overview.strength == .tentative, "pending reviews lower certainty")
            expect(index.map(in: 5...8).overview.strength == .clear, "warnings outside the selection are ignored")
        }
    }

    static func homeKey() {
        // Two complete D-major scale frames around a much longer E-major
        // exercise. The scale alone in the middle is a different question.
        let opening = major.map { 50 + $0 }
        let middle = Array(repeating: major.map { 52 + $0 }, count: 6).flatMap { $0 }
        var lesson = exercise(opening + middle + opening)
        lesson.keySignature = 2
        let index = ScoreTonality(lesson)
        let whole = index.map(in: index.bars)
        expect(index.analyze(index.bars).key?.name == "E 大调", "unweighted middle dominates")
        expect(whole.overview.key?.name == "D 大调", "two frames, signature and final bass agree")
        expect(whole.overview.strength == .tentative, "frame disagreement stays tentative")
        expect(whole.overview.candidates.last?.name == "E 大调", "retain the other reading")
        expect(index.map(in: 3...14).overview.key?.name == "E 大调", "selection has its own home key")
        for signature in [0, -1] {
            lesson.keySignature = signature
            let other = ScoreTonality(lesson)
            expect(
                other.map(in: other.bars).overview.key == other.analyze(other.bars).key, "no framing by assumption")
        }
    }

    static func presentation() {
        let a = TonalKey(tonic: 0, minor: false)
        let b = TonalKey(tonic: 7, minor: false)
        let short = exercise(major.map { 48 + $0 } + major.map { 55 + $0 })
        let index = ScoreTonality(short)
        expect(index.map(in: 1...4).modulations == 1, "short change kept for measurement")
        expect(index.presentation(in: 1...4).regions.isEmpty, "hide a weak border and the empty list")
        expect(index.presentation(in: 3...4).overview.strength == .tentative, "short user excerpt is tentative")
        var written = short
        written.keyChanges = [.init(bar: 3, fifths: 1)]
        let withMark = ScoreTonality(written)
        let shown = withMark.presentation(in: 1...4)
        expect(shown.modulations == 0, "written change is not counted as a move")
        expect(shown.regions.map(\.bars) == [1...2, 3...4], "keep the written ranges accessible")
        expect(shown.regions.compactMap(\.key) == [a, b], "independent estimates for written ranges")
        expect(shown.regions.allSatisfy { $0.analysis.strength == .tentative }, "do not offer a short inferred key")
        expect(withMark.presentation(in: 3...4).regions.isEmpty, "signature already in force")
        expect(withMark.presentation(in: 5...7).regions.isEmpty, "disjoint requests")
        written.keyChanges = [.init(bar: 2, fifths: 1, offset: 2)]
        let mid = ScoreTonality(written)
        expect(mid.changes.first?.offset == 2, "mid-bar change retained at its exact beat")
        expect(mid.presentation(in: 1...4).regions.isEmpty, "no invented barline for a mid-bar change")

        let tones = [a, b, a]
            .flatMap { k in
                Array(repeating: major.map { 48 + k.tonic + $0 }, count: 4).flatMap { $0 }
            }
        var stable = exercise(tones)
        let raw = ScoreTonality(stable).map(in: 1...24)
        expect(raw.modulations == 2, "both directions retained for diagnostics")
        let steady = ScoreTonality(stable).presentation(in: 1...24)
        expect(steady.regions.isEmpty, "even a strong inferred boundary stays out of the practice tab")
        expect(steady.overview.strength == .tentative, "multiple tonal centers cannot set the example key")
        let passage = ScoreTonality(stable).presentation(in: 9...16)
        expect(passage.overview.key == b && passage.overview.strength == .clear, "clean excerpt can set the key")
        stable.keyChanges = [.init(bar: 17, fifths: 0, offset: 0)]
        stable.keySignature = 1
        let combined = ScoreTonality(stable)
        let mixed = combined.presentation(in: 1...24)
        expect(mixed.regions.map(\.bars) == [1...16, 17...24], "never split a mixed written range by inferred key")
        let first = mixed.regions[0].analysis
        expect(first.key == combined.analyze(1...16).key, "do not borrow a key from a hidden region")
        expect(first.strength != .clear, "written range with conflicting evidence needs confirmation")
        expect(first.strength == combined.presentation(in: 1...16).overview.strength, "same decision when selected")
        stable.keyChanges = []
        stable.keySignature = 0
        stable.checkBars = [8, 9, 16, 17]
        let warned = ScoreTonality(stable).presentation(in: 1...24)
        expect(warned.regions.isEmpty, "warnings cannot expose unnotated boundaries")
        stable.keyChanges = [.init(bar: 9, fifths: 1), .init(bar: 17, fifths: 0)]
        let sections = ScoreTonality(stable).presentation(in: 1...24)
        expect(sections.regions.map(\.id) == [1, 9, 17], "reader warnings do not hide notation")
        expect(sections.modulations == 0, "no implied automatic changes for written regions")
        expect(sections.regions.allSatisfy { $0.previous == nil }, "written changes have no inferred source")
        var lesson = exercise(Array(tones.prefix(16)) + Array(tones.dropFirst(32).prefix(16)))
        lesson.keyChanges = [.init(bar: 5, fifths: 1)]
        for flagged in [[], [5, 6], [3, 4]] {
            lesson.checkBars = flagged
            let index = ScoreTonality(lesson)
            let seen = index.presentation(in: 1...8).regions[1].analysis
            let direct = index.presentation(in: 5...8).overview
            expect(seen.key == b && direct.key == b, "current range keeps its own G major estimate")
            expect(seen.strength == (flagged.contains(5) ? .tentative : .clear), "only warnings in this region count")
            expect(direct.strength == seen.strength, "viewing or practising the same range agrees")
        }
        let sparse = ScoreTonality(exercise([60, 60, 60, 60])).presentation(in: 1...1)
        expect(sparse.overview.key == nil && sparse.regions.isEmpty, "sparse material has no key strip")
    }

    static func main() throws {
        transpositions()
        harmony()
        spelling()
        boundaries()
        unisonTremolo()
        material()
        chromaticBackground()
        try sections()
        try modulation()
        rapidChanges()
        homeKey()
        presentation()
        print(
            "PASS \(checks) tonality checks · keys, modulations, ranges, ties, signatures, actual takes, MIDI, MusicXML and MXL"
        )
    }
}
