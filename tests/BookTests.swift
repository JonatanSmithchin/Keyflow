import Foundation
import PDFKit

extension TestHarness {
    @MainActor static func checkBooks(_ root: URL) throws {
        let files = FileManager.default
        let assets = URL(fileURLWithPath: files.currentDirectoryPath).appendingPathComponent("docs/Books")
        let source = assets.appendingPathComponent(Czerny599.filename)
        let pdf = PDFDocument(url: source)
        check(pdf?.pageCount == StudyBook.czerny.pageCount, "complete Schirmer volume")
        check(StudyBook.allCases.compactMap(\.harmony) == HarmonyBook.allCases, "both harmony courses in Books")
        for volume in HarmonyBook.allCases {
            check(
                StudyBook.volume(volume).harmony == volume && volume.lessons(onPage: 1).isEmpty,
                "book cover without a linked lesson")
            for unit in volume.lessons {
                check(volume.lessons(onPage: unit.pdfPage).contains(unit), "reader links to \(unit.title)")
            }
        }
        check(Czerny599.sections.indices.flatMap(Czerny599.section) == Array(1...100), "contiguous book contents")
        var systems = 0
        var bars = 0
        var ids = Set<String>()
        for n in Czerny599.numbers {
            let score = try Czerny599.load(n, from: assets)
            let label = "Czerny 599 no. \(n)"
            check(ids.insert(score.id).inserted && Czerny599.number(score.id) == n, label + " stable ID")
            check(score.checkBars.isEmpty && score.validHands == [.both, .left, .right], label + " hands")
            check(
                score.suggestedTempo == score.tempo && score.referenceTempo == score.tempo && score.noTempo,
                label + " per-study starting tempo without inventing a printed BPM")
            let lines = score.systems!
            systems += lines.count
            bars += score.bars
            check(lines.last?.page == score.sourceLast, label + " last page")
            let pages = Set(lines.map(\.page))
            for page in 1...StudyBook.czerny.pageCount {
                check(
                    pages.contains(page) == Czerny599.studies(on: page).contains(n), label + " reader lookup \(page)")
            }
            let grouped = Dictionary(grouping: score.parts) { Int($0.beat / Double(score.meter)) + 1 }
            for line in lines {
                check(pdf?.page(at: line.page - 1) != nil, label + " original page")
                let run = BarRun(line.measures.first!.bar, line.measures.last!.bar)
                let row = PlaybackRoute(score, range: run)
                check(!row.attacks(score, hand: .both).isEmpty, label + " playable row")
                for bar in line.measures {
                    let key = label + " bar \(bar.bar)"
                    check(
                        zip(bar.slots, bar.slots.dropFirst()).allSatisfy { $0.beat < $1.beat && $0.x < $1.x },
                        key + " forward cursor")
                    for note in grouped[bar.bar] ?? [] {
                        let beat = note.beat - Double((bar.bar - 1) * score.meter)
                        check(
                            bar.slots.contains { abs($0.beat - beat) < 0.00001 }
                                && (bar.left...bar.right).contains(bar.position(beat)),
                            key + " aligned onset")
                        guard let anchor = note.anchor else {
                            check(false, key + " missing anchor")
                            continue
                        }
                        check(
                            anchor.page == line.page && (line.left...line.right).contains(anchor.x)
                                && (line.top...line.bottom).contains(anchor.y),
                            key + " visible original note")
                    }
                }
            }
            let full = PlaybackRoute(score)
            check(full.visits.map(\.bar) == Array(1...score.bars), label + " linear by default")
            if score.navigation?.isEmpty == false {
                check(score.suggestedOrder != nil, label + " usable printed repeats")
            }
            for hand in score.validHands {
                let steps = score.steps(hand)
                check(!steps.isEmpty && !full.attacks(score, hand: hand).isEmpty, label + " exercise and demo")
                check(
                    steps.allSatisfy { step in Set(step.keys.map(\.pitch)).count == step.keys.count },
                    label + " one key per simultaneous pitch")
            }
            let xml = try ScoreCodec.musicXML(ScoreCodec.write(score), title: label)
            let midi = try MIDIFile.read(MIDIFile.score(score), title: label)
            check(xml.sane && midi.sane, label + " standard exports")
            check(xml.parts.map(\.pitch).sorted() == score.parts.map(\.pitch).sorted(), label + " MusicXML pitches")
            check(
                (score.tempoWord != nil) == (n >= 43) && xml.tempoWord == score.tempoWord && xml.noTempo,
                label + " printed words preserved separately from the practice BPM")
        }
        check(ids.count == 100 && bars == 1780 && systems == 340, "all exercises, bars and systems")
        let rest = try Czerny599.load(43, from: assets)
        check(rest.steps(.both).first?.beat == 4 && rest.musicalBeat(4) == 1, "one silent pickup beat")
        let dc = try Czerny599.load(48, from: assets)
        check(dc.suggestedOrder?.runs.last == BarRun(1, 8), "printed D.C. al Fine remains optional")
        let held = try Czerny599.load(80, from: assets)
        check(
            held.parts.contains { $0.beat == 2 * Double(held.meter) && $0.hand == .right && $0.tieIn },
            "nineteenth-century dot at the next bar prolongs a note")
        let ornament = try Czerny599.load(95, from: assets)
        check(
            ornament.parts.filter { $0.signs.contains(.upperMordent) }.count == 4,
            "mordents are signs, not extra required keystrokes")

        // Exercise a real isolated practice session. The source in this test
        // is a private copy, so even a regression cannot trash a bundled book.
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let fixture = root.appendingPathComponent("Books")
        try files.copyItem(at: assets, to: fixture)
        try playCzerny(from: fixture, dataAt: root.appendingPathComponent("AllExercises"))
        func studio() -> Studio {
            let m = Studio()
            m.audio.disabled = true
            m.booksDirectory = fixture
            m.startSession(dataAt: root, hardware: false)
            return m
        }
        let m = studio()
        m.armPractice()
        m.browseBooks()
        m.armPractice()
        m.replay(demo: true)
        m.keyDown(60)
        check(
            m.browsingBooks && !m.playing && !m.practiceArmed && !m.live && m.freeLocalKeys.isEmpty
                && m.imported.isEmpty && m.saved.isEmpty,
            "no hidden practice or eager copies")
        let previous = m.lesson.id
        let unit = HarmonyBook.orem.lessons[4]
        m.bookSelection = .orem
        m.openBookLesson(unit)
        check(m.studyingHarmony && m.harmonyUnit == unit && !m.browsingBooks, "open exact harmony lesson")
        m.selectHarmonyLesson(HarmonyBook.tchaikovsky.lessons[3], read: true)
        m.browseBooks()
        check(
            !m.harmonyReading && m.bookSelection == .tchaikovsky && m.bookLesson(.orem) == unit,
            "per-volume harmony bookmarks")
        m.navigate(.score)
        check(m.lesson.id == previous && !m.inStudy, "browsing leaves score selected")
        m.browseBooks()
        m.practiceExercise(1)
        check(
            !m.inStudy && m.page == .score && m.style == .original
                && m.originalURL?.lastPathComponent == Czerny599.filename
                && m.imported.count == 1 && m.lesson.id == Czerny599.id(1),
            "same practice room, native original score")
        let sources = try files.contentsOfDirectory(atPath: root.appendingPathComponent("Sources").path)
        check(sources.isEmpty, "the shared PDF is never duplicated in Sources")
        m.toggleRowDemo(0)
        check(m.playing && !m.events.isEmpty && m.rowDemo?.bars == BarRun(1, 8), "single printed row demo")
        m.stopReplay()
        m.changeHands(.right)
        m.selectRange(2, 4)
        m.setPracticeTempo(66)
        let pitch = m.steps[m.targetStart].keys[0].pitch
        let time = m.now
        func midi(_ kind: KeyMessage.Kind, _ dt: Double) {
            m.inputEvent(
                KeyMessage(kind: kind, number: pitch, value: kind == .down ? 80 : 0, channel: 1, time: time + dt))
        }
        midi(.down, 0)
        midi(.up, 0.1)
        check(!m.live && m.saved.isEmpty && m.freeStepIndex != nil, "free following without history")
        m.browseBooks()
        m.practiceExercise(1)
        check(m.hands == .right && m.startBar == 2 && m.endBar == 4 && m.tempo == 66, "same study keeps selection")
        m.armPractice()
        check(m.practiceArmed && !m.live && m.saved.isEmpty, "wait for first note")
        midi(.down, 0.5)
        m.browseBooks()
        m.practiceExercise(2)
        check(!m.inStudy && m.live && m.lesson.id == Czerny599.id(1), "live take cannot switch exercises")
        midi(.up, 0.8)
        m.finish(report: true)
        check(m.saved.count == 1 && m.saved[0].scoreID == m.lesson.id && m.panel == .report, "native history")
        m.panel = nil
        var edit = m.lesson
        edit.title = "我的第一首"
        let original = edit.parts[0]
        edit.engraved?[0].key = Target(original.pitch, 4, original.length)
        m.intake.requestEdit(m.lesson, m, at: 1)
        check(
            m.intake.source == m.originalURL && m.intake.page == 3 && m.intake.thumb != nil && m.intake.existing,
            "ordinary proofreader opens the printed source")
        m.intake.draft.title = edit.title
        m.intake.draft.engraved = edit.engraved
        m.intake.save(m)
        m.panel = nil
        m.style = .staff
        m.focus = true
        m.browseBooks()
        m.practiceExercise(36)
        check(
            m.focus && m.hands == .right && m.style == .staff && m.tempo == m.lesson.tempo,
            "new study keeps the view and hands, uses its own tempo")
        m.readExercise(59)
        check(m.browsingBooks && m.bookPage == 30 && m.bookNumber == 36, "reading does not move practice bookmark")
        m.practiceExercise(1)
        check(m.imported.count == 2 && m.lesson.title == edit.title && m.tempo == 66, "reuse edited copy and speed")
        check(m.lesson.engraved?.first?.finger == 4, "retain local fingering")
        m.shutdown()
        let next = studio()
        defer { next.shutdown() }
        check(
            next.bookSelection == .czerny && next.bookNumber == 1 && next.originalURL != nil
                && next.bookLesson(.orem) == unit && next.imported.count == 2 && next.saved.count == 1,
            "book and score bookmarks survive restart")
        next.restore(next.saved[0])
        check(
            next.lesson.title == edit.title && next.hands == .right && next.startBar == 2,
            "history reopens exact piece")
        next.panel = nil
        let file = root.appendingPathComponent("Scores/\(edit.id).json")
        try files.removeItem(at: file)
        next.removeScore(edit)
        check(
            next.saved.count == 1
                && files.fileExists(atPath: fixture.appendingPathComponent(Czerny599.filename).path),
            "removing a local copy leaves book and practice history")
        next.panel = nil
        next.browseBooks()
        let invalid = Data("incomplete".utf8)
        try invalid.write(to: file)
        next.practiceExercise(1)
        let kept = try Data(contentsOf: file)
        check(next.bookProblem != nil && kept == invalid && next.browsingBooks, "do not overwrite unreadable edits")
        try files.removeItem(at: file)
        next.practiceExercise(1)
        check(
            next.lesson.id == edit.id && next.lesson.title != edit.title && next.originalURL != nil,
            "recreate from bundled original after removal")
        next.practiceExercise(59)
        next.intake.requestEdit(next.lesson, next, at: next.lesson.bars)
        check(
            next.intake.pages == 56 && next.intake.page == 31 && next.intake.thumb != nil,
            "proofreader opens the continuation page of a study")
        next.intake.clear(next)
    }

