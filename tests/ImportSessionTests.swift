import Foundation

extension TestHarness {
    @MainActor static func checkReviewNavigation(_ root: URL) throws {
        try checkJoinedReview()
        try checkMIDIChordEditing()
        try checkCurrentFindings(root.appendingPathComponent("Corrections"))
        let m = Studio()
        m.audio.disabled = true
        m.startSession(dataAt: root, hardware: false)
        let source = root.appendingPathComponent("review.pdf")
        let bytes = ExercisePage(1).pdf(pages: 6)
        try bytes.write(to: source)
        guard var score = try VectorDecoder.read(source, first: 1, last: 6), score.bars == 12 else {
            throw ScoreFailure("expected six two-measure pages")
        }
        let f = m.intake
        f.startEdit(score)
        check(f.draft.confirmedReviews == nil, "a structural pass is not a human review")
        score.checkBars = [11, 6, 2, 6]
        let reasons = [2: "休止", 6: "音高与八度", 11: "左手时值"]
        score.reviewReasons = reasons
        score.playOrder = try PlayOrder(text: "1-4,1-12", bars: 12)
        f.load(source, m)
        f.startEdit(score)
        check(f.bar == 2 && f.draft.checkBars == [2, 6, 11] && f.nextReview == 6, "ordered distinct review list")
        f.jump(f.nextReview!)
        check(f.page == 3 && f.undoStack.isEmpty && f.draft.confirmedReviews == nil, "skip without confirming")
        f.select(f.draft.parts.first { $0.beat == 22 && $0.hand == .right }!)
        f.modify(pitch: 90)
        let edited = f.selected
        check(edited?.pitch == 90, "edit before confirming")
        f.recordingPitch = true
        f.confirmBar()
        check(
            f.bar == 11 && f.page == 6 && f.draft.checkBars == [2, 11] && f.review.nowBar == 11
                && f.selected?.beat == 40 && !f.recordingPitch && f.draft.confirmedReviews == [6: reasons[6]!],
            "confirmation advances to the next printed page and disarms MIDI replacement")
        f.listen(m)
        check(
            f.listening && !f.review.events.isEmpty && f.review.events.allSatisfy { (40..<44).contains($0.beat) },
            "audition follows selected measure only, regardless of whole-score repeat order")
        f.confirmBar()
        f.jump(2)
        check(f.bar == 11 && f.draft.checkBars.count == 2, "cannot move while playing a previous bar")
        f.stop(m)
        f.undo()
        check(
            f.bar == 6 && f.page == 3 && f.selected == edited && f.draft.checkBars == [2, 6, 11]
                && f.draft.reviewReasons == reasons && f.draft.confirmedReviews == nil,
            "undo restores exact selection and reasons without reverting a prior edit")
        let rest = f.barRests.last!
        f.selectRest(rest)
        f.confirmBar()
        f.undo()
        check(f.restSelection == rest && f.selected == nil && f.page == 3, "restore selected rest across pages")
        f.confirmBar()
        f.confirmBar()
        check(f.bar == 2 && f.page == 1 && f.draft.checkBars == [2] && f.nextReview == nil, "review wraps once")
        let final = f.barRests.first!
        f.selectRest(final)
        f.confirmBar()
        check(
            f.bar == 2 && f.restSelection == final && f.draft.confirmedReviews == reasons && f.phase == .edit
                && f.draft.checkBars.isEmpty && f.draft.reviewReasons == nil && m.imported.isEmpty,
            "final confirmation stays editable and never saves by itself")
        f.jump(6)
        f.select(edited!)
        f.modify(pitch: 89)
        check(f.draft.confirmedReviews == reasons && f.draft.checkBars.isEmpty, "pitch edit stays reviewed")
        f.listen(m)
        check(f.review.events.contains { $0.pitch == 89 }, "audition includes post-review correction")
        f.stop(m)
        f.reopenBar()
        check(
            f.draft.checkBars == [6] && f.reviewReason(6) == reasons[6] && f.draft.confirmedReviews?[6] == nil
                && f.selected?.pitch == 89,
            "manual reopen restores the old reason and retains edits")
        f.undo()
        f.selectRest(rest)
        f.editRest(length: 0.5)
        check(
            f.draft.checkBars == [6] && f.draft.confirmedReviews?[6] == nil && f.reviewReason(6).contains("空了"),
            "new timing gap supersedes the resolved issue")
        f.undo()
        check(f.draft.confirmedReviews == reasons && f.draft.checkBars.isEmpty, "undo restores resolved state")
        f.save(m)
        check(m.imported.count == 1 && m.lesson.confirmedReviews == reasons, "save reviewed score")
        m.selectRange(6, 7)
        m.changeHands(.both)
        f.requestEdit(m.lesson, m, at: 6)
        let first = m.lesson.parts.first { $0.beat == 20 }!
        check(f.selected == first, "both hands retain the first printed note")
        f.clear(m)
        m.changeHands(.left)
        f.requestEdit(m.lesson, m, at: 6)
        let left = f.selected!
        check(left.hand == .left && left.pitch == m.needed.first?.pitch, "left-hand goal takes priority")
        f.clear(m)
        m.changeHands(.right)
        f.requestEdit(m.lesson, m, at: 6, anchor: left.anchor)
        check(f.selected == left, "explicit source click takes priority over the practice hand")
        f.requestEdit(m.lesson, m, at: 6)
        check(f.selected == left, "returning to an open draft preserves its explicit selection")
        f.clear(m)
        m.cursor += 1
        f.requestEdit(m.lesson, m, at: 6)
        check(
            f.selected?.beat == m.needed.first?.beat && f.selected?.beat != 20, "follow the current right-hand note")
        f.clear(m)
        m.reset()
        m.panel = nil
        m.style = .number
        m.setPracticeTempo(81)
        m.armPractice()
        m.keyDown(m.needed.first!.pitch)
        m.finish(report: false)
        m.reset()
        let record = m.saved.first!.id
        f.requestEdit(m.lesson, m, at: m.nowBar)
        check(f.existing && f.bar == 6 && f.page == 3, "edit the current range after saving")
        let right = f.selected!
        check(right.hand == .right && right.pitch == m.needed.first?.pitch, "right-hand goal takes priority")
        let anchor = f.selected!.anchor!
        f.modify(pitch: 83)
        m.panel = nil
        let revisedOrder = try PlayOrder(text: "1-3,1-12", bars: 12)
        try m.saveOrder(revisedOrder, for: score.id)
        m.setPracticeTempo(83)
        f.requestEdit(m.lesson, m, at: 6, anchor: anchor)
        check(
            f.selected?.pitch == 83 && f.draft.tempo == 83 && f.draft.playOrder == revisedOrder,
            "resume keeps the edited source event and incorporates separately saved tempo and order")
        f.undo()
        check(
            f.draft.playOrder == revisedOrder && f.selected == right,
            "undo respects the hand and separate order changes")
        f.modify(pitch: 83)
        m.panel = nil
        var other = score
        other.referenceID = UUID().uuidString
        f.requestEdit(other, m)
        check(
            f.replacement?.lesson.id == other.id && f.draft.id == score.id && f.selected?.pitch == 83,
            "another score cannot silently discard a draft")
        f.replacement = nil
        f.save(m)
        check(
            m.imported.count == 1 && m.lesson.id == score.id && m.hands == .right && m.startBar == 6 && m.endBar == 7
                && m.style == .number && m.tempo == 83 && m.lesson.tempo == score.tempo && m.cursor == m.targetStart
                && m.panel == nil && m.saved.map(\.id) == [record] && m.lesson.playOrder == revisedOrder,
            "in-place edits preserve practice, history and playback order")
        let copy = try Data(contentsOf: m.sourceURL(m.lesson)!)
        let external = try Data(contentsOf: source)
        check(copy == bytes && external == bytes, "neither source PDF has been modified")
        m.shutdown()
        let next = Studio()
        next.audio.disabled = true
        next.startSession(dataAt: root, hardware: false)
        defer { next.shutdown() }
        check(next.lesson.confirmedReviews == reasons && next.saved.map(\.id) == [record], "reopen review history")
        next.intake.requestEdit(next.lesson, next, at: 6, anchor: anchor)
        check(next.intake.selected?.pitch == 83, "reopen the corrected source event after the chord reordered")
        next.intake.reopenBar()
        check(next.intake.reviewReason(6) == reasons[6], "reopen with persisted reason")
        next.intake.clear(next)
        var legacy = try ScoreCodec.readFile(URL(fileURLWithPath: "tests/Fixtures/duet.musicxml"))
        legacy.checkBars = [1]
        legacy.engraved = legacy.parts.filter { $0.hand != .right || !(20..<24).contains($0.beat) }
        legacy.restMarks.append(RestMark(beat: 20, length: 4, hand: .right))
        try next.storeScore(legacy, source: nil)
        next.changeHands(.right)
        next.selectRange(6, 7)
        next.intake.requestEdit(next.lesson, next, at: 6)
        check(next.intake.restSelection?.hand == .right, "a silent hand selects its rest in the requested measure")
        next.intake.requestEdit(next.lesson, next, at: next.nowBar)
        check(
            next.intake.thumb == nil && next.intake.bar == 7 && next.intake.draft.confirmedReviews == nil,
            "legacy score without a source opens at the selected measure, not another pending one")
        print(
            "PASS review navigation 6 → 11 → 2, undo, recheck, retained drafts, original pages and in-place editing")
    }
    @MainActor private static func checkMIDIChordEditing() throws {
        let m = Studio()
        m.audio.disabled = true
        defer { m.shutdown() }
        m.panel = .importing
        let f = m.intake
        let rhythm = Rhythm(unit: .quarter, dots: 1, elapsed: QuarterSpan(3, 2))
        let root = StaffNote(
            beat: 1, key: Target(60, 2, 1.5), hand: .right, tieOut: true, voice: 2, rhythm: rhythm,
            anchor: SourceAnchor(page: 1, x: 0.3, y: 0.4, span: 0.01))
        let third = StaffNote(beat: 1, key: Target(64, 3, 1.5), hand: .right, voice: 2, rhythm: rhythm)
        let bass = StaffNote(beat: 1, key: Target(48, 0, 3), hand: .left)
        let other = StaffNote(beat: 1, key: Target(72, 0, 3), hand: .right)
        let tail = StaffNote(beat: 2.5, key: Target(60, 0, 1.5), hand: .right, tieIn: true, voice: 2)
        var score = Lesson(title: "Chord correction", caption: "", tempo: 80, targets: [])
        score.barCount = 1
        score.engraved = [bass, root, third, other, tail]
        score.restMarks = [RestMark(beat: 0, length: 1, hand: .right, voice: 2)]
        f.startEdit(score)
        f.select(root)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let initial = try encoder.encode(f.draft)
        func undoGesture() throws {
            f.undo()
            let restored = try encoder.encode(f.draft)
            check(
                f.undoStack.isEmpty && f.selected == root && restored == initial,
                "one undo restores the complete score, ties, review state and selection")
        }
        let base = m.now
        func midi(_ kind: KeyMessage.Kind, _ pitch: Int, _ t: Double, channel: Int = 1) {
            m.inputEvent(
                KeyMessage(kind: kind, number: pitch, value: kind == .down ? 75 : 0, channel: channel, time: base + t)
            )
        }
        func pitches() -> [Int] {
            f.draft.parts.filter { $0.beat == root.beat && $0.hand == .right && $0.voice == 2 }.map(\.pitch).sorted()
        }

        f.insert()
        let added = f.draft.parts.filter { !score.parts.contains($0) }
        check(
            added.count == 1 && added.first?.beat == root.beat && added.first?.hand == root.hand
                && added.first?.voice == root.voice && added.first?.length == root.length
                && added.first?.rhythm == rhythm
                && Set(pitches()).count == 3 && score.parts.allSatisfy(f.draft.parts.contains),
            "plus adds a chord member before the bar end without moving or replacing any note")
        try undoGesture()

        f.recordingPitch = true
        midi(.down, 67, 0)
        check(f.selected?.pitch == 67 && pitches() == [64, 67], "single MIDI note edits immediately")
        midi(.down, 60, 0.025)
        midi(.down, 71, 0.05)
        for pitch in [67, 60, 71] { midi(.up, pitch, 0.15) }
        check(
            pitches() == [60, 64, 67, 71] && score.parts.allSatisfy(f.draft.parts.contains),
            "a chord that includes the old pitch retains its anchor, fingering, tie and other voices")
        try undoGesture()

        f.recordingPitch = true
        midi(.down, 64, 1)
        midi(.down, 67, 1.035)
        midi(.up, 64, 1.1)
        midi(.up, 67, 1.15)
        check(
            pitches() == [64, 67] && [bass, third, other].allSatisfy(f.draft.parts.contains),
            "a duplicate first key merges with the existing chord member and only replaces the selected note")
        try undoGesture()

        for (offset, release, second) in [(2.0, 0.02, 0.04), (3.0, 0.25, 0.20)] {
            f.recordingPitch = true
            midi(.down, 62, offset)
            if release < second { midi(.up, 62, offset + release) }
            midi(.down, 65, offset + second)
            if release > second { midi(.up, 62, offset + release) }
            midi(.up, 65, offset + 0.3)
            check(pitches() == [64, 65] && f.undoStack.count == 2, "release or a later attack starts a new edit")
            f.undo()
            check(f.selected?.pitch == 62 && pitches() == [62, 64], "undo only the second gesture")
            try undoGesture()
        }
        f.recordingPitch = true
        midi(.down, 62, 4)
        midi(.down, 62, 4.01, channel: 2)
        midi(.up, 62, 4.02)
        midi(.down, 65, 4.04)
        midi(.up, 62, 4.06, channel: 2)
        midi(.up, 65, 4.07)
        check(pitches() == [62, 64, 65], "layered channels hold independently but write each pitch once")
        try undoGesture()

        var duplicate = root
        duplicate.key = Target(60, 0, 0.5)
        duplicate.tieOut = false
        score.engraved = [bass, root, duplicate, third, other, tail]
        f.startEdit(score)
        f.select(root)
        f.recordingPitch = true
        midi(.down, 67, 5)
        midi(.down, 60, 5.04)
        check(
            pitches() == [60, 60, 64, 67] && score.parts.allSatisfy(f.draft.parts.contains),
            "an existing written unison does not prevent restoring the original chord root")
        f.undo()
        check(f.undoStack.isEmpty && f.draft.parts == score.parts, "one undo restores the original unison")
        check(!m.live && m.saved.isEmpty && m.freeKeys.isEmpty, "MIDI corrections never start practice")
        print("PASS MIDI chord correction, existing tones, independent gestures, same-beat insertion and undo")
    }

