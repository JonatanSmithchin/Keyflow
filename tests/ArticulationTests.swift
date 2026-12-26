import Foundation

extension TestHarness {
    @MainActor static func checkArticulation() throws {
        try checkTiedVoices()
        try checkUnisonArticulation()
        try checkUnpairedCorrection()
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
        let on = note("D", 4, "half", trem("start", 2), "half")
        let ends = [
            note("G", 4, "half", trem("stop", 1), "half"),
            note("G", 4, "quarter"),
            note("G", 4, "quarter", trem("stop", 2), "half"),
            note("G", 4, "half", trem("stop", 2), "half").replacingOccurrences(of: "<voice>1", with: "<voice>2"),
        ]
        for ending in ends {
            let broken = doc.replacingOccurrences(of: pair, with: on + ending)
            let score = try ScoreCodec.musicXML(Data(broken.utf8), title: "pair")
            for candidate in [score, try ScoreCodec.musicXML(ScoreCodec.write(score), title: "partial")] {
                check(
                    candidate.checkBars == [1] && candidate.reviewReasons?[1]?.contains("震音") == true,
                    "invalid pair needs review")
                let after = candidate.measured(candidate.playable(.right)).filter { $0.beat >= 2 }
                check(after.map(\.beat) == [2, 3] && after.map(\.pitch) == [62, 67], "no invented alternation")
                let midi = try MIDIFile.read(MIDIFile.score(candidate), title: "check")
                check(
                    midi.parts.filter { $0.hand == .right && $0.beat >= 2 }.map(\.pitch) == [62, 67],
                    "MIDI preserves two written attacks")
            }
        }
        let missing = doc.replacingOccurrences(of: trem("start", 2), with: "")
        let unmatched = try ScoreCodec.musicXML(Data(missing.utf8), title: "missing start")
        check(unmatched.checkBars == [1] && unmatched.reviewReasons?[1]?.contains("震音") == true, "orphan stop")
        check(lesson.checkBars.isEmpty && other.checkBars.isEmpty, "valid pairs don't require review")
        let protected = ImportModel()
        protected.startEdit(lesson)
        for endpoint in lesson.parts where endpoint.tremolo?.paired == true {
            protected.select(endpoint)
            protected.setRepetitions(nil)
            check(
                !protected.canRemoveUnpaired && protected.undoStack.isEmpty && protected.draft.parts == lesson.parts,
                "valid endpoints cannot be removed individually")
        }
        var partial = unmatched
        partial.reviewReasons?[1]?.append("。符头位置待核对")
        // The other note deliberately lost only its start glyph. Its
        // incomplete 2:1 modification remains a separate grouping issue.
        let retained = partial.reviewReasons![1]!.components(separatedBy: "。").filter { $0 != Tremolo.review }
        check(
            retained.contains("符头位置待核对") && retained.contains { $0.contains("连音") },
            "fixture also carries independent grouping and location warnings")
        protected.startEdit(partial)
        protected.select(partial.parts.first { $0.tremolo?.kind == .stop }!)
        protected.setRepetitions(nil)
        check(
            protected.selected?.rhythm?.unit == .quarter && protected.selected?.rhythm?.modification == nil
                && protected.selected?.length == 1 && protected.reviewReason(1) == retained.joined(separator: "。"),
            "strip the 2:1 scale without stretching the written endpoint or losing another reason")
        check(
            protected.draft.parts.filter { $0.tremolo?.kind == .single }.count == 1
                && protected.draft.parts.first { $0.hand == .right }?.signs.contains(.staccato) == true,
            "unrelated measured roll and articulation survive")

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
        var touch = lesson
        var chord = [StaffNote]()
        for (i, sign) in [ScoreSign.staccatissimo, .staccato, .detachedLegato, .tenuto].enumerated() {
            let beat = Double(i)
            var note = StaffNote(beat: beat, key: Target(60, 0, 1), hand: .right)
            note.changeSymbols { $0.signs = [sign, i.isMultiple(of: 2) ? .marcato : .accent] }
            let third = StaffNote(beat: beat, key: Target(64, 0, 1), hand: .right)
            var other = StaffNote(beat: beat, key: Target(72, 0, 1), hand: .right)
            other.voice = 2
            let bass = StaffNote(beat: beat, key: Target(41, 0, 1), hand: .left)
            chord += [note, third, other, bass]
        }
        touch.engraved = chord.sorted(by: StaffNote.order)
        for test in [touch, try ScoreCodec.musicXML(ScoreCodec.write(touch), title: "touch")] {
            let attacks = test.attacks(test.playable(.both), from: 0, to: 4)
            check(
                attacks.count == 16 && test.parts.filter { !$0.signs.isEmpty }.count == 4,
                "one printed sign per chord")
            for hit in attacks {
                let i = Int(hit.at)
                let joined = hit.pitch == 60 || hit.pitch == 64
                let held = joined ? [0.32, 0.58, 0.78, 1][i] : 0.94
                check(
                    abs(hit.held(forMIDI: false) - held) < 1e-8,
                    "articulation on matching hand/voice only \(hit.pitch)")
                check(hit.velocity(80) == (joined ? (i.isMultiple(of: 2) ? 106 : 96) : 80), "emphasis on chord only")
            }
            let midi = try MIDIFile.read(MIDIFile.score(test), title: "CC")
            for hit in midi.parts {
                let expected = [60, 64].contains(hit.pitch) ? [0.32, 0.58, 0.78, 1][Int(hit.beat)] : 1
                check(abs(hit.length - expected) < 1.0 / 10080, "release in MIDI")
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

extension TestHarness {
    @MainActor static func checkTiedVoices() throws {
        func note(_ t: Double, _ d: Double, _ v: Int, _ incoming: Bool = false, _ outgoing: Bool = false) -> StaffNote
        {
            StaffNote(beat: t, key: Target(60, 0, d), hand: .right, tieIn: incoming, tieOut: outgoing, voice: v)
        }
        let long = note(0, 2, 1, false, true)
        let short = note(0, 1, 2, false, true)
        let firstEnd = note(1, 1, 2, true)
        let secondEnd = note(2, 2, 1, true)
        var l = Lesson(title: "polyphonic unison", caption: "", tempo: 60, targets: [])
        l.barCount = 1
        for leading in [[long, short], [short, long]] {
            l.engraved = leading + [firstEnd, secondEnd]
            let round = try ScoreCodec.musicXML(ScoreCodec.write(l), title: "same pitch")
            for score in [l, round] {
                let arcs = score.curves().filter { $0.kind == .tie }
                check(
                    arcs.count == 2 && arcs.allSatisfy { $0.from.voice == $0.to.voice },
                    "both voice-specific ties survive")
                let sounded = score.playable(.right)
                check(sounded.count == 1 && sounded.first?.length == 4, "one physical attack, longest tie")
                let exported = try MIDIFile.read(MIDIFile.score(score), title: "tie")
                check(
                    exported.parts.count == 1 && exported.parts[0].length == 4, "no phantom MIDI attack on either tie"
                )
                let editor = ImportModel()
                editor.startEdit(score)
                guard let a = arcs.first(where: { $0.from.voice == 1 }) else { throw ScoreFailure("first voice") }
                editor.select(a.from)
                editor.toggle(.accent)
                check(
                    editor.selected?.voice == 1 && editor.selected?.signs.contains(.accent) == true,
                    "can edit one voice at a shared coordinate")
                editor.undo()
                editor.select(a.to)
                editor.remove()
                check(
                    editor.draft.curves().filter { $0.kind == .tie }.map { $0.from.voice } == [2],
                    "remove only the matching tie")
                editor.undo()
                check(editor.draft.curves().filter { $0.kind == .tie }.count == 2, "undo restores both voices")
            }
        }
        l.engraved = [long, note(1, 0.5, 2), secondEnd]
        let times = l.playable(.both).map(\.beat)
        check(times == [0, 1], "re-strike in a different voice does not sever a tie")
        let midi = try MIDIFile.read(MIDIFile.score(l), title: "voice")
        check(
            midi.parts.map(\.beat) == [0, 1] && midi.parts.map(\.length) == [1, 3],
            "a re-strike takes over the longer sustained key")
        let player = Studio()
        player.audio.disabled = true
        player.navigate(.score)
        player.imported = [l]
        player.choose(Lesson.library.count)
        player.tempo = 60
        player.replay(demo: true)
        check(player.events.map(\.time) == [0, 1], "no third attack when one voice is re-articulated")
        player.dragPlayback(to: 3)
        check(player.lit == [60], "scrub through another voice's release on the same pitch")
        player.stopReplay()
        l.engraved = [long, note(2, 2, 3, true)]
        check(
            l.playable(.right).count == 1 && l.curves().count == 1, "unambiguous voice renumbering between measures")
        let v2 = note(0, 2, 2, false, true)
        l.engraved = [long, v2, note(2, 2, 1, true), note(2, 2, 2, true)]
        check(
            l.curves().count == 2 && l.curves().allSatisfy { $0.from.voice == $0.to.voice },
            "parallel ties to a shared endpoint")
        let editor = ImportModel()
        editor.startEdit(l)
        editor.select(v2)
        editor.remove()
        check(
            editor.draft.curves().count == 1 && editor.draft.curves()[0].to.voice == 1,
            "detach only the selected voice")
        print("PASS shared-pitch ties, concurrent voices, renumbered continuation, independent edits, MIDI and seek")
    }
}

extension TestHarness {
    @MainActor static func checkUnpairedCorrection() throws {
        for kind in ["start", "stop"] {
            let xml = """
                <score-partwise><part id="p"><measure number="1">
                <attributes><divisions>1</divisions><time><beats>4</beats><beat-type>4</beat-type></time></attributes>
                <note><pitch><step>E</step><octave>4</octave></pitch><duration>2</duration><voice>1</voice>
                <type>half</type><staff>1</staff><notations><articulations><accent/></articulations>
                <ornaments><tremolo type="\(kind)">2</tremolo></ornaments></notations></note>
                <note><rest/><duration>2</duration><voice>1</voice><type>half</type><staff>1</staff></note>
                </measure></part></score-partwise>
                """
            let l = try ScoreCodec.musicXML(Data(xml.utf8), title: "incomplete")
            let f = ImportModel()
            f.startEdit(l)
            check(f.canRemoveUnpaired && f.draft.checkBars == [1], "only a broken pair offers removal")
            f.confirmBar()
            check(
                f.draft.parts == l.parts && f.draft.checkBars.isEmpty && f.canRemoveUnpaired, "confirm does not edit")
            f.setRepetitions(2)
            check(f.draft.parts == l.parts, "cannot turn a pair into a single roll")
            f.setRepetitions(nil)
            check(
                !f.canRemoveUnpaired && f.selected?.tremolo == nil && f.selected?.signs == [.accent]
                    && f.draft.restMarks == l.restMarks && f.draft.checkBars.isEmpty,
                "discard only that endpoint, retaining the main note, accent, rest and confirmation state")
            let persisted = try JSONDecoder().decode(Lesson.self, from: JSONEncoder().encode(f.draft))
            let xmlOut = ScoreCodec.write(persisted)
            check(
                !String(decoding: xmlOut, as: UTF8.self).contains("<tremolo"), "removed endpoint stays off the page")
            let restored = try ScoreCodec.musicXML(xmlOut, title: "reopen")
            // Piano exports include the other staff, even for a one-hand
            // input. Compare every rest on both staves with the untouched
            // export, then check the two-beat rest at its original address.
            let source = try ScoreCodec.musicXML(ScoreCodec.write(l), title: "untouched")
            let rests = restored.restMarks.filter { $0.hand == .right }
            check(restored.restMarks == source.restMarks, "no rest added or lost by the correction")
            check(
                restored.parts.count == 1 && restored.parts[0].pitch == 64 && restored.parts[0].length == 2
                    && restored.parts[0].signs == [.accent] && rests.count == 1
                    && rests[0].beat == 2 && rests[0].length == 2
                    && restored.checkBars.isEmpty,
                "paired correction survives MusicXML round trip with original time and rest")
            f.undo()
            check(
                f.draft.parts == l.parts && f.canRemoveUnpaired && f.draft.checkBars.isEmpty,
                "undo removal separately from confirmation")
            f.undo()
            f.setRepetitions(nil)
            check(f.draft.checkBars == [1] && !f.reviewReason(1).contains("时值不一致"), "wait for explicit confirmation")
            f.startEdit(persisted)
            f.reopenBar()
            check(
                f.selected?.tremolo == nil && f.draft.checkBars == [1] && !f.reviewReason(1).contains("时值不一致"),
                "history does not restore an obsolete diagnosis")
        }
        print("PASS explicit orphan start/stop removal, retained gesture, timing, rest, undo, XML and saved state")
    }
}

extension TestHarness {
    @MainActor static func checkUnisonArticulation() throws {
        func tone(_ pitch: Int, _ span: Double, _ voice: Int, _ marks: Set<ScoreSign> = []) -> StaffNote {
            var n = StaffNote(beat: 0, key: Target(pitch, 0, span), hand: .right, voice: voice)
            n.changeSymbols { $0.signs = marks }
            return n
        }
        var lesson = Lesson(title: "shared attack", caption: "", tempo: 60, targets: [])
        lesson.barCount = 1
        // Voice 1 sustains a chord. Only voice 2 should receive the
        // marcato and short gate, even if the two voices share one key.
        let long = tone(60, 2, 1)
        let fast = tone(60, 1, 2, [.marcato, .staccato])
        let extra = [tone(62, 2, 1), tone(65, 1, 2)]
        for pair in [[long, fast], [fast, long]] {
            lesson.engraved = pair + extra
            let score = lesson.parts
            let physical = PlaybackRoute(lesson).attacks(lesson, hand: .right)
            let velocity = physical.map { $0.velocity(84) }
            check(
                physical.map(\.pitch) == [60, 62, 65] && velocity == [110, 84, 110],
                "emphasis follows its own chord, independent of the shared head's order")
            check(
                physical.map { $0.held(forMIDI: true) } == [2, 2, 0.58]
                    && physical.first?.held(forMIDI: false) == 1.88,
                "shared key follows the longer sounding voice, not the accent's gate")
            check(
                lesson.parts == score && lesson.steps(.both).flatMap(\.keys).count == 3,
                "one practice target without flattening the two printed parts")
            let data = MIDIFile.score(lesson)
            let round = try MIDIFile.read(data, title: "touch")
            check(
                round.parts.count == 3 && round.parts.first?.length == 2
                    && data.range(of: Data([0x90, 60, 110])) != nil && data.range(of: Data([0x90, 62, 84])) != nil,
                "MIDI preserves emphasis, isolation and release")
            let player = Studio()
            player.audio.disabled = true
            player.navigate(.score)
            player.imported = [lesson]
            player.choose(Lesson.library.count)
            player.tempo = 60
            player.replay(demo: true)
            let events = player.events.sorted { $0.pitch < $1.pitch }
            check(
                events.map(\.velocity) == [111, 85, 111] && events.map(\.duration) == [1.88, 1.88, 0.58],
                "demonstration uses the same independent touch and length")
            player.stopReplay()
        }
        var grace = fast
        grace.changeSymbols { $0.graces = [GraceNote(pitch: 62, slash: true)] }
        var roll = tone(60, 1, 2)
        roll.changeSymbols { $0.tremolo = .init(kind: .single, strokes: 2) }
        for first in [false, true] {
            lesson.engraved = first ? [grace, long] : [long, grace]
            let slurred = PlaybackRoute(lesson).attacks(lesson, hand: .right)
            check(
                slurred.map(\.pitch) == [62, 60] && slurred.map(\.at) == [0, 0.125],
                "one grace and one shared principal, no phantom attack")
            lesson.engraved = first ? [roll, long] : [long, roll]
            let hits = PlaybackRoute(lesson).attacks(lesson, hand: .right)
            let times = [0, 0.25, 0.5, 0.75]
            check(
                hits.map(\.at) == times && lesson.steps(.both).map(\.beat) == times,
                "a concurrent sustained key does not erase or stretch measured strokes")
            let round = try MIDIFile.read(MIDIFile.score(lesson), title: "overlap")
            check(
                round.parts.map(\.beat) == times && round.parts.last?.length == 1.25,
                "four measured strikes and the remaining hold")
        }
        print("PASS shared-pitch emphasis, independent chord gates, grace, tremolo, MIDI and live targets")
    }
}
