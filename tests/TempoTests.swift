import Foundation

extension TestHarness {
    @MainActor static func checkTempo(_ root: URL) throws {
        func load(_ directions: String, _ later: String = "") throws -> Lesson {
            let note =
                "<note><pitch><step>D</step><octave>4</octave></pitch><duration>6</duration><type>half</type><dot/></note>"
            let xml = """
                <score-partwise version="4.0"><part id="P">
                <measure number="1"><attributes><divisions>2</divisions><time><beats>6</beats><beat-type>8</beat-type></time></attributes>
                \(directions)\(note)</measure><measure number="2">\(later)\(note)</measure>
                </part></score-partwise>
                """
            return try ScoreCodec.musicXML(Data(xml.utf8), title: "tempo")
        }
        func printed(_ name: String, _ rate: String, _ dots: Int = 0, _ other: String = "") -> String {
            let marks = String(repeating: "<beat-unit-dot/>", count: dots)
            return
                "<direction><direction-type><metronome><beat-unit>\(name)</beat-unit>\(marks)<per-minute>\(rate)</per-minute></metronome></direction-type>\(other)</direction>"
        }
        let clean = try load("")
        check(clean.noTempo && clean.tempo == 76 && clean.referenceTempo == 76, "no assigned source tempo")
        let words = "<direction><direction-type><words>Allegro con brio</words></direction-type></direction>"
        let text = try load(words)
        check(
            text.tempoWord == "Allegro con brio" && text.tempo == 76 && text.sourceTempo == nil,
            "no invented BPM for words")
        check(TempoMark.term("Op. 66") == nil && TempoMark.term("Presto") == "Presto", "ignore catalog number")
        var practice = text
        practice.tempo = 51
        let practiceData = ScoreCodec.write(practice)
        check(!String(decoding: practiceData, as: UTF8.self).contains("<sound tempo="), "no fake sound command")
        let again = try ScoreCodec.musicXML(practiceData, title: "copy")
        check(
            again.tempo == 51 && again.noTempo && again.tempoWord == text.tempoWord,
            "app speed preserved as preference")
        let legacy = try load(
            "<direction><direction-type><words>Keyflow</words></direction-type><sound tempo=\"36\"/></direction>")
        check(legacy.noTempo && legacy.tempo == 72, "legacy practice rate is not a printed metronome")
        let base = try load(printed("quarter", "60", 1, "<sound tempo=\"90\"/>"))
        check(base.tempo == 180 && base.tempoQuarter == 90 && base.compoundPulses, "dotted quarter per minute")
        check(
            base.sourceTempo == TempoMark(source: .metronome, value: 60, unit: .quarter, dots: 1),
            "printed source unit")
        let play = try load("<sound tempo=\"45\"/>")
        check(play.tempo == 90 && play.sourceTempo?.source == .sound, "MusicXML sound uses quarter units")
        let cases: [(String, Int)] = [
            (printed("quarter", "60"), 120), (printed("eighth", "71"), 71), (printed("quarter", "48", 2), 168),
            (printed("16th", "180"), 90), (printed("eighth", "70.5"), 71), (printed("half", "48"), 192),
            (printed("quarter", "200"), 240), (printed("eighth", "12"), 25),
        ]
        for (mark, n) in cases {
            let original = try load(mark)
            check(original.tempo == n && !original.noTempo, "tempo conversion \(mark)")
            let copy = try ScoreCodec.musicXML(ScoreCodec.write(original), title: "copy")
            check(copy.sourceTempo == original.sourceTempo && original.tempo == copy.tempo, "tempo survives export")
        }
        for invalid in ["nan", "180-190", "0", "-10", "inf", "1e+20", ""] {
            check(try load(printed("quarter", invalid)).noTempo, "reject ambiguous or invalid rate")
        }
        let change = try load("", printed("quarter", "85"))
        check(change.noTempo && change.warnings.contains { $0.contains("变速") }, "later tempo never overwrites start")
        let disputed = try load(printed("quarter", "60", 1, "<sound tempo=\"40\"/>"))
        check(
            disputed.tempo == 180 && disputed.warnings.contains { $0.contains("不同") }, "printed priority with warning"
        )
        let reopened = try MIDIFile.read(MIDIFile.score(base), title: "MIDI")
        check(reopened.tempo == 180 && reopened.sourceTempo?.source == .midi, "MIDI quarter conversion")
        let noTempo = Data([
            0x4D, 0x54, 0x68, 0x64, 0, 0, 0, 6, 0, 0, 0, 1, 0, 96,
            0x4D, 0x54, 0x72, 0x6B, 0, 0, 0, 12, 0, 0x90, 64, 84, 96, 0x80, 64, 0, 0, 255, 47, 0,
        ])
        let plain = try MIDIFile.read(noTempo, title: "untimed")
        check(plain.noTempo && plain.tempo == 76, "MIDI without a tempo")
        func g(_ code: Int, _ x: Double, _ y: Double = 5) -> PrintGlyph { .init(code: code, x: x, y: y, size: 1.8) }
        let figures = [g(0x10030, 9), g(0x10036, 8), g(0x10036, 24), g(0x10036, 25)]
        check(VectorDecoder.startTempo(figures, top: 10) == nil, "isolated PDF digits")
        let number = VectorDecoder.startTempo([g(0xeca5, 3), g(0xecb7, 5)] + figures, top: 10)
        check(
            number == base.sourceTempo.map { TempoMark(source: .pdf, value: $0.value, unit: $0.unit, dots: $0.dots) },
            "ordered metronome figures and augmentation dot")
        var taps = TapTempo()
        for i in 0...2 { taps.tap(Double(i) * 0.5) }
        check(taps.estimate() == nil, "wait for four taps")
        taps.tap(1.02)
        taps.tap(1.5)
        check(taps.estimate() == 120 && taps.times.count == 4, "debounced tap tempo")
        for t in [2.5, 3, 3.5, 4, 4.5, 5, 5.5] { taps.tap(t) }
        check(taps.estimate() == 120 && taps.times.count == 9, "robust to one skipped tap and bounded")
        taps.tap(9)
        check(taps.estimate() == nil && taps.times == [9], "pause resets taps")
        for t in [10.0, 11.0, 12.0] { taps.tap(t) }
        check(taps.estimate(scale: 3) == 180, "tap large beat in 6/8")
        let hit = Hit(pitch: 62, time: 0, beat: 0)
        var a = Attempt(
            grid: Grid(beats: 2, compound: true), lesson: 8, hits: [hit], speed: 60, duration: 2, scoreID: base.id)
        var other = a
        other.scoreID = plain.id
        other.speed = 44
        other.date = a.date.addingTimeInterval(80)
        var unknown = a
        unknown.speed = nil
        unknown.date = other.date
        check(base.recentTempo([other, unknown, a]) == 180, "latest usable take of this score with unit conversion")
        var tooFast = a
        tooFast.date = a.date.addingTimeInterval(30)
        tooFast.speed = 120
        var recent = a
        recent.date = a.date.addingTimeInterval(5)
        recent.speed = 48
        check(
            base.recentTempo([tooFast, recent, a]) == 144 && base.recentTempo([a, recent, tooFast]) == 144,
            "ignore out-of-range converted tempo even on a newer take")
        recent.hits = []
        check(base.recentTempo([tooFast, recent]) == nil, "empty take and unusable rate do not set a tempo")
        a.scoreID = nil
        check(base.recentTempo([other, unknown, a]) == nil, "no match by unstable import index")
        let m = Studio()
        m.audio.disabled = true
        m.startSession(dataAt: root, hardware: false)
        try m.storeScore(base, source: nil)
        m.replay(demo: true)
        check(abs(m.until - 4) < 1e-9, "two 6/8 bars in four seconds")
        m.setPracticeTempo(123)
        check(m.tempo == 180, "no clock change during replay")
        m.stopReplay()
        m.setPracticeTempo(124)
        m.choose(0)
        m.choose(Lesson.library.count)
        check(m.tempo == 124 && m.lesson.sourceTempo == base.sourceTempo, "speed isolation by stable ID")
        m.shutdown()
        let restored = Studio()
        restored.audio.disabled = true
        restored.startSession(dataAt: root, hardware: false)
        check(restored.tempo == 124 && restored.lesson.tempo == 180, "persist speed across launches")
        restored.shutdown()
        print(
            "PASS tempo origins, metronome units/dots, PDF digits, XML and MIDI, tap timing, recent takes and per-score memory"
        )
    }
}