    @MainActor static func checkMarkEditing(_ first: Lesson, _ flow: ImportModel) throws {
        flow.startEdit(first)
        let top = first.parts.filter { $0.hand == .right }
        flow.select(top[1])
        flow.beginPhrase()
        flow.select(first.parts.first { $0.hand == .left }!)
        check(!flow.canEndPhrase, "phrase cannot silently change staves")
        flow.jump(2)
        flow.select(top[5])
        check(flow.canEndPhrase, "link to later note")
        flow.endPhrase(above: false)
        let link = flow.selectedPhrases.first { $0.from.pitch == 101 }!
        check(
            flow.phraseAnchor == nil && link.above == false && link.number != nil
                && flow.draft.curves().count == first.curves().count + 1, "phrase spans bars with independent index")
        check(
            flow.draft.playable(.both).map(\.pitch) == first.playable(.both).map(\.pitch),
            "slur does not merge targets")
        let copy = try ScoreCodec.musicXML(ScoreCodec.write(flow.draft), title: "Phrase")
        check(
            copy.curves()
                .contains {
                    $0.kind == .slur && $0.from.pitch == 101 && $0.to.pitch == top[5].pitch && $0.above == false
                }, "phrase in MusicXML")
        flow.removePhrase(link)
        check(flow.draft.parts == first.parts, "remove selected phrase without disturbing other marks")
        flow.undo()
        flow.remove()
        check(flow.draft.parts.first { $0.pitch == 101 }?.slurs == top[1].slurs, "delete end cleans its start")
        flow.undo()
        flow.modify(hand: .left)
        check(
            flow.draft.parts.first { $0.pitch == 101 }?.slurs == top[1].slurs,
            "moving between staves cleans affected pair")
        flow.undo()
        flow.undo()
        check(flow.draft.parts == first.parts && flow.phraseAnchor == nil, "undo pair creation")
        flow.jump(1)
        flow.selectRest(first.restMarks.first { $0.beat == 0 }!)
        flow.editPedal(.start, at: flow.chosenBeat)
        flow.editPedal(.change, at: 2)
        flow.editPedal(.stop, at: 4)
        check(
            flow.draft.pedalSigns?.map(\.kind) == [.start, .change, .stop] && flow.pedalsHere.count == 2,
            "pedal edits and boundary")
        let played = flow.draft.sustain(from: 0, to: 8, seconds: 1)
        check(
            played.map(\.down) == [true, false, true, false] && played.map(\.time) == [0, 2, 2, 4],
            "pedal replay order")
        let pedaled = try ScoreCodec.musicXML(ScoreCodec.write(flow.draft), title: "Pedals")
        check(pedaled.pedalSigns == flow.draft.pedalSigns, "XML pedal round trip")
        flow.jump(2)
        check(flow.pedalsHere.count == 1 && flow.pedalsHere.first?.kind == .stop, "visible on only one bar")
        flow.editPedal(nil, at: 4)
        check(flow.draft.pedalSigns?.count == 2, "remove pedal")
        flow.undo()
        check(flow.draft.pedalSigns == pedaled.pedalSigns, "undo pedal edit")
        flow.select(top[4])
        flow.editGrace(nil, pitch: 72, after: true)
        flow.editGrace(nil, pitch: 69)
        flow.updateGrace(1, slash: false, flags: 3)
        check(
            flow.selected?.graces.map(\.pitch) == [68, 69, 72]
                && flow.selected?.graces.map(\.after) == [false, false, true] && flow.selected?.graces[1].flags == 3
                && flow.selected?.graces[1].slash == false, "edit flags, slash and before/after placement")
        let cues = try ScoreCodec.musicXML(ScoreCodec.write(flow.draft), title: "Grace placement").parts
            .filter { $0.pitch == 77 }
        check(
            cues.first?.graces.map(\.pitch) == [68, 69, 72] && cues.first?.graces[2].after == true,
            "edited after-grace round trip")
        print("PASS phrase endpoints, unrelated links, pedal timing, after-graces, edits and undo")
    }

