import Foundation

/// Acceptance checks for a locally supplied, 13-page LilyPond engraving.
/// Its file, pages and extracted data stay out of version control. No values
/// here are used by the app to identify, repair or play a score.
extension TestHarness {
    @MainActor static func checkReferenceScore(_ path: String) async throws {
        let url = URL(fileURLWithPath: path)
        let pages = try Recognition.inspect(url)
        check(pages == 13, "reference edition has 13 pages")
        let score = try await Recognition.read(url, options: .init(first: 1, last: pages))
        check(score.sane && score.meter == 4 && score.denominator == 4, "valid common-time score")
        check(score.noTempo && score.tempo == 76, "opus number is not tempo")
        let pageStarts = [1, 13, 23, 33, 41, 56, 71, 83, 93, 103, 113, 123, 133]
        check(score.sourcePages == pageStarts && score.bars == 138, "printed page numbers and final measure")
        check(score.systems?.flatMap(\.measures).map(\.bar) == Array(1...138), "one address per bar")
        for b in 1...138 {
            check(score.fifths(at: b) == ((41...82).contains(b) ? -5 : 4), "key at bar \(b)")
        }
        func notes(_ bar: Int, _ hand: Hand) -> [StaffNote] {
            score.parts.filter { $0.hand == hand && Int($0.beat) / score.meter + 1 == bar }
        }
        let start = notes(1, .left)
        let continuation = notes(2, .left)
        check(start.map(\.pitch) == [44, 56] && start.allSatisfy(\.tieOut), "first chord and two ties")
        check(continuation.map(\.pitch) == [44, 56] && continuation.allSatisfy(\.tieIn), "tie destination chord")
        let firstAttacks = score.playable(.left).filter { $0.beat < 8 }
        check(firstAttacks.count == 2 && firstAttacks.allSatisfy { $0.length == 8 }, "no second attack on ties")
        let b3 = notes(3, .left)
        check(b3.map(\.pitch) == [37, 49, 56, 61, 64, 61, 56, 49, 56, 61, 64, 61, 56], "bass chord and fourths")
        check(Set(b3.map(\.beat)).count == 12 && notes(3, .right).isEmpty, "a chord is a single onset")
        check(score.restMarks.contains { $0.hand == .right && $0.beat == 8 && $0.length == 4 }, "upper staff rest")
        check(
            score.parts.allSatisfy {
                $0.rhythm?.matches($0.length, denominator: 4) == true && $0.anchor?.valid == true
            },
            "exact sounding duration and original location of each head")
        check(
            score.restMarks.allSatisfy {
                $0.anchor?.valid == true && $0.rhythm?.matches($0.length, denominator: 4) == true
            },
            "rest anchors and duration")
        let sextuplets = Dictionary(
            grouping: score.parts.filter { $0.rhythm?.groups.first?.ratio == TupletRatio(6, 4) }
        ) {
            $0.rhythm!.groups.first!.id
        }
        check(sextuplets.count == 192, "numbered and repeated six-note spans across the piece")
        for (_, group) in sextuplets {
            let times = Set(group.map(\.beat)).sorted()
            check(
                times.count == 6
                    && group.allSatisfy {
                        $0.hand == .left && $0.rhythm?.unit == .eighth && $0.rhythm?.elapsed == QuarterSpan(1, 3)
                            && $0.rhythm?.groups.first?.start == ($0.beat == times.first)
                            && $0.rhythm?.groups.first?.stop == ($0.beat == times.last)
                    }, "six events, two beats and one boundary pair")
            for (index, time) in times.enumerated() {
                check(abs(time - times[0] - Double(index) / 3) < 0.0000001, "no accumulated drift")
            }
        }
        check(Set(b3.compactMap { $0.rhythm?.groups.first?.id }).count == 2, "third bar contains two sextuplets")
        check(
            b3.first?.rhythm?.groups.first?.bracket == true && b3.last?.rhythm?.groups.first?.bracket == false,
            "explicit bracket then beam-only 6")
        check(b3.allSatisfy { $0.rhythm?.groups.first?.evidence == .numeral }, "printed numerals")
        check(
            notes(5, .left).allSatisfy { $0.rhythm?.groups.first?.evidence == .repeated }, "continuation from beams")
        for bar in [44, 52, 64, 76] {
            let t = Double(bar * 4 - 1)
            let shared = score.parts.filter { $0.beat == t && $0.pitch == 68 }
            check(
                shared.count == 2 && shared.contains { $0.hand == .left && $0.length == 1.0 / 3 }
                    && shared.contains { $0.hand == .right && $0.length == 1 },
                "cross-staff unison retains both stems")
            let attacks = score.playable(.both).filter { $0.beat == t && $0.pitch == 68 }
            check(attacks.count == 1 && attacks[0].length == 1, "one physical key")
        }
        for bar in [60, 72] {
            let run = notes(bar, .right).filter { $0.rhythm?.modification == TupletRatio(7, 4) }
            check(
                run.count == 7
                    && run.map { $0.rhythm!.elapsed } == Array(repeating: QuarterSpan(2, 7), count: 5) + [
                        QuarterSpan(3, 7), QuarterSpan(1, 7),
                    ], "mixed seven with dot and secondary hook")
            check(
                run.last?.rhythm?.beam(2) == .backward && run.last?.rhythm?.groups.last?.stop == true,
                "seventh note hook")
        }
        for bar in [62, 74] {
            check(
                notes(bar, .right).filter { $0.rhythm?.modification == TupletRatio(3, 2) }.count == 3
                    && notes(bar, .left).allSatisfy { $0.rhythm?.modification == TupletRatio(6, 4) },
                "a numeral between staves belongs to one hand")
        }
        for bar in 1...score.bars {
            for hand in [Hand.left, .right] {
                let a = notes(bar, hand).map { $0.beat + $0.length }
                let b = score.restMarks.filter { $0.hand == hand && Int($0.beat) / 4 + 1 == bar }
                    .map { $0.beat + $0.length }
                check(abs(((a + b).max() ?? 0) - Double(bar * 4)) < 0.000001, "hand finishes on barline")
            }
        }
        print(
            "PASS 192 sextuplets, independent 3:2 and mixed 7:4, 276 bar ends, cross-staff unisons and page anchors")
        let cancelled = score.parts.filter { $0.cancelBeforeAlteration == true }
        check(
            cancelled.map(\.pitch) == [73, 78, 73, 78] && cancelled.allSatisfy { $0.accidental == 1 },
            "natural followed by sharp")
        check(score.checkBars == [45, 48, 53, 56, 65, 68, 77, 80], "all ambiguous beam groups are flagged")
        let reopened = try ScoreCodec.musicXML(ScoreCodec.write(score), title: "Round trip")
        check(
            reopened.parts.filter { $0.cancelBeforeAlteration == true }.map(\.pitch) == cancelled.map(\.pitch),
            "composite accidental saved")
        check(reopened.parts.count == score.parts.count, "no dropped heads on XML export")
        check(
            reopened.parts.filter { $0.rhythm?.groups.first?.ratio == TupletRatio(6, 4) }.count
                == sextuplets.values.map(\.count).reduce(0, +), "unreduced sextuplets after XML export")
        let editor = ImportModel()
        editor.startEdit(score)
        for b in [3, 5, 44, 60, 74, 137] {
            for n in notes(b, .right) + notes(b, .left) {
                guard let a = n.anchor else { continue }
                let first = score.sourceEvent(page: a.page, x: a.x, y: a.y)
                let next = score.sourceEvent(page: a.page, x: a.x, y: a.y, after: first)
                check(first == .note(n) || next == .note(n), "source picks one of two stems at same point")
                editor.focus(.note(n))
                check(editor.selection?.anchor == a && editor.bar == b, "editor anchors and moves to measure")
            }
        }
        let silent = score.restMarks.first { $0.hand == .right && $0.beat == 8 }!
        editor.focusSource(page: 1, x: silent.anchor!.x, y: silent.anchor!.y)
        check(editor.bar == 3 && editor.selection == .rest(silent), "source selects rest")
        let point = b3[0].anchor!
        editor.focusSource(page: 1, x: point.x, y: point.y)
        check(editor.selected == b3[0], "select chord member by y")
        editor.modify(pitch: b3[0].pitch + 1)
        check(editor.selected?.anchor == point, "pitch edits preserve source coordinates")
        editor.undo()
        let studio = Studio()
        studio.audio.disabled = true
        editor.listen(studio)
        let playback = editor.review
        playback.seek(to: 60.0 / Double(score.tempo) / 3.0)
        check(
            playback.currentScoreEvents(3).contains(.note(b3[2]))
                && !playback.currentScoreEvents(3).contains(.note(b3[0])),
            "scrub to second sextuplet attack")
        check(playback.currentScoreEvents(3).contains(.rest(silent)), "rest visible during the other hand")
        editor.stop(studio)
        check(editor.selected == b3[0], "stop restores original click")
        let b5 = notes(5, .right)
        check(
            b5.map(\.pitch) == [68, 69, 68, 67, 68, 73, 76, 75, 73, 75, 73, 72, 73, 76, 80],
            "double sharp and local B sharp")
        check(b5.first?.beat == 16.25 && b5.allSatisfy { $0.length == 0.25 }, "sixteenth rest and upper voice")
        check(notes(7, .right).map(\.pitch).max() == 95, "written 8va and closing hook")
        check(notes(137, .right).count == 4 && notes(137, .right).allSatisfy { $0.length == 4 }, "whole-note seconds")
        check(score.curves().contains { $0.kind == .slur && $0.from.beat < 10 && $0.to.beat > 14 }, "long phrase")
        let firstPedals = (score.pedalSigns ?? []).prefix(4)
        check(
            firstPedals.map(\.beat) == [0, 8, 8, 16] && firstPedals.map(\.kind) == [.start, .stop, .start, .stop],
            "Ped. and star")
        try checkReferencePlayback(score)
        print("PASS Op. 66 full PDF, page boundaries, ties, pedal, key changes, alterations, hands and octave shifts")
    }

