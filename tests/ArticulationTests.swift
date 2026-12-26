import Foundation

extension TestHarness {
    @MainActor static func checkArticulation() throws {
        func note(_ pitch: String, _ d: Int, _ type: String, _ ornaments: String = "", _ scale: String = "") -> String
        {
            let adjustment =
                scale.isEmpty
                ? ""
                : "<time-modification><actual-notes>2</actual-notes><normal-notes>1</normal-notes></time-modification>"
            return """
                <note><pitch><step>\(pitch)</step><octave>4</octave></pitch><duration>\(d)</duration><voice>1</voice><type>\(type)</type>\(adjustment)<staff>1</staff><notations>\(ornaments)</notations></note>
                """
        }
        func trem(_ type: String, _ strokes: Int) -> String {
            "<ornaments><tremolo type=\"\(type)\">\(strokes)</tremolo></ornaments>"
        }
        let detached = note("C", 4, "quarter", "<articulations><staccato/></articulations>")
        let repeatKey = note("C", 4, "quarter", trem("single", 2))
        let pair = note("D", 4, "half", trem("start", 2), "half") + note("G", 4, "half", trem("stop", 2), "half")
        let doc = """
            <score-partwise version="4.0"><part id="P">
            <measure number="1"><attributes><divisions>4</divisions><time><beats>4</beats><beat-type>4</beat-type></time><staves>2</staves></attributes>
            \(detached)\(repeatKey)\(pair)
            <backup><duration>16</duration></backup>
            <note><pitch><step>B</step><octave>2</octave></pitch><duration>16</duration><voice>5</voice><type>whole</type><staff>2</staff><notations><articulations><tenuto/></articulations></notations></note>
            </measure></part></score-partwise>
            """
        var lesson = try ScoreCodec.musicXML(Data(doc.utf8), title: "rhythmic articulation")
        lesson.tempo = 60
        let other = try ScoreCodec.musicXML(ScoreCodec.write(lesson), title: "copy")
        for score in [lesson, other] {
            let notes = score.parts.filter { $0.hand == .right }
            check(
                notes.count == 4 && notes.allSatisfy { $0.rhythm?.groups.isEmpty == true },
                "tremolo 2:1 is not a tuplet")
            check(notes.compactMap(\.tremolo).map(\.kind) == [.single, .start, .stop], "single and paired slashes")
            let played = score.steps(.right).flatMap(\.keys)
            let expected = [60, 60, 60, 60, 60, 62, 67, 62, 67, 62, 67, 62, 67]
            check(played.map(\.pitch) == expected, "four equal re-strikes and eight alternating attacks")
            check(played.map(\.beat) == [0] + (4..<16).map { Double($0) / 4 }, "absolute onset times")
            let m = Studio()
            m.audio.disabled = true
            m.navigate(.score)
            m.imported = [score]
            m.choose(Lesson.library.count)
            m.tempo = 60
            m.replay(demo: true)
            let high = m.events.filter { $0.hand == .right }
            check(
                high.map(\.pitch) == expected && high.map(\.time) == played.map(\.beat),
                "demonstration and grading agree")
            check(m.until == 4 && m.events.filter { $0.hand == .left }.count == 1, "no duplicated accompaniment")
            check(abs(high[0].duration - 0.58) < 0.000001, "detached gate")
            m.dragPlayback(to: 0.58)
            check(m.lit == [47], "detached key lifts before next onset")
            for n in high.dropFirst() {
                m.dragPlayback(to: n.time)
                check(m.lit == [n.pitch, 47], "held bass underneath repeated notes")
                check(
                    m.currentScoreEvents(1)
                        .contains(where: {
                            if case .note(let key) = $0 { return key.pitch == n.pitch }
                            return false
                        }), "both tremolo endpoints highlight at the right attack")
                m.dragPlayback(to: n.time + n.duration + 0.001)
                check(m.lit == [47], "re-strike has a real release")
            }
            m.stopReplay()
            let output = try MIDIFile.read(MIDIFile.score(score), title: "test")
            let staff = output.parts.filter { $0.hand == .right }
            check(
                staff.map(\.pitch) == expected && staff.map(\.beat) == played.map(\.beat),
                "MIDI re-articulates same pitch")
            for (on, raw) in zip(high, staff) {
                check(abs(on.duration - raw.length) < 1.0 / 10080.0, "MIDI note-off within one tick")
            }
        }
        var tied = StaffNote(beat: 0, key: Target(65, 0, 1), hand: .right, tieOut: true)
        tied.changeSymbols { $0.tremolo = .init(kind: .single, strokes: 2) }
        check(lesson.measured([tied]).count == 1, "never re-attack a tie")
        tied.tieOut = false
        tied.changeSymbols { $0.tremolo = .init(kind: .unmeasured, strokes: 0) }
        check(lesson.measured([tied]).count == 1, "no invented pulse for unmeasured roll")
        let editor = ImportModel()
        editor.startEdit(lesson)
        let selected = lesson.parts.first { $0.hand == .right && $0.beat == 1 }!
        editor.select(selected)
        editor.setRepetitions(3)
        check(
            editor.draft.steps(.right).count == 17 && editor.selected?.tremolo?.strokes == 3, "manual repeated notes")
        editor.undo()
        check(editor.selected?.tremolo?.strokes == 2 && editor.draft.steps(.right).count == 13, "undo slash")
        print(
            "PASS staccato, measured, unmeasured and two-note tremolo, same-key re-strike, grading, MIDI, edit, undo")
    }
}
