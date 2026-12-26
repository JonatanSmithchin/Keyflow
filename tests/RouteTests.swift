import Foundation

extension TestHarness {
    @MainActor static func checkRoutes(_ root: URL) throws {
        checkPrintedNavigation()
        func barline(_ left: Bool, _ text: String) -> String {
            "<barline location=\"\(left ? "left" : "right")\">\(text)</barline>"
        }
        func sound(_ attributes: String) -> String { "<sound \(attributes)/>" }
        func read(_ left: [Int: String], _ right: [Int: String]) throws -> Lesson {
            let bars = (1...6)
                .map { i in
                    let key = i == 4 ? "<attributes><key><fifths>3</fifths></key></attributes>" : ""
                    let settings =
                        i == 1
                        ? "<attributes><divisions>8</divisions><key><fifths>-2</fifths></key><time><beats>3</beats><beat-type>4</beat-type></time></attributes>"
                        : ""
                    return """
                        <measure number="\(i)">\(left[i] ?? "")\(settings)\(key)
                        <note><pitch><step>C</step><alter>\(i%2)</alter><octave>\(i+1)</octave></pitch>
                        <duration>24</duration><voice>1</voice><type>half</type><dot/></note>\(right[i] ?? "")</measure>
                        """
                }
            let xml = "<score-partwise version=\"4.0\"><part id=\"P\">\(bars.joined())</part></score-partwise>"
            return try ScoreCodec.musicXML(Data(xml.utf8), title: "check")
        }
        func verify(_ lesson: Lesson, _ bars: [Int]) throws {
            let reopened = try ScoreCodec.musicXML(ScoreCodec.write(lesson), title: "again")
            for var l in [lesson, reopened] {
                check(l.sane && l.playOrder == nil, "default order always written, even with printed signs")
                check(PlaybackRoute(l).visits.map(\.bar) == Array(1...6), "default written clock")
                l.playOrder = l.suggestedOrder
                check(l.playOrder != nil && PlaybackRoute(l).visits.map(\.bar) == bars, "suggestion \(bars)")
                let midi = try MIDIFile.read(MIDIFile.score(l), title: "notes")
                check(
                    midi.parts.map(\.pitch) == bars.map { l.parts[$0 - 1].pitch }, "MIDI route replays on each pass")
                for (i, b) in bars.enumerated() {
                    check(midi.fifths(at: i + 1) == l.fifths(at: b), "key signature at jump \(b)")
                    check(midi.parts[i].beat == Double(i * 3), "absolute times after jump")
                }
            }
        }
        let forward = barline(true, "<repeat direction=\"forward\"/>")
        let back = barline(false, "<repeat direction=\"backward\"/>")
        let first = barline(true, "<ending number=\"1\" type=\"start\"/>")
        let second = barline(true, "<ending number=\"2\" type=\"start\"/>")
        let stop = barline(false, "<ending number=\"1\" type=\"stop\"/><repeat direction=\"backward\"/>")
        let end = barline(false, "<ending number=\"2\" type=\"discontinue\"/>")
        let endings = try read([2: forward, 4: first, 5: second], [4: stop, 5: end])
        try verify(endings, [1, 2, 3, 4, 2, 3, 5, 6])
        try verify(read([:], [2: back, 5: back]), [1, 2, 1, 2, 3, 4, 5, 3, 4, 5, 6])
        try verify(
            read([2: forward], [3: barline(false, "<repeat direction=\"backward\" times=\"3\"/>")]),
            [1, 2, 3, 2, 3, 2, 3, 4, 5, 6])
        try verify(read([:], [3: sound("fine=\"yes\""), 6: sound("dacapo=\"yes\"")]), [1, 2, 3, 4, 5, 6, 1, 2, 3])
        let jump = try read(
            [2: sound("segno=\"a\""), 6: sound("coda=\"b\"")], [3: sound("tocoda=\"b\""), 5: sound("dalsegno=\"a\"")])
        try verify(jump, [1, 2, 3, 4, 5, 2, 3, 6])
        let bad = try read([2: sound("segno=\"other\"")], [6: sound("dalsegno=\"missing\"")])
        check(bad.suggestedOrder == nil && bad.navigation?.count == 2, "no unmatched segno suggestion")
        check(
            try read([1: forward, 2: forward], [4: back, 6: back]).suggestedOrder == nil,
            "nested repeat requires review")
        check(
            try read([:], [6: sound("dacapo=\"yes\" time-only=\"2\"")]).suggestedOrder == nil,
            "custom pass restriction")
        for invalid in [
            "", "4-2", "0,3", "1-7", "1,,2", "2-3-5", "1,9999999999999999999999999", "x",
            String(repeating: "1,", count: 130) + "2",
        ] {
            check((try? PlayOrder(text: invalid, bars: 6)) == nil, "reject malformed route \(invalid.prefix(20))")
        }
        let order = try PlayOrder(text: "1–3，4、2-3, 5至6", bars: 6)
        check(order == endings.suggestedOrder, "localized grammar, merge only adjoining bars")
        let review = ImportModel()
        review.startEdit(endings)
        try review.setOrder(order)
        check(review.draft.playOrder == order, "assign order in proofreading")
        review.undo()
        check(
            review.draft.playOrder == nil && review.draft.navigation == endings.navigation,
            "undo leaves printed signs intact")
        let studio = Studio()
        studio.audio.disabled = true
        studio.startSession(dataAt: root, hardware: false)
        try studio.storeScore(endings, source: nil)
        try studio.saveOrder(order, for: endings.id)
        studio.tempo = 60
        studio.replay(demo: true)
        let bars = [1, 2, 3, 4, 2, 3, 5, 6]
        check(
            studio.steps.count == 6 && studio.events.count == 8 && studio.until == 24, "only demonstration expanded")
        check(studio.guideIDs.count == 8, "guide in all passes")
        studio.togglePause()
        for (i, bar) in bars.enumerated() {
            let t = Double(i * 3)
            studio.seek(to: t)
            check(studio.nowBar == bar && studio.progressBeat == Double((bar - 1) * 3), "seek to pass \(i)")
            check(
                studio.playbackVisit == i && studio.cursor == bar - 1 && studio.lit == [endings.parts[bar - 1].pitch],
                "visit cursor and highlighted key")
            studio.skipPlayback(-1)
            check(studio.nowBar == bars[max(0, i - 1)] && studio.playbackVisit == max(0, i - 1), "previous visit")
            if i > 0 {
                studio.skipPlayback(1)
                check(studio.nowBar == bar, "next visit")
            }
        }
        studio.seek(to: 11.9)
        let upcoming = studio.rollWindow(at: studio.progressBeat)
        check(
            upcoming.filter { $0.distance > 0 }.first?.pitch == endings.parts[1].pitch,
            "roll previews repeated bar across jump")
        studio.stopReplay()
        studio.selectRange(2, 3)
        studio.replay(demo: true)
        check(studio.until == 6 && studio.events.count == 2 && studio.nowBar == 2, "selection takes precedence")
        studio.stopReplay()
        studio.shutdown()
        let next = Studio()
        next.audio.disabled = true
        next.startSession(dataAt: root, hardware: false)
        defer { next.shutdown() }
        check(next.lesson.playOrder == order, "save and reopen by score ID")
        try next.saveOrder(nil, for: next.lesson.id)
        check(next.lesson.playOrder == nil && next.lesson.navigation == endings.navigation, "reset to linear")
        var short = endings
        short.playOrder = try PlayOrder(text: "1-3,1-2", bars: 6)
        short.shortBars = [.init(bar: 1, beats: 1, pickup: true), .init(bar: 3, beats: 2, pickup: false)]
        short.pedalSigns = [.init(beat: 3, kind: .start, line: false), .init(beat: 10, kind: .stop, line: false)]
        let route = PlaybackRoute(short)
        check(route.visits.map(\.at) == [0, 1, 4, 6, 7] && route.duration == 10, "pickups repeated in real time")
        check(route.written(short, at: 6) == 2 && route.written(short, at: 7) == 3, "short bar and re-entry")
        let pedals = route.pedals(short, seconds: 1)
        check(
            pedals.map(\.time) == [1, 6, 7, 10] && pedals.map(\.down) == [true, false, true, false],
            "reset pedal at jump")
        print("PASS play order, repeat counts, endings, D.C., D.S., Coda, Fine, reset, seek, pickups, CC64 and MIDI")
    }
}