    @MainActor static func checkRestEditing(_ first: Lesson, _ flow: ImportModel) throws {
        let initial = first.restMarks.first { $0.hand == .left && $0.beat == 0 }!
        flow.recordingPitch = true
        flow.selectRest(initial)
        check(flow.selected == nil && !flow.recordingPitch, "rest selection disarms pitch replacement")
        flow.editRest(beat: 1)
        check(
            flow.undoStack.isEmpty && flow.restSelection == initial && !flow.warning.isEmpty,
            "reject collision with same voice")
        flow.editRest(hand: .right)
        check(flow.undoStack.isEmpty && flow.restSelection == initial, "reject occupied other staff")
        flow.editRest(length: 0.5)
        check(
            flow.draft.checkBars == [1] && flow.draft.reviewReasons?[1]?.contains("第 1.5 拍起空了 0.5 拍") == true
                && flow.draft.verifiedBars == [2], "new silence after a correction is flagged at the correct offset")
        flow.undo()
        check(flow.draft.checkBars.isEmpty && flow.draft.verifiedBars == [1, 2], "undo timing warning")
        flow.editRest(length: 0.5)
        flow.editRest(beat: 0.5)
        flow.setRestHold(true)
        flow.setRestHold(false)
        guard let edited = flow.restSelection else { throw ScoreFailure("Missing edited rest") }
        check(
            flow.warning.isEmpty && edited.beat == 0.5 && edited.length == 0.5 && edited.fermata == false,
            "rest timing and fermata")
        check(flow.review.printRests(0, 1) == [edited], "preview data updated")
        check(flow.draft.parts == first.parts && flow.draft.restMarks.count == 3, "unrelated events intact")
        let saved = try JSONDecoder().decode(Lesson.self, from: JSONEncoder().encode(flow.draft))
        check(saved.restMarks == flow.draft.restMarks && saved.sane, "rest annotations persisted")
        let exported = try ScoreCodec.musicXML(ScoreCodec.write(saved), title: "Rest")
        check(
            exported.restMarks.contains {
                $0.hand == .left && $0.beat == 0.5 && $0.length == 0.5 && $0.fermata == false
            }, "rest XML reimport")
        flow.insert()
        check(
            flow.restSelection == nil && flow.barRests.isEmpty && flow.selected?.beat == edited.beat
                && flow.selected?.length == edited.length && flow.selected?.hand == .left
                && flow.selected?.signs.contains(.invertedFermata) == true, "rest converted to note with mark")
        flow.undo()
        check(
            flow.restSelection == edited && flow.barRests == [edited] && flow.draft.parts == first.parts,
            "undo conversion")
        flow.removeRest()
        check(flow.barRests.isEmpty && flow.openings(.left).count == 1, "delete printed rest")
        flow.insertRest(flow.openings(.left)[0])
        check(flow.restSelection?.length == 1 && flow.restSelection?.beat == 0, "reinsert complete gap")
        check(flow.draft.reviewReasons?[1]?.contains("已对齐") == true, "duration repair still requires confirmation")
        flow.undo()
        flow.undo()
        check(flow.restSelection == edited, "undo rest deletion")
        flow.setRestHold(nil)
        check(flow.restSelection?.fermata == nil, "remove hold")
        var layer = Lesson(title: "Independent silence", caption: "", tempo: 60, targets: [])
        layer.referenceID = UUID().uuidString
        layer.barCount = 1
        layer.engraved = [
            .init(beat: 0, key: Target(60, 0, 4), hand: .right), .init(beat: 0, key: Target(64, 0, 4), hand: .right),
            .init(beat: 2, key: Target(72, 0, 2), hand: .right),
        ]
        layer.engraved![2].voice = 2
        let r = RestMark(beat: 0, length: 2, hand: .right, voice: 2)
        layer.restMarks = [r]
        flow.startEdit(layer)
        func map(_ width: Double = 475, _ height: Double = 184) -> LineMap {
            let l = flow.draft
            return LineMap(
                lesson: l, notes: l.parts, rests: l.restMarks, first: 0, count: 1, width: width, height: height,
                staff: true, labels: false)
        }
        for (w, h) in [(475.0, 132.0), (620, 224), (890, 286)] {
            let line = map(w, h)
            for rest in line.rests {
                let pt = line.restPoint(rest)
                check(line.nearestRest(pt.x, pt.y) == rest, "hit test rest in second voice and inferred whole rest")
            }
            for n in layer.parts {
                check(line.nearestRest(line.x(n.beat), line.ordinate(n)) == nil, "rest does not steal a note tap")
            }
        }
        flow.select(layer.parts[0])
        check(flow.selectedChord.count == 2, "identify full single-voice chord")
        flow.replaceWithRest()
        check(
            flow.draft.parts == [layer.parts[2]] && flow.restSelection?.length == 4
                && flow.restSelection?.voice == 1 && flow.draft.restMarks.contains(r),
            "replace only the selected voice")
        flow.undo()
        check(
            flow.draft.parts == layer.parts && flow.draft.restMarks == [r] && flow.undoStack.isEmpty,
            "one undo restores chord")
        flow.select(layer.parts[2])
        flow.replaceWithRest()
        check(
            flow.restSelection?.beat == 2 && flow.restSelection?.voice == 2
                && flow.restSelection?.length == 2, "replace false positive with rest on same beat")
        flow.removeRest()
        check(flow.barRests == [r], "delete converted rest")
        flow.undo()
        flow.undo()
        check(flow.draft.parts == layer.parts && flow.draft.restMarks == [r], "rest add and delete undo")
        flow.selectRest(r)
        flow.editRest(voice: 1)
        check(!flow.warning.isEmpty && flow.restSelection == r, "protect sustained chord")
        flow.insert()
        check(
            flow.draft.parts.count == 4 && flow.selected?.voice == 2 && flow.selected?.pitch != 60
                && !flow.draft.restMarks.contains(r), "replace second voice rest independently")
        flow.undo()
        flow.editRest(hand: .left)
        check(flow.restSelection?.hand == .left && flow.draft.parts == layer.parts, "move between hands")
        flow.undo()
        let inferred = map().rests.first { $0.hand == .left }!
        flow.selectRest(inferred)
        flow.removeRest()
        check(
            map().rests == [r] && flow.draft.restMarks.contains { $0.hand == .left && $0.hidden == true },
            "deleted automatic silence stays hidden")
        let digital = try ScoreCodec.musicXML(ScoreCodec.write(flow.draft), title: "Hidden rest")
        check(
            digital.restMarks.contains { $0.hand == .left && $0.hidden == true },
            "hidden rest remains hidden after MusicXML")
        flow.insertRest(flow.openings(.left)[0])
        check(
            flow.draft.restMarks.allSatisfy { $0.hidden != true } && flow.restSelection?.fullBar == true,
            "reinsert whole measure")
        var anacrusis = layer
        anacrusis.shortBars = [.init(bar: 1, beats: 1, pickup: true)]
        anacrusis.restMarks = []
        anacrusis.engraved = [.init(beat: 3, key: Target(64, 0, 1), hand: .right)]
        flow.startEdit(anacrusis)
        flow.modify(beat: 2)
        check(flow.selected?.beat == 3 && !flow.warning.isEmpty, "never edit an attack into an unwritten pickup")
        check(
            ScoreAudit.Bar().issue(.left, from: 0, to: 1.0 / 3)?.contains("1/3 拍") == true,
            "fractional gap in triplets")
        check(
            flow.openings(.left).first?.beat == 3 && flow.openings(.left).first?.length == 1
                && flow.openings(.right).isEmpty, "pickup does not invent three beats")
        flow.insertRest(flow.openings(.left)[0])
        flow.editRest(beat: 2)
        check(!flow.warning.isEmpty && flow.restSelection?.beat == 3, "reject pre-pickup rest")
        let full = RestMark(beat: 0, length: 4, hand: .right, voice: 1, fermata: true, fullBar: true)
        let fragments = full.subtracting(hand: .right, voice: 1, from: 1, to: 3)
        check(
            fragments.map(\.length) == [1, 1] && fragments.map(\.beat) == [0, 3]
                && fragments.filter { $0.fermata != nil }.count == 1 && fragments.allSatisfy { $0.fullBar != true },
            "split rest exactly once")
        check(full.subtracting(hand: .right, voice: 2, from: 1, to: 3) == [full], "preserve other voice")
        print("PASS rest hit testing, proofing, separate voices, pickups, holds, undo and XML preservation")
    }
    @MainActor static func checkScanSession(_ root: URL) async throws {
        try checkReviewNavigation(root.appendingPathComponent("Review"))
        let m = Studio()
        m.audio.disabled = true
        m.startSession(dataAt: root, hardware: false)
        let source = root.appendingPathComponent("Independent exercise.pdf")
        let original = ExercisePage(1).pdf
        try original.write(to: source)
        let flow = m.intake
        func finished() async throws {
            for _ in 0..<500 where flow.phase == .reading { try await Task.sleep(nanoseconds: 10_000_000) }
            check(flow.phase == .edit && flow.warning.isEmpty, "end-to-end PDF import \(flow.warning)")
        }
        m.panel = .importing
        flow.load(source, m)
        check(flow.phase == .source && flow.options.first == 1 && flow.options.last == 1, "page preview")
        flow.read()
        try await finished()
        check(
            flow.draft.sane && flow.draft.verifiedBars == [1, 2] && flow.draft.restMarks.count == 3,
            "valid study material")
        let first = flow.draft
        var study = first
        study.pedalSigns = [.init(beat: 0, kind: .start, line: true), .init(beat: 8, kind: .stop, line: true)]
        flow.startEdit(study)
        let marks = SymbolIndex(study).entries
        check(
            marks[.grace]?.count == 1 && marks[.ornament]?.count == 1 && marks[.hold]?.count == 1,
            "grace and ornament indexing")
        check(
            marks[.tie]?.count == 1 && marks[.phrase]?.count == 1 && marks[.touch]?.count == 1,
            "phrase and tie are separate categories")
        check(
            marks[.pitch]?.count == study.parts.count && marks[.outside]?.map(\.title) == ["F7"],
            "high F flagged only in top octave")
        check(
            marks[.pitch]?.filter { $0.matches("f6") }.count == 2
                && marks[.pitch]?.filter { $0.matches("F7") }.count == 1
                && marks[.pitch]?.filter { $0.matches("F#5") }.count == 2, "octave and accidental search")
        let flat = SymbolIndex.Entry(id: 1, bar: 1, beat: 1, hand: .right, title: "E♭4", target: .bar)
        check(
            flat.matches("eb4") && flat.matches("E♭4") && !flat.matches("B4"), "flat sign is distinct from B natural")
        flow.locate(marks[.outside]![0])
        check(flow.selected?.pitch == 101 && flow.selected?.printedName == "F7", "jump to ledger F7")
        flow.locate(marks[.grace]![0])
        check(flow.bar == 2 && flow.selected?.graces.first?.pitch == 68, "jump to ornament owner")
        flow.locate(marks[.tie]![0])
        check(flow.bar == 1 && flow.selected?.tieOut == true, "jump to tie start")
        flow.locate(marks[.rest]!.last!)
        check(
            flow.restSelection?.beat == 5 && flow.selected == nil && flow.bar == 2
                && marks[.rest]?.filter { $0.matches("2") }.count == 2, "jump directly to rest in second bar")
        flow.locate(marks[.pedal]!.last!)
        check(flow.bar == 2 && flow.selected?.beat == 7, "final pedal does not add a new measure")
        print("PASS symbol index, F6/F7, grace, ties, rests, pedal and ledger navigation")
        flow.startEdit(first)
        try checkMarkEditing(first, flow)
        flow.startEdit(first)
        try checkRestEditing(first, flow)
        flow.startEdit(first)
        flow.select(first.parts.first { $0.pitch == 101 }!)
        flow.modify(pitch: 100)
        check(flow.draft.restMarks == first.restMarks, "rest preservation on correction")
        flow.save(m)
        check(
            m.imported.count == 1 && m.style == .original && m.parts.contains(where: { $0.pitch == 100 }),
            "save and original")
        let saved = m.lesson
        let path = m.sourceURL(saved)!
        let bytes = try Data(contentsOf: path)
        check(bytes == original && path != source, "source copy")
        flow.rescan(saved, m)
        try await finished()
        check(
            !flow.existing && flow.draft.id != saved.id && flow.draft.parts == first.parts,
            "reread original under new ID")
        flow.draft.checkBars = [1]
        flow.draft.reviewReasons = [1: "test"]
        flow.select(flow.draft.parts.first { $0.tieOut }!)
        check(flow.canTie, "linked adjacent note")
        flow.modify(tieOut: false)
        check(
            flow.draft.parts.allSatisfy { !$0.tieIn && !$0.tieOut } && flow.draft.checkBars == [1],
            "detach both ends, keep warning")
        flow.undo()
        check(flow.draft.parts == first.parts, "undo tie")
        flow.confirmBar()
        check(flow.draft.checkBars.isEmpty && flow.draft.reviewReasons == nil, "confirmed warning")
        flow.undo()
        check(flow.draft.checkBars == [1] && flow.draft.reviewReasons?[1] == "test", "undo review")
        flow.confirmBar()
        flow.jump(2)
        flow.select(first.parts.first { !$0.graces.isEmpty }!)
        flow.toggle(.fermata)
        flow.editGrace(0, pitch: 70)
        check(
            flow.selected?.graces.first?.pitch == 70 && flow.selected?.signs.contains(.fermata) == true,
            "ornament edit")
        flow.undo()
        flow.undo()
        check(flow.draft.parts == first.parts && flow.draft.restMarks == first.restMarks, "undo ornaments")
        flow.save(m)
        check(
            m.imported.count == 2 && m.imported.first(where: { $0.id == saved.id })?.parts == saved.parts,
            "new revision retained previous edits")
        let after = try Data(contentsOf: path)
        check(original == after && m.sourceURL(m.lesson) != path, "immutable original")
        let revision = m.lesson
        var invalid = revision
        invalid.engraved![0].changeSymbols { $0.graces.append(.init(pitch: 128, slash: true)) }
        check(!invalid.sane, "invalid grace note rejected")
        m.originalRows = 3
        m.replay(demo: true)
        check(m.events.filter { $0.grace == true }.map(\.pitch) == [68], "grace heard once in demo")
        check(
            m.events.filter { $0.pitch == 50 && $0.beat >= 3 && $0.beat <= 4 }.count == 1,
            "tied target heard only once")
        m.stopReplay()
        m.changeHands(.right)
        m.selectRange(2)
        let base = m.now
        func press(_ pitch: Int, _ at: Double) {
            m.keyDown(pitch, at: base + at)
            m.keyUp(pitch, at: base + at + 0.025)
        }
        let pos = m.cursor
        m.armPractice()
        press(68, 0)
        check(m.cursor == pos && m.hits.last?.grace == true && m.omissions.isEmpty, "ornament is optional")
        press(77, 0.075)
        check(m.cursor == pos + 1 && m.hits.last?.beat == 4 && m.omissions.isEmpty, "principal target still scored")
        m.finish(report: false)
        m.reset()
        m.armPractice()
        press(77, 1)
        check(m.cursor == pos + 1 && m.omissions.isEmpty && m.hits.count == 1, "grace may be omitted")
        m.finish(report: false)
        m.shutdown()
        let restored = Studio()
        restored.audio.disabled = true
        restored.startSession(dataAt: root, hardware: false)
        defer { restored.shutdown() }
        check(restored.imported.count == 2 && restored.originalRows == 3, "library and layout persisted")
        check(restored.imported.first(where: { $0.id == revision.id })?.parts == first.parts, "ornaments restored")
        var chord = Lesson(title: "Ledger and pickup", caption: "", tempo: 60, targets: [])
        chord.referenceID = UUID().uuidString
        chord.barCount = 4
        chord.shortBars = [.init(bar: 1, beats: 1, pickup: true), .init(bar: 3, beats: 2, pickup: false)]
        var notes = [36, 40, 43, 61, 89, 101]
            .map { StaffNote(beat: 3, key: Target($0, 0, 1), hand: $0 < 60 ? .left : .right) }
        notes[3].spelling = "D"
        notes[3].accidental = -1
        for t in [4.0, 5, 8, 9, 12] {
            notes.append(.init(beat: t, key: Target(64, 0, 1), hand: .right))
        }
        chord.engraved = notes
        chord.pedalSigns = [
            .init(beat: 3, kind: .start, line: true), .init(beat: 4, kind: .stop, line: true),
            .init(beat: 5, kind: .start, line: true), .init(beat: 9, kind: .change, line: true),
            .init(beat: 12, kind: .stop, line: true),
        ]
        try restored.storeScore(chord, source: nil)
        restored.banner = nil
        restored.armPractice()
        let hint = restored.hint
        check(
            ["左手", "右手", "C2", "D♭4", "F6", "F7"].allSatisfy(hint.contains), "all pitches in six-note chord \(hint)")
        check(restored.follower.positions == [0, 1, 2, 5, 6, 7], "pickup and short-bar clock")
        restored.replay(demo: true)
        check(Set(restored.events.map(\.time)) == Set([0, 1, 2, 5, 6, 7]), "demo skips blank parts of short bars")
        check(restored.demoPedals.map(\.time) == [0, 1, 2, 6, 6, 7], "pedals follow real time through partial bars")
        restored.stopReplay()
        restored.selectRange(3, 4)
        restored.replay(demo: true)
        check(
            restored.demoPedals.map(\.down) == [true, false, true, false]
                && restored.demoPedals.map(\.time) == [0, 1, 1, 2],
            "selecting bars carries only active pedal")
        restored.stopReplay()
        check(chord.sustain(from: 4, to: 5, seconds: 1).isEmpty, "a release at the selection starts silent")
        check(
            chord.writtenBeat(from: 0, elapsed: 0, until: 16) == 3
                && chord.writtenBeat(from: 0, elapsed: 7, until: 16) == 12
                && chord.writtenBeat(from: 8, elapsed: 3, until: 16) == 13, "inverse pickup and short measure clock")
        var pickup = Lesson(title: "Silent opening", caption: "", tempo: 60, targets: [])
        pickup.referenceID = UUID().uuidString
        pickup.barCount = 2
        pickup.restMarks = [.init(beat: 0, length: 1.5, hand: .right)]
        pickup.engraved = [
            .init(beat: 0, key: Target(45, 0, 4), hand: .left, tieOut: true),
            .init(beat: 1.5, key: Target(67, 0, 2.5), hand: .right),
            .init(beat: 4, key: Target(45, 0, 1), hand: .left, tieIn: true),
            .init(beat: 5, key: Target(64, 0, 1), hand: .left),
            .init(beat: 5, key: Target(64, 0, 1), hand: .right),
        ]
        try restored.storeScore(pickup, source: nil)
        restored.changeHands(.right)
        restored.playOther = false
        restored.replay(demo: true)
        check(
            restored.events.map(\.time) == [1.5, 5] && restored.until == 8, "leading printed silence and RH unison")
        check(restored.playBeat < 1 && restored.nowBar == 1, "rest cursor")
        restored.stopReplay()
        restored.playOther = true
        restored.replay(demo: true)
        check(restored.events.map(\.time) == [0, 1.5, 5], "preceding left accompaniment")
        restored.stopReplay()
        restored.selectRange(2)
        restored.replay(demo: true)
        check(
            restored.events.map(\.pitch) == [45, 64] && restored.events.first?.duration == 0.94
                && restored.events.first?.time == 0, "audible tie at selected boundary")
        check(restored.steps[restored.targetStart].beat == 5, "no extra target for a held note")
        restored.stopReplay()
        print("PASS leading silences, unison isolation, accompaniment and sustained range preview")
        let editor = restored.intake
        var two = Lesson(title: "Overlapping ties", caption: "", tempo: 80, targets: [])
        two.barCount = 1
        two.engraved = [
            .init(beat: 0, key: Target(50, 0, 0.5), hand: .left, tieOut: true),
            .init(beat: 0.5, key: Target(47, 0, 0.5), hand: .left, tieOut: true),
            .init(beat: 1, key: Target(47, 0, 3), hand: .left, tieIn: true),
            .init(beat: 1, key: Target(50, 0, 3), hand: .left, tieIn: true),
        ]
        editor.startEdit(two)
        editor.select(two.parts[1])
        editor.modify(tieOut: false)
        check(
            editor.draft.parts.allSatisfy { !$0.tieIn && !$0.tieOut } && editor.draft.checkBars == [1],
            "unlink nested ties")
        editor.undo()
        check(editor.draft.parts == two.parts && editor.draft.checkBars.isEmpty, "undo nested links")
        editor.select(two.parts[0])
        editor.modify(tieOut: false)
        check(editor.draft.curves().count == 1 && editor.canTie, "retained shorter tie")
        editor.modify(tieOut: true)
        check(editor.draft.parts == two.parts, "reattach longer chord tie")
        print("PASS edit and undo overlapping ties on two chord notes")
        print("PASS large two-hand chord, ledger labels, pickups, practice timing and pedal selections")
        print("PASS import, proofread, confirmation undo, rescan as copy, grace playback and performance scoring")
    }
}