    /// Exercise MIDI input, chord grouping, ending the take and reopening the
    /// saved exercise through the same Studio paths used by ordinary scores.
    @MainActor private static func playCzerny(from assets: URL, dataAt root: URL) throws {
        let player = Studio()
        player.audio.disabled = true
        player.booksDirectory = assets
        player.startSession(dataAt: root, hardware: false)
        defer { player.shutdown() }
        for n in Czerny599.numbers {
            let label = "Czerny 599 no. \(n)"
            player.browseBooks()
            player.practiceExercise(n)
            check(
                player.currentExercise == n && player.freePlay && player.hands == .both,
                label + " opens in ordinary free play")
            let score = player.lesson
            let keys = player.fullKeyRange
            if n == 100 {
                check(
                    player.extendedBars.map(\.bar) == [14] && player.extendedBars[0].notes.contains("右手"),
                    "last study shows only its out-of-range bar")
            } else if n == 36 {
                check(player.extendedBars.isEmpty && keys == 36...96, "reset expanded range between pieces")
            }
            check(
                score.parts.allSatisfy {
                    keys.contains($0.pitch) && $0.graces.allSatisfy { keys.contains($0.pitch) }
                },
                label + " onscreen keyboard covers the written range")
            for hand in score.validHands {
                player.changeHands(hand)
                let steps = player.steps
                let start = player.now
                func press(_ step: Step) {
                    let t = start + score.musicalBeat(step.beat) * 60 / Double(score.tempo)
                    for k in step.keys {
                        player.inputEvent(KeyMessage(kind: .down, number: k.pitch, value: 80, channel: 1, time: t))
                    }
                    for k in step.keys {
                        player.inputEvent(
                            KeyMessage(kind: .up, number: k.pitch, value: 0, channel: 1, time: t + 0.02))
                    }
                }
                let previous = player.saved.count
                for (i, step) in steps.enumerated() {
                    press(step)
                    check(player.freeStepIndex == i, label + " \(hand) follows step \(i) in written order")
                }
                check(
                    player.freePlay && player.saved.count == previous && player.hits.isEmpty,
                    label + " free play never records")
                player.continuous = hand != .both
                player.armPractice()
                for step in steps { press(step) }
                check(
                    player.cursor == player.targetEnd && player.pending.isEmpty && player.omissions.isEmpty
                        && player.hits.allSatisfy { !$0.pitchMiss && $0.extra != true },
                    label + " \(hand) all required attacks accepted")
                player.finish()
                check(
                    player.saved.first?.scoreID == score.id && player.saved.first?.finishedSteps == steps.count,
                    label + " complete take")
            }
            player.changeHands(.both)
        }
        let reopened = Studio()
        reopened.audio.disabled = true
        reopened.booksDirectory = assets
        reopened.startSession(dataAt: root, hardware: false)
        defer { reopened.shutdown() }
        check(reopened.imported.count == 100 && reopened.saved.count == 300, "all exercises and takes on disk")
        for take in reopened.saved {
            reopened.restore(take)
            check(
                reopened.lesson.id == take.scoreID && reopened.currentExercise != nil
                    && reopened.originalURL != nil && reopened.steps.count == take.finishedSteps,
                "saved take points to its exact exercise after restart")
            reopened.panel = nil
        }
        print("PASS all 100 Czerny studies, 340 printed rows, free following, 300 MIDI takes and history")
    }
}
