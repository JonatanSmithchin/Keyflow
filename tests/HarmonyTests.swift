import Foundation
import PDFKit

extension TestHarness {
    static func harmonyExamples() {
        func context(_ pitches: [Int]) -> HarmonyContext {
            let hits = pitches.enumerated()
                .map {
                    Hit(
                        pitch: $0.element, time: Double($0.offset), duration: 0.5, beat: Double($0.offset),
                        expected: 60)
                }
            return HarmonyContext(range: 1...2, analysis: .performance(hits))
        }
        let g = TonalKey(tonic: 7, minor: false)
        check(context([55, 57, 59, 60, 62, 64, 66, 67]).suggestedKey == g, "clear G major follows the source")
        let minor = context([57, 59, 60, 62, 64, 65, 67, 69])
        check(minor.analysis.key?.minor == true && minor.suggestedKey == nil, "minor requires opt-in")
        let tentative = context([60, 62, 64, 67, 60])
        check(tentative.analysis.strength == .tentative && tentative.suggestedKey == nil, "no tentative default")
        for sample in [context([]), context(Array(60...71))] {
            check(sample.suggestedKey == nil && !sample.explanation.isEmpty, "explain missing major estimate")
        }

        var ex = HarmonyExercise(key: HarmonyExercise.cMajor)
        let original = ex.chords
        let f = original[1]
        check(original.map(\.symbol) == ["C", "F", "G", "C"], "initial progression")
        check(original[0].pitches(rightOnly: false) == [48, 60, 64, 67], "starting C")
        check(f.tones == ["F", "A", "C"] && f.pitches(rightOnly: false) == [41, 60, 65, 69], "close F")
        ex.alternative = true
        let dm = ex.chords[1]
        check(dm.symbol == "Dm" && dm.tones == ["D", "F", "A"] && dm.bass == 50, "D minor over D3")
        check(ex.reference(for: 1) == [60, 65, 69] && dm.right == [62, 65, 69], "hold F and A, move C to D")
        ex.choose(.progression)
        check(!ex.rightOnly && ex.chords[1] == dm && ex.reference(for: 1).isEmpty, "carry ii into progression")
        check(ex.chords.map(\.numeral) == ["I", "ii", "V", "I"], "minor supertonic numeral")
        check(ex.frames(2...3).map { $0.index } == [2, 3], "pair retains absolute indices")

        ex.choose(.voicing)
        check(ex.chords == original && ex.reference(for: 1) == [48, 60, 64, 67], "voicing starts from I to IV")
        ex.alternative = true
        let upper = ex.chords[1]
        check(
            upper.pitches(rightOnly: false) == [41, 65, 69, 72] && !upper.inverted, "shifted F stays root position")
        ex.choose(.inversion)
        check(ex.chords == original && !ex.rightOnly, "reset previous voicing before bass comparison")
        ex.alternative = true
        let slash = ex.chords[1]
        check(slash.symbol == "F/A" && slash.numeral == "IV⁶" && slash.bass == 45 && slash.right == f.right, "F/A")
        check(ex.reference(for: 1) == [41, 60, 65, 69], "inversion compares the bass only")

        ex.choose(.common)
        ex.key = g
        check(ex.rightOnly && ex.choices == ["C", "Am"], "G major IV and ii")
        check(ex.chords.map(\.numeral) == ["I", "IV", "V", "I"], "transposition preserves functions")
        let d = ex.chords[2]
        check(d.symbol == "D" && d.tones == ["D", "F♯", "A"] && d.right.contains(54), "D major includes F♯3")
        for key in [HarmonyExercise.cMajor, g] {
            var lesson = HarmonyExercise(key: key)
            for alternative in [false, true] {
                lesson.alternative = alternative
                let dominant = key == g ? "D" : "G"
                let resolution = key == g ? "F♯ 到 G" : "B 到 C"
                let approach = lesson.prompt(for: 2, hint: false)
                check(
                    approach.contains(lesson.second(alternative).symbol) && approach.contains("属和弦 " + dominant)
                        && !approach.contains("半音") && !lesson.prompt(for: 2, hint: true).contains("半音"),
                    "do not teach a resolution when the pair only reaches the dominant")
                let last = lesson.pair(for: 3)
                check(
                    lesson.prompt(for: 3, hint: false).contains(resolution)
                        && lesson.prompt(for: 3, hint: true).contains("上行半音")
                        && last[0].chord?.symbol == dominant && last[1].pitches[0] == last[0].pitches[0] + 1,
                    "the fourth slot resolves the actual leading tone")
            }
        }
        check(TonalKey(tonic: 1, minor: false, signature: 7).harmonyName(60) == "B♯3", "B sharp octave")
        check(TonalKey(tonic: 11, minor: false, signature: -7).harmonyName(59) == "C♭4", "C flat octave")

        for topic in HarmonyExercise.Topic.allCases {
            var pair = HarmonyExercise(key: HarmonyExercise.cMajor)
            pair.choose(topic)
            for alternate in [true, false] {
                pair.alternative = alternate
                let full = pair.frames(0...3)
                check(full.count == 4 && full[1].chord == pair.second(alternate), "preserve four positions")
                let two = pair.pair(for: 1)
                check(two[1] == full[1], "pair always resolves to the selected frame")
                if topic == .common || topic == .inversion {
                    let other = topic == .common ? dm : slash
                    let expected = alternate ? [f, other] : [other, f]
                    check(two.map(\.index) == [1, 1] && two.compactMap(\.chord) == expected, "compare the same slot")
                    check(two[0].pitches == pair.reference(for: 1), "arrow starts where the audition starts")
                    let shared = Set(two[0].pitches).intersection(two[1].pitches)
                    check(shared == (topic == .common ? [65, 69] : [60, 65, 69]), "exact sustained keys")
                } else {
                    check(two == Array(full.prefix(2)), "voicing and progression start on I")
                }
                for slot in [0, 2, 3] {
                    let end = max(1, slot)
                    check(pair.pair(for: slot) == [full[end - 1], full[end]], "adjacent steps elsewhere")
                }
            }
        }

        for key in HarmonyExercise.keys {
            for topic in HarmonyExercise.Topic.allCases {
                var lesson = HarmonyExercise(key: key)
                lesson.choose(topic)
                let baseline = lesson.chords
                lesson.alternative = true
                let chords = lesson.chords
                check([0, 2, 3].allSatisfy { chords[$0] == baseline[$0] }, "only slot two changes in \(key.name)")
                for chord in chords {
                    let names = chord.right.map { key.labels[$0 % 12] }
                    check(Set(names) == Set(chord.tones) && chord.right == chord.right.sorted(), "right voicing")
                    check(chord.bass < chord.right[0] && key.labels[chord.bass % 12] == chord.bassName, "actual bass")
                }
                for solo in [true, false] {
                    lesson.rightOnly = solo
                    let expected = chords.map { solo ? $0.right : [$0.bass] + $0.right }
                    check(lesson.frames(0...3).map { $0.pitches } == expected, "audition matches \(key.name) display")
                }
            }
        }
    }
}