extension TestHarness {
    @MainActor static func checkJoinedReview() throws {
        var intro = Lesson(title: "first", caption: "", tempo: 90, targets: [])
        intro.engraved = [
            StaffNote(beat: 0, key: Target(60, 0, 4), hand: .right),
            StaffNote(beat: 4, key: Target(63, 0, 4), hand: .right),
        ]
        intro.barCount = 2
        intro.checkBars = [2]
        intro.reviewReasons = [2: "原谱位置"]
        let fragment = """
            <score-partwise><part id="p"><measure number="1">
            <attributes><divisions>3</divisions><time><beats>4</beats><beat-type>4</beat-type></time></attributes>
            <note><pitch><step>C</step><octave>4</octave></pitch><duration>1</duration>
            <type>eighth</type><time-modification><actual-notes>6</actual-notes><normal-notes>4</normal-notes></time-modification>
            </note><forward><duration>11</duration></forward>
            <barline location="right"><repeat direction="backward"/></barline>
            </measure></part></score-partwise>
            """
        var last = try ScoreCodec.musicXML(Data(fragment.utf8), title: "second", optical: true)
        check(
            last.checkBars == [1] && last.reviewReasons?[1]?.contains("连音") == true,
            "unresolved group has a specific reason")
        last.checkBars.append(1)
        var joined = try Recognition.joinOpticalParts([intro, last, last])
        check(
            joined.sourcePages == [1, 3, 4] && joined.navigation?.map(\.bar) == [3, 4],
            "source offsets across three pieces")
        check(
            joined.checkBars == [2, 3, 4] && joined.reviewReasons?[1] == nil && joined.reviewReasons?[2] == "原谱位置",
            "shift and de-duplicate review addresses without touching the earlier section")
        for _ in 0..<2 { ScoreAudit.run(&joined) }
        for bar in [3, 4] {
            let detail = joined.reviewReasons?[bar] ?? ""
            check(
                detail.components(separatedBy: "连音").count == 2 && detail.components(separatedBy: "空了").count == 2,
                "preserve multiple reasons exactly once after repeated audits")
        }
        let f = ImportModel()
        f.startEdit(joined)
        for bar in [2, 3, 4] {
            check(f.bar == bar && f.reviewReason(bar) == joined.reviewReasons?[bar], "next issue across movements")
            f.confirmBar()
        }
        check(
            f.draft.checkBars.isEmpty && f.draft.reviewReasons == nil && f.nextReview == nil, "review queue cleared")
        check(
            !f.issues.contains { $0.contains("请核对第") || $0.contains("连音") },
            "no stale numbered warnings after confirmation")
        let copy = try JSONDecoder().decode(Lesson.self, from: JSONEncoder().encode(f.draft))
        f.startEdit(copy)
        f.jump(3)
        f.reopenBar()
        check(
            f.draft.checkBars == [3] && f.reviewReason(3) == joined.reviewReasons?[3], "all evidence survives reopen")
        f.undo()
        check(f.draft.checkBars.isEmpty && f.draft.reviewReasons == nil, "undo a reopened review")
        print("PASS merged review reasons, per-piece offsets, navigation, confirmation, reopen and undo")
    }
}