extension TestHarness {
    static func checkPrintedNavigation() {
        let row = PrintedSystem(id: 0, top: 10, bottom: 19, edge: [0, 32, 64], lo: 0, hi: 30)
        func glyph(_ code: Int, _ x: Double, _ y: Double = 10) -> PrintGlyph {
            PrintGlyph(code: code, x: x, y: y, size: 4)
        }
        func dots(_ code: Int, _ x: Double) -> [PrintGlyph] {
            [9.5, 10.5, 18.5, 19.5].map { glyph(code, x, $0) }
        }
        func event(_ x: Double, _ dot: Bool = false) -> PrintedEvent {
            PrintedEvent(
                x: x, y: 10, glyphs: [glyph(0xe0a4, x - 0.6, 9.5)], duration: dot ? 1.5 : 1, stem: nil,
                stemUp: true, flags: 0, small: false, rest: false, dot: dot, hand: .right)
        }
        func read(_ glyphs: [PrintGlyph], _ bar: Int = 1, _ dotted: Bool = false) -> [NavigationMark.Kind] {
            let a = row.edge[bar - 1]
            let parsed = VectorDecoder.printedNavigation(
                glyphs, row: row, bar: bar, from: a, to: row.edge[bar],
                events: [event(a + 8), event(a + 27, dotted)])
            check(parsed.allSatisfy { $0.bar == bar }, "printed marks belong to the intended bar")
            return parsed.map(\.kind)
        }
        for code in [0xe1e7, 0xe044] {
            check(read(dots(code, 2) + dots(code, 30)) == [.forward, .backward], "pair of repeat columns")
            check(read(Array(dots(code, 30).prefix(2))).isEmpty, "dots on one staff")
            check(read(dots(code, 22)).isEmpty, "inside the music")
        }
        check(read([glyph(0xe043, 2), glyph(0xe043, 2, 19)]) == [.forward], "one double-dot glyph per staff")
        check(read(dots(0xe1e7, 28), 1, true).isEmpty, "dotted chord belongs to the note, even near the barline")
        check(read(dots(0xe044, 28), 1, true) == [.backward], "distinct repeat glyph after dotted chord")
        check(read([glyph(0xe040, 0), glyph(0xe041, 32)]) == [.forward, .backward], "repeat on boundary itself")
        check(
            read([glyph(0xe042, 32)]) == [.backward] && read([glyph(0xe042, 32)], 2) == [.forward],
            "double repeat gives two different bars")
        check(
            read([glyph(0xe045, 26), glyph(0xe046, 12), glyph(0xe047, 4), glyph(0xe048, 9)]) == [
                .dalSegno, .daCapo, .segno, .coda,
            ], "dedicated navigation glyphs")
        check(read([glyph(0xe04a, 2), glyph(0xe049, 29)]) == [.segno, .coda], "alternate navigation glyphs")
    }
}