extension TestHarness {
    @MainActor private static func beginnerHarmony() {
        let units = HarmonyUnit.allCases
        check(
            units.count >= 125 && Set(units.map(\.id)).count == units.count, "expanded course has stable unique IDs")
        check(units == HarmonyBook.allCases.flatMap(\.lessons), "textbooks in order")
        check(units.first?.steps.map(\.pitches) == [[60], [48], [48, 60]], "begin with pitch and the octave")
        check(units[1].steps[1].pitches == Array(60...71), "chapter I includes every key in the octave")
        let triads = HarmonyBook.orem.lessons.filter { $0.chapter == 8 }
        check(triads.first?.steps.map(\.pitches) == [[60], [64], [67], [60, 64, 67]], "build C in chapter VIII")
        check(
            HarmonyCue.midi("Cb4") == 59 && HarmonyCue.midi("B♯3") == 60 && HarmonyCue.midi("F##4") == 67,
            "written notes including double accidentals and octave boundaries")
        check(units[0].neighbor(-1) == nil && units.last?.neighbor(1) == nil, "book ends do not wrap")
        for (a, b) in zip(units, units.dropFirst()) {
            check(
                a.neighbor(1) == b && b.neighbor(-1) == a, "previous, next and reverse order cross chapter boundaries"
            )
        }
        let folder = URL(fileURLWithPath: "docs/HarmonyBooks", isDirectory: true)
        var books = [HarmonyBook: PDFDocument]()
        for book in HarmonyBook.allCases {
            let url = folder.appendingPathComponent(book.filename)
            let document = PDFDocument(url: url)
            check(
                !book.title.isEmpty && url.pathExtension == "pdf" && book.pageCount > 0
                    && document?.pageCount == book.pageCount && document?.isLocked == false,
                "readable local textbook with matching page count: \(book.filename)")
            books[book] = document
            let lessons = book.lessons
            check(book.chapterCount == (book == .orem ? 30 : 34), "the printed chapter count")
            check(
                Set(lessons.map(\.chapter)) == Set(book.firstChapter...book.chapterCount),
                "no skipped chapter or introduction")
            check(
                lessons.map(\.chapter) == lessons.map(\.chapter).sorted()
                    && lessons.map(\.printPage) == lessons.map(\.printPage).sorted(), "follow the printed order")
            for lesson in lessons {
                let index = lesson.chapter - book.firstChapter
                let start = book.chapterPages[index]
                let end =
                    index + 1 < book.chapterPages.count ? book.chapterPages[index + 1] : (book == .orem ? 144 : 137)
                check((start...end).contains(lesson.printPage), "within chapter or shared page: \(lesson.title)")
            }
        }
        let sandbox = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: sandbox) }
        let m = Studio()
        m.audio.disabled = true
        m.startSession(dataAt: sandbox, hardware: false)
        m.studyHarmony()
        defer { m.shutdown() }
        let indexText = try? String(contentsOf: folder.appendingPathComponent("README.md"), encoding: .utf8)
        for unit in units {
            check(
                indexText?
                    .contains(
                        "| \(unit.title) | [\(unit.printPage)](\(unit.book.filename)#page=\(unit.pdfPage)) | \(unit.pdfPage) | \(unit.steps.count) |"
                    ) == true,
                "lesson index agrees with the app: \(unit.title)")
            check(unit.chapterPDFPage > 0 && unit.chapterPDFPage <= unit.pdfPage, "go to chapter start")
            let book = unit.book
            check(
                [unit.title, unit.principle, unit.question, unit.answer, unit.assignment].allSatisfy { !$0.isEmpty },
                "complete lesson: \(unit.title)")
            check(
                unit.printPage > 0 && (1...book.pageCount).contains(unit.pdfPage)
                    && books[book]?.page(at: unit.pdfPage - 1) != nil,
                "print and PDF page reference for \(unit.title)")
            check((2...4).contains(unit.steps.count), "step count for \(unit.title)")
            for (i, cue) in unit.steps.enumerated() {
                let label = "\(unit.title) step \(i + 1)"
                check(
                    [cue.title, cue.instruction, cue.explanation]
                        .allSatisfy {
                            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        }, "guided text for \(label)")
                let pitches = cue.pitches
                check(
                    pitches.count == cue.spellings.count && !pitches.isEmpty
                        && pitches.allSatisfy { (36...84).contains($0) },
                    "playable target for \(label)")
                check(cue.run || pitches == Set(pitches).sorted(), "chord keys in ascending order: \(label)")
                let frames = cue.frames
                check(
                    frames.allSatisfy { $0.index == i } && frames.flatMap(\.pitches) == pitches, "notes in step order"
                )
                m.harmonyPlayer.play(frames, on: m)
                check(m.harmonyPlayer.current == frames.first, "audition matches the target for \(label)")
                var response = HarmonyResponse()
                response.follow(cue, previous: [], played: [96])
                check(!response.matched && response.cursor == 0, "an unrelated key cannot advance a step")
                for (offset, frame) in frames.enumerated() {
                    let played = Set(frame.pitches)
                    response.follow(cue, previous: [], played: played)
                    response.follow(cue, previous: played, played: [])
                    check(
                        response.matched == (offset == frames.count - 1),
                        "release cannot advance or erase success: \(label)")
                }
            }
        }
        let build = triads[1]
        let common = HarmonyBook.orem.lessons.first(where: { $0.chapter == 10 })!
        m.selectHarmonyLesson(build)
        for (step, pitch) in [62, 65, 69].enumerated() {
            m.selectHarmonyLesson(build)
            m.playHarmonyKey(pitch, from: .midi)
            check(
                m.testKeys == Set(build.steps[step].pitches),
                "adding a chord tone keeps the previously held notes")
        }
        m.selectHarmonyLesson(common)
        check(m.testKeys.isEmpty && m.harmonyTouches.isEmpty, "changing lesson clears the previous chord")
        m.playHarmonyKey(60, from: .midi)
        m.selectHarmonyLesson(common, read: true)
        m.playHarmonyKey(64, from: .midi)
        m.playHarmonyKey(67, from: .keyboard)
        check(m.harmonyReading && m.testKeys.isEmpty && m.harmonyTouches.isEmpty, "reading silences lesson keys")
        m.leaveHarmony()
        check(!m.harmonyReading, "leaving the course closes the book")
        m.persist()
        let restored = Studio()
        restored.audio.disabled = true
        restored.startSession(dataAt: sandbox, hardware: false)
        check(
            restored.harmonyUnit == common && !restored.harmonyReading && !restored.harmonyReview
                && restored.saved.isEmpty,
            "restore just the lesson bookmark across launches, not a take")
        restored.shutdown()
        check(!m.live && m.saved.isEmpty && m.harmonyPlayer.current == nil, "lesson auditions leave no practice take")
    }

    @MainActor static func harmonyPlayback() async {
        beginnerHarmony()
        let m = Studio()
        m.audio.disabled = true
        m.navigate(.score)
        m.changeHands(.right)
        m.selectRange(1, 2)
        m.transpose = 3
        let lesson = m.lesson.title
        let context = HarmonyContext(range: 1...2, analysis: ScoreTonality(m.lesson).analyze(1...2))
        let cursor = m.cursor
        m.replay(demo: true)
        check(m.playing && m.clock != nil, "start a real score demonstration")
        m.openHarmony(context)
        check(
            !m.playing && m.clock == nil && m.activeNotes.isEmpty && m.lit.isEmpty && !m.pedalDown,
            "stop score sounds, pedal and clock before auditioning")
        check(m.cursor == cursor, "restore pre-demo score position")
        let player = m.harmonyPlayer
        let ex = HarmonyExercise(key: HarmonyExercise.cMajor)
        var selected = ex
        selected.alternative = true
        let pair = selected.pair(for: 1)
        player.play(pair, on: m)
        check(player.current == pair[0] && player.current?.pitches == [60, 65, 69], "display F first")
        for _ in 0..<150 where !player.atPairTarget { try? await Task.sleep(for: .milliseconds(10)) }
        check(player.current == pair[1] && player.current?.pitches == [62, 65, 69], "same slot now displays Dm")
        player.stop()
        check(player.current == nil && selected.chords[1].symbol == "Dm", "return to selected target")
        let all = ex.frames(0...3)
        player.play(all, on: m)
        check(m.panel == .harmony && player.index == 0 && !m.playing && !m.live, "isolated chord preview")
        player.togglePause()
        check(player.paused && player.index == 0, "pause preserves the chord")
        player.togglePause()
        check(!player.paused && player.index == 0, "resume preserves the chord")
        player.play(ex.frames(2...3), on: m)
        player.togglePause()
        try? await Task.sleep(for: .milliseconds(1100))
        check(player.paused && player.index == 2, "discard previous timers when changing examples")
        player.togglePause()
        m.updateOutput(OutputDevice(name: "Test", wireless: false, id: 123))
        check(player.index == nil && !player.paused && m.routePaused, "device change stops preview")
        player.play(all, on: m)
        check(player.index == nil && player.error != nil, "do not resume on unconfirmed output")
        m.routePaused = false
        m.volume = 0
        player.play(all, on: m)
        check(player.index == nil && player.error != nil, "zero volume guidance")
        m.volume = 0.4
        player.play(all, on: m)
        func input(_ pitch: Int, down: Bool) {
            m.inputEvent(KeyMessage(kind: down ? .down : .up, number: pitch, value: 70, channel: 1, time: m.now))
        }
        for pitch in [60, 65, 69] { input(pitch, down: true) }
        check(player.index == nil && m.testKeys == [60, 65, 69], "try IV on the piano during playback")
        input(60, down: false)
        input(62, down: true)
        check(m.testKeys == [62, 65, 69] && m.held.isEmpty, "keep two common tones on the piano")
        player.play(all, on: m)
        input(65, down: false)
        check(m.testKeys.isEmpty && player.index == 0, "a late key release cannot stop a demo")
        m.panel = nil
        check(player.index == nil && m.harmonyContext == nil, "close stops playback synchronously")
        player.play(all, on: m)
        check(player.index == nil && m.audio.shift == 3 && m.transpose == 3, "late playback request ignored")
        check(m.lesson.title == lesson && m.hands == .right && m.loopBar == 1 && m.throughBar == 2, "preserve range")
        check(m.hits.isEmpty && m.saved.isEmpty && m.mode == .ready, "no practice take")
        m.armPractice()
        m.keyDown(m.needed[0].pitch)
        m.openHarmony(context)
        m.studyHarmony()
        check(
            m.live && m.panel == nil && !m.studyingHarmony && m.saved.isEmpty,
            "neither entry interrupts a live take")
        m.reset()
        await harmonyDirectEntry()
        await harmonyAfterPass()
    }

    @MainActor private static func harmonyDirectEntry() async {
        let m = Studio()
        m.audio.disabled = true
        m.reset(true)
        let original = m.hits.map(\.id)
        let player = m.harmonyPlayer
        let example = HarmonyExercise(key: HarmonyExercise.cMajor, alternative: true)
        let pair = example.pair(for: 1)
        m.studyHarmony()
        check(
            m.harmonyActive && m.studyingHarmony && m.harmonyContext == nil && player.index == nil && !m.mic.enabled,
            "silent direct entry without a score or piano")
        player.play(pair, on: m)
        check(player.current?.chord?.symbol == "F" && player.current?.pitches == [60, 65, 69], "direct IV to ii")
        m.playHarmonyKey(60, from: .keyboard)
        m.playHarmonyKey(60, from: .pointer)
        m.releaseHarmonyKey(60, from: .keyboard)
        check(player.index == nil && m.testKeys == [60], "one pitch shared by the computer keyboard and mouse")
        m.releaseHarmonyKey(60, from: .pointer)
        m.playHarmonyKey(65, from: .keyboard)
        m.open(.settings)
        check(!m.harmonyActive && m.testKeys.isEmpty && m.harmonyTouches.isEmpty, "settings clear the keyboard")
        m.panel = nil
        m.navigate(.pulse)
        check(
            m.page == .pulse && !m.studyingHarmony && m.hits.map(\.id) == original && m.saved.isEmpty,
            "return to free play without recording")
        m.mic = ListeningState(phase: .ready, armedAt: m.now)
        m.studyHarmony()
        check(!m.studyingHarmony && m.mic.armed && !m.canStudyHarmony, "never take over an armed microphone")
        m.mic = ListeningState()

        m.navigate(.score)
        m.changeHands(.right)
        m.selectRange(6, 7)
        m.setPracticeTempo(83)
        m.transpose = -2
        let lessonID = m.lesson.id
        m.armPractice()
        let start = m.now
        for step in m.steps[m.targetStart..<m.targetEnd] {
            let time = start + (step.beat - m.practiceStart) * 0.5
            for note in step.keys {
                m.keyDown(note.pitch, at: time)
                m.keyUp(note.pitch, at: time + 0.1)
            }
        }
        for _ in 0..<100 where m.live { try? await Task.sleep(for: .milliseconds(10)) }
        check(m.saved.count == 1 && m.previousPass?.id == m.saved.first?.id, "right hand passage ready for review")
        let pass = m.saved[0]
        let cursor = m.cursor
        m.replay(demo: true)
        m.studyHarmony()
        check(!m.playing && m.clock == nil && m.lit.isEmpty && m.cursor == cursor, "stop score demo before study")
        let g = HarmonyExercise(key: TonalKey(tonic: 7, minor: false), alternative: true)
        player.play(g.pair(for: 1), on: m)
        check(player.current?.chord?.symbol == "C" && m.transpose == -2, "independent G major example")
        func input(_ kind: KeyMessage.Kind, _ pitch: Int, _ value: Int) {
            m.inputEvent(KeyMessage(kind: kind, number: pitch, value: value, channel: 1, time: m.now))
        }
        input(.down, 67, 92)
        input(.pedal, 64, 127)
        m.playHarmonyKey(69, from: .keyboard)
        m.keyDown(60)
        m.replay(demo: true)
        check(
            m.testKeys == [67, 69] && !m.pedalDown && !m.live && !m.playing && player.index == nil,
            "audition input stays out of the practice transport")
        m.leaveHarmony()
        input(.up, 67, 0)
        input(.pedal, 64, 0)
        m.releaseHarmonyKey(69, from: .keyboard)
        check(
            m.testKeys.isEmpty && m.harmonyTouches.isEmpty && !m.pedalDown && !m.live && m.previousPass?.id == pass.id
                && m.lesson.id == lessonID && m.hands == .right && m.startBar == 6 && m.endBar == 7 && m.tempo == 83,
            "late key-up and pedal preserve the pending right hand passage")
        m.reviewPreviousPass()
        let offset = m.pageOffset
        m.replay(back: true)
        m.studyHarmony()
        player.play(pair, on: m)
        check(m.studyingHarmony && player.current == pair[0] && m.panel == nil, "audition during report replay")
        m.navigate(.score)
        check(
            m.panel == .report && m.pageOffset == offset && m.activeTake?.id == pass.id && player.index == nil
                && m.saved.map(\.id) == [pass.id] && m.hits.map(\.id) == pass.hits.map(\.id),
            "restore report with unchanged take and hits")
    }

    @MainActor private static func harmonyAfterPass() async {
        let m = Studio()
        m.audio.disabled = true
        m.navigate(.score)
        m.changeHands(.both)
        m.selectRange(6, 11)
        m.continuous = true
        m.armPractice()
        let start = m.now
        for step in m.steps[m.targetStart..<m.targetEnd] {
            let time = start + (step.beat - m.practiceStart) * 0.5
            for note in step.keys where step.beat != 32 || note.hand != .left {
                m.keyDown(note.pitch, at: time)
                m.keyUp(note.pitch, at: time + 0.1)
            }
        }
        for _ in 0..<100 where m.live { try? await Task.sleep(for: .milliseconds(10)) }
        check(m.previousPass?.omissions?.map(\.hand) == [.left] && m.saved.count == 1, "one pass missing left G3")
        let pass = m.saved[0]
        let context = HarmonyContext(range: 6...11, analysis: ScoreTonality(m.lesson).analyze(6...11))
        let frames = HarmonyExercise(key: HarmonyExercise.cMajor).pair(for: 1)
        m.style = .tonality
        m.openHarmony(context)
        m.harmonyPlayer.play(frames, on: m)
        check(m.harmonyPlayer.current == frames[0], "can audition before reviewing a pass")
        m.panel = nil
        check(m.previousPass?.id == pass.id && m.hits.isEmpty && m.pageOffset == nil, "preserve pending review")
        m.reviewPreviousPass()
        check(
            m.panel == .report && m.pageOffset == 28 && m.reviewInsight.hand == .left && m.practiceBar == 9,
            "first review focuses the missed left hand")
        m.turnTrace(1)
        m.open(.takeTonality)
        m.open(.report)
        m.replay(back: true)
        m.openHarmony(context)
        m.harmonyPlayer.play(frames, on: m)
        check(!m.playing && m.clock == nil && m.harmonyPlayer.current == frames[0], "stop replay before audition")
        m.open(.report)
        check(
            m.panel == .report && m.harmonyPlayer.current == nil && m.harmonyContext == nil && m.testKeys.isEmpty,
            "returning to the report stops the audition")
        check(
            m.pageOffset == 32 && m.practiceTarget(for: m.reviewInsight)?.label == "左手 · 第 9 小节"
                && m.hands == .both && m.loopBar == 6 && m.throughBar == 11 && m.style == .tonality,
            "retain manual trace page, hand suggestion and practice range")
        check(
            m.activeTake?.id == pass.id && m.saved.map(\.id) == [pass.id] && m.hits.map(\.id) == pass.hits.map(\.id),
            "no extra take or changed hits after audition")
    }
}