extension TestHarness {
    @MainActor static func checkCurrentFindings(_ root: URL) throws {
        func scanned(_ expected: Int) -> Lesson {
            var l = Lesson(title: "current evidence", caption: "", tempo: 90, targets: [])
            l.referenceID = UUID().uuidString
            l.barCount = 1
            l.engraved = [StaffNote(beat: 0, key: Target(60, 0, 3), hand: .right)]
            let measure = SourceMeasure(
                bar: 1, left: 0.1, right: 0.9,
                slots: [SourceSlot(beat: 0, x: 0.1)], opticalHeads: expected)
            l.systems = [
                SourceLine(
                    page: 1, top: 0.1, bottom: 0.5, staffTop: 0.2, staffBottom: 0.4,
                    left: 0.1, right: 0.9, aspect: 0.8, measures: [measure])
            ]
            ScoreAudit.run(&l)
            return l
        }
        let f = ImportModel()
        let original = scanned(2)
        let gap = scanned(1).reviewReasons![1]!
        let count = "图像识别到 2 个符头，电子谱有 1 个，请核对和弦和时值"
        let other = "右手末音已收在小节线内，请核对符尾"
        check(original.reviewReasons?[1] == gap + "。" + count, "scan: independent time and head counts")
        for findings in [[gap], [gap, count], [count, gap], [other, gap, count], [gap, other, count]] {
            var base = findings.count == 1 ? scanned(1) : original
            base.reviewReasons = [1: findings.joined(separator: "。")]
            f.startEdit(base)
            f.modify(length: 4)
            let aligned = f.reviewReason(1)
            let remaining = findings.filter { $0 != gap }
            check(
                f.draft.checkBars == [1] && f.timingIssue == nil
                    && (remaining.isEmpty ? aligned.contains("对照原谱确认") : aligned == remaining.joined(separator: "。")),
                "remove the old gap at any position, retain all other evidence once")
            f.modify(length: 2)
            let two = f.reviewReason(1).components(separatedBy: "。")
            check(
                f.draft.checkBars == [1] && two.count == remaining.count + 1 && Set(two).isSuperset(of: remaining)
                    && two.filter { $0.contains("空了 2 拍") }.count == 1 && !two.contains(gap), "only the current gap")
            f.modify(length: 3)
            let back = f.reviewReason(1).components(separatedBy: "。")
            check(Set(back) == Set(findings) && back.count == findings.count, "no duplicate on returning to original")
            f.undo()
            f.undo()
            check(f.reviewReason(1) == aligned && f.selected?.length == 4, "undo restores current findings")
            f.confirmBar()
            check(f.draft.checkBars.isEmpty && f.draft.confirmedReviews?[1] == aligned, "confirm current state once")
            f.startEdit(try JSONDecoder().decode(Lesson.self, from: JSONEncoder().encode(f.draft)))
            f.reopenBar()
            check(f.reviewReason(1) == aligned && f.draft.checkBars == [1], "manual reopen after decoding")
        }
        f.startEdit(original)
        f.insertAfter()
        let fixed = f.reviewReason(1)
        check(
            f.draft.parts.count == 2 && f.timingIssue == nil && f.draft.checkBars == [1]
                && !fixed.contains("空了") && !fixed.contains("电子谱有") && fixed.contains("对照原谱确认"),
            "adding the missing attack resolves both counts but still requires confirmation")
        f.undo()
        check(f.draft.reviewReasons == original.reviewReasons && f.draft.parts == original.parts, "undo insertion")
        f.insertAfter()
        f.confirmBar()
        let studio = Studio()
        studio.audio.disabled = true
        studio.startSession(dataAt: root, hardware: false)
        try studio.storeScore(f.draft, source: nil)
        studio.shutdown()
        let next = Studio()
        next.audio.disabled = true
        next.startSession(dataAt: root, hardware: false)
        defer { next.shutdown() }
        next.intake.requestEdit(next.lesson, next, at: 1)
        next.intake.reopenBar()
        check(
            next.intake.draft.checkBars == [1] && next.intake.reviewReason(1) == fixed,
            "real library round trip keeps the corrected reason on reopening")
        f.startEdit(original)
        f.modify(length: 4)
        f.insert()
        check(f.draft.parts.count == 2 && !f.reviewReason(1).contains("电子谱有"), "chord fixes count alone")
        f.insert()
        check(
            f.reviewReason(1).contains("电子谱有 3 个") && !f.reviewReason(1).contains("电子谱有 1 个"),
            "new head count replaces the old one even if timing is unchanged")
        var old = f.draft
        old.reviewReasons = [1: gap + "。" + other + "。" + count + "。" + gap]
        f.startEdit(old)
        check(
            f.reviewReason(1).contains(other) && !f.reviewReason(1).contains("空了")
                && f.reviewReason(1).contains("电子谱有 3 个"),
            "refresh legacy compound findings without losing static ones")
        print("PASS current gaps and optical counts, 3→4→2, corrections, undo, confirmation, library and reopen")
    }
}