    @MainActor private static func checkReferencePlayback(_ score: Lesson) throws {
        // Independent expected times from the written bar grid, never from
        // the playback scheduler. Use a non-integral seconds-per-beat.
        let player = Studio()
        player.audio.disabled = true
        player.navigate(.score)
        player.imported = [score]
        player.choose(Lesson.library.count)
        player.tempo = 137
        player.replay(demo: true)
        let sec = 60.0 / 137
        check(abs(player.until - 138 * 4 * sec) < 1e-9 && player.barTimes.count == 138, "whole-score clock")
        var expected = 0
        var seen = Set<String>()
        let sounded = score.playable(.both)
        for n in sounded { expected += 1 + n.graces.count }
        check(player.events.count == expected, "one onset per physical attack and grace")
        for e in player.events {
            let t = Int((e.time / sec * 10080).rounded())
            check(seen.insert("\(t)-\(e.pitch)").inserted, "no duplicate key at tick \(t)")
        }
        for b in 0..<138 {
            check(abs(player.barTimes[b] - Double(b * 4) * sec) < 1e-9, "absolute bar time")
            player.dragPlayback(to: Double(b * 4) * sec)
            check(player.nowBar == b + 1, "exact seek to bar \(b + 1)")
        }
        for bar in [3, 4, 5, 6, 7] {
            let start = Double((bar - 1) * 4)
            for i in 0..<12 {
                let written = start + Double(i) / 3
                let simultaneous = player.events.filter { abs($0.time - written * sec) < 1e-9 }
                check(simultaneous.contains { $0.hand == .left }, "even sextuplet at \(written)")
                if bar == 5 && [3, 6, 9].contains(i) {
                    check(simultaneous.contains { $0.hand == .right }, "both hands together at \(written)")
                }
            }
        }
        player.stopReplay()
        let midi = try MIDIFile.read(MIDIFile.score(score), title: "local regression")
        check(midi.bars == 138 && midi.tempo == score.tempo, "length and speed of exported MIDI")
        for b in 1...138 {
            check(midi.fifths(at: b) == score.fifths(at: b), "MIDI preserves signatures at \(b)")
        }
        for h in [Hand.left, .right] {
            var expected = [String]()
            var actual = [String]()
            func key(_ beat: Double, _ pitch: Int) -> String { "\(Int((beat * 10080).rounded()))-\(pitch)" }
            for n in score.playable(h) {
                expected += n.fragments(n.length).map { key(n.beat + $0.offset, $0.pitch) }
            }
            for n in midi.parts where n.hand == h { actual.append(key(n.beat, n.pitch)) }
            check(expected.sorted() == actual.sorted(), "MIDI preserves every onset by hand \(h)")
        }
        print("PASS \(expected) piano attacks, 138 bar seeks, three signatures and both MIDI tracks")
    }
}
