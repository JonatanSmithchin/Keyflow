import Foundation

extension TestHarness {
    @MainActor private static func practiceStudio(_ root: URL) -> Studio {
        let m = Studio()
        m.audio.disabled = true
        m.startSession(dataAt: root, hardware: false)
        return m
    }

    @MainActor static func checkDailyPractice(_ root: URL) async throws {
        checkFreePlay(root.appendingPathComponent("FreePlay"))
        checkFreeFollowing()
        checkFreeRepeats()
        checkReadingPosition()
        try checkScoreReading(root.appendingPathComponent("Reading"))
        checkFollowingRecovery()
        let m = practiceStudio(root)
        m.changeHands(.right)
        m.selectRange(8, 9)
        m.setPracticeTempo(83)
        m.armPractice()
        let notes = m.steps[m.targetStart..<m.targetEnd].flatMap(\.keys)
        let clock = m.now
        func midi(_ kind: KeyMessage.Kind, _ pitch: Int, _ value: Int, _ time: Double) {
            m.inputEvent(KeyMessage(kind: kind, number: pitch, value: value, channel: 3, time: clock + time))
        }
        // A complete pass must not close while either a key or CC64 is down.
        for n in notes {
            let time = (n.beat - 28) * 0.4
            midi(.down, n.pitch, 73, time)
            if n != notes.last { midi(.up, n.pitch, 0, time + 0.1) }
        }
        midi(.pedal, 64, 127, 3)
        midi(.up, notes.last!.pitch, 0, 3.1)
        try await Task.sleep(nanoseconds: 250_000_000)
        check(m.live && m.held.isEmpty && m.pedalDown && m.saved.isEmpty, "wait for pedal after last key")
        midi(.pedal, 64, 0, 3.5)
        try await Task.sleep(nanoseconds: 250_000_000)
        check(
            m.mode == .ready && m.practiceArmed && m.panel == nil && m.cursor == m.targetStart && m.nowBar == 8
                && m.saved.count == 1 && m.previousPass?.pedals.map(\.down) == [true, false]
                && m.hits.isEmpty && m.held.isEmpty && !m.pedalDown && m.clock == nil && m.bpm == nil,
            "release pedal, save exactly one pass and wait at selection start")
        check(abs(m.saved[0].duration - 3.5) < 0.001, "include the final pedal tail in the completed pass")
        for n in notes {
            let time = 4 + (n.beat - 28) * 0.4
            midi(.down, n.pitch, 62, time)
            if n == notes.last {
                midi(.pedal, 64, 127, time + 0.02)
                midi(.pedal, 64, 0, time + 0.04)
                try await Task.sleep(nanoseconds: 250_000_000)
                check(m.live && m.held == [n.pitch] && m.saved.count == 1, "wait for final key after pedal")
            }
            midi(.up, n.pitch, 0, time + 0.1)
        }
        let next = 4 + (notes.last!.beat - 28) * 0.4 + 0.101
        midi(.down, notes[0].pitch, 99, next)
        check(
            m.live && m.saved.count == 2 && m.hits.count == 1 && m.hits[0].time == 0 && m.hits[0].velocity == 99
                && m.hits[0].channel == 3 && m.hits[0].beat == 28 && m.liveStart == clock + next,
            "a one-millisecond gap must not swallow, retime or misattribute the first attack")
        midi(.up, notes[0].pitch, 0, next + 0.1)
        m.keyDown(74, at: clock + next + 0.2)
        m.keyUp(74, at: clock + next + 0.3)
        for n in notes.dropFirst() {
            let time = clock + next + (n.beat - 28) * 0.4
            m.keyDown(n.pitch, at: time)
            m.keyUp(n.pitch, at: time + 0.1)
        }
        try await Task.sleep(nanoseconds: 250_000_000)
        let last = m.saved.first!
        check(
            m.saved.count == 3 && Set(m.saved.map(\.id)).count == 3 && m.previousPass?.id == last.id
                && last.hits.filter(\.pitchMiss).count == 1 && last.hits.count == notes.count + 1
                && m.saved.dropFirst().allSatisfy { $0.hits.count == notes.count },
            "rapid MIDI and keyboard passes each have exactly one independent history item")
        m.cancelPractice()
        midi(.down, 53, 68, next + 5)
        midi(.up, 53, 0, next + 5.2)
        check(
            !m.live && !m.practiceArmed && m.previousPass?.id == last.id && m.saved.count == 3,
            "leaving a loop keeps the last pass available during free play")
        m.reviewPreviousPass()
        check(
            m.mode == .review && m.panel == .report && m.activeTake?.id == last.id
                && m.hits.map(\.id) == last.hits.map(\.id) && m.tempo == 83 && m.saved.count == 3,
            "open previous pass without duplicating a take")
        m.shutdown()
        let reopened = practiceStudio(root)
        check(
            reopened.lesson.id == m.lesson.id && reopened.startBar == 8 && reopened.endBar == 9
                && reopened.tempo == 83
                && reopened.hands == .right && reopened.mode == .ready && reopened.cursor == reopened.targetStart
                && reopened.saved.count == 3 && !reopened.mic.enabled && !reopened.practiceArmed
                && reopened.previousPass == nil,
            "reopen at the beginning of the selected hand and passage, with three persisted takes")
        reopened.selectRange(nil)
        reopened.freeFollowEnabled = false
        reopened.shutdown()
        let whole = practiceStudio(root)
        check(!whole.freeFollowEnabled && whole.freeStepIndex == nil, "remember the switch, never a free position")
        whole.freeFollowEnabled = true
        check(whole.loopBar == nil && whole.throughBar == nil && whole.cursor == 0, "clearing the loop persists")
        whole.selectRange(9)
        whole.shutdown()
        let single = practiceStudio(root)
        check(single.startBar == 9 && single.endBar == 9 && single.throughBar == nil, "single measure persists")
        single.shutdown()
        try checkRangeFallbacks(root)
        try await checkPassEndings(root.appendingPathComponent("Endings"))
        checkReviewFocus(root.appendingPathComponent("Review"))
        print("PASS three selected takes, pedal release order, fast restart, later grace, opt-in mic and saved range")
    }

    @MainActor private static func checkFreePlay(_ root: URL) {
        let m = practiceStudio(root)
        defer { m.shutdown() }
        let start = m.now
        let cursor = m.cursor
        func midi(_ kind: KeyMessage.Kind, _ key: Int, _ offset: Double) {
            let event = KeyMessage(
                kind: kind, number: key, value: kind == .up ? 0 : 90, channel: 1, time: start + offset)
            m.inputEvent(event)
        }
        m.keyDown(61, at: start)
        midi(.down, 64, 0.1)
        check(m.freeKeys == [61, 64] && !m.live && !m.practiceArmed, "keyboard and MIDI share free play")
        m.keyUp(61, at: start + 0.2)
        midi(.up, 64, 0.3)
        midi(.down, 64, 0.4)
        m.keyDown(64, at: start + 0.5)
        midi(.up, 64, 0.6)
        check(m.freeKeys == [64], "one pitch remains held by the computer keyboard")
        m.keyUp(64, at: start + 0.7)
        check(
            m.freeKeys.isEmpty && m.hits.isEmpty && m.omissions.isEmpty && m.pending.isEmpty && m.cursor == cursor
                && m.clock == nil && m.panel == nil && m.saved.isEmpty,
            "free notes have no timing, score, report or history")
        m.armPractice()
        check(m.practiceArmed && !m.live && m.clock == nil && m.hits.isEmpty, "arming waits for the first note")
        m.cancelPractice()
        midi(.down, 60, 2)
        midi(.up, 60, 2.1)
        check(!m.live && !m.practiceArmed && m.hits.isEmpty && m.saved.isEmpty, "cancel before first note")
        m.armPractice()
        m.open(.device)
        midi(.down, 62, 3)
        midi(.up, 62, 3.1)
        m.panel = nil
        check(!m.practiceArmed && !m.live && m.saved.isEmpty, "device checks cancel pending practice")
        m.armPractice()
        midi(.down, 60, 5)
        midi(.up, 60, 5.2)
        check(
            m.live && m.clock != nil && m.liveStart == start + 5 && m.hits.count == 1 && m.hits[0].time == 0,
            "first armed MIDI attack sets the time origin")
        m.finish()
        let take = m.saved.first
        midi(.down, 65, 6)
        midi(.up, 65, 6.1)
        check(
            !m.live && !m.practiceArmed && m.panel == nil && m.clock == nil && m.saved.count == 1
                && m.activeTake?.id == take?.id && m.hits.map(\.id) == take?.hits.map(\.id),
            "free notes after a take leave its history and optional review intact")
    }

    @MainActor private static func checkFreeFollowing() {
        let m = Studio()
        m.audio.disabled = true
        defer { m.shutdown() }
        let melody = [60, 64, 62, 67, 65, 69, 71, 66, 72, 70, 74, 76, 73, 77, 75, 79]
        let bass = [43, 45, 47, 48, 50, 52, 53, 55]
        m.imported = [
            Lesson(
                title: "Free following", caption: "", tempo: 120, targets: melody.map { Target($0, 0) },
                bass: bass.map { Target($0, 0, 2) })
        ]
        m.navigate(.score)
        m.choose(Lesson.library.count)
        m.changeHands(.right)
        var time = m.now
        func play(_ pitches: Int...) {
            for (i, pitch) in pitches.enumerated() {
                m.inputEvent(
                    KeyMessage(kind: .down, number: pitch, value: 74, channel: 1, time: time + 0.015 * Double(i)))
            }
            for pitch in pitches {
                m.inputEvent(KeyMessage(kind: .up, number: pitch, value: 0, channel: 1, time: time + 0.2))
            }
            time += 0.5
        }
        func at(_ index: Int) -> Bool {
            let beat = m.steps[index].beat
            return m.freeStepIndex == index && m.progressBeat == beat && m.nowBar == Int(beat) / m.lesson.meter + 1
        }
        check(m.freeFollowEnabled && m.freeStepIndex == nil, "free score following starts enabled but unlocated")
        for p in melody.prefix(3) { play(p) }
        check(at(2), "highlight the last played note")
        play(61)
        check(at(2), "an unrelated pitch leaves the last free position visible")
        play(67)
        play(69)
        play(71)
        check(at(6), "free following continues past a missed target")
        m.freeFollowEnabled = false
        check(m.freeStepIndex == nil, "turning off following clears the free position")
        for p in melody[8...11] { play(p) }
        check(m.freeStepIndex == nil, "playing with following off does not locate a phrase")
        m.freeFollowEnabled = true
        for p in melody[8...11] { play(p) }
        check(at(11), "start free playing in the third bar")
        for p in melody[8...10] { play(p) }
        check(at(10), "repeating a few nearby notes can move the position back")
        play(76)
        check(at(11), "resume in order after a short rewind")
        for p in melody.prefix(4) { play(p) }
        check(at(11), "playing a distant phrase does not rewind to the first bar")
        for p in melody[12...] { play(p) }
        check(at(15), "the expected notes continue from the locked position")
        time += 15
        for p in melody.prefix(4) { play(p) }
        check(at(15), "the end of the score never wraps to the opening, even after a pause")
        m.relocateFreeScore()
        check(m.freeStepIndex == nil && m.freeFollowEnabled, "explicit relocation clears only the position")
        for p in melody.prefix(4) { play(p) }
        check(at(3), "the opening can be located again after explicit relocation")
        check(
            m.cursor == 0 && m.pending.isEmpty && m.hits.isEmpty && m.omissions.isEmpty && m.saved.isEmpty
                && !m.live && !m.practiceArmed && m.clock == nil && m.bpm == nil,
            "locating a free performance never starts or scores a practice take")

        m.changeHands(.both)
        check(m.freeStepIndex == nil, "changing hands clears the old location")
        play(43, 60)
        play(64)
        play(62, 45)
        check(at(2) && m.cursor == 0, "two-hand chords follow one score step regardless of key order")
        m.changeHands(.left)
        for p in melody.prefix(4) { play(p) }
        check(m.freeStepIndex == nil, "the unselected hand cannot locate the free position")
        for p in bass.prefix(3) { play(p) }
        check(at(2) && m.progressBeat == 4 && m.nowBar == 2, "left-hand step indices follow their written beats")

        m.changeHands(.right)
        m.selectRange(2, 3)
        for p in melody.prefix(4) { play(p) }
        check(m.freeStepIndex == nil, "free matching stays inside the selected passage")
        for p in melody[4...7] { play(p) }
        check(at(7) && m.cursor == 4, "a selected passage uses absolute step indices")
        m.armPractice()
        check(m.freeStepIndex == nil && m.progressBeat == 4 && !m.live, "arming returns to the passage start")
        play(65)
        play(69)
        check(m.live && m.cursor == 6 && m.freeStepIndex == nil, "practice has its own cursor")
        m.finish()
        let ids = m.hits.map(\.id)
        let take = m.activeTake?.id
        for p in melody[8...11] { play(p) }
        check(
            at(11) && m.cursor == 6 && m.hits.map(\.id) == ids && m.activeTake?.id == take && m.saved.count == 1
                && m.saved.first?.id == take && m.saved.first?.hits.map(\.id) == ids && m.panel == nil,
            "free following leaves the prior take and its review intact")
        m.navigate(.pulse)
        for p in melody[4...7] { play(p) }
        check(m.freeStepIndex == nil && !m.live, "rhythm mode never follows the score")
    }

    @MainActor private static func checkFreeRepeats() {
        let m = Studio()
        m.audio.disabled = true
        defer { m.shutdown() }
        m.navigate(.score)
        var time = m.now
        func play(_ p: Int) {
            let locked = m.manualTop == nil ? m.freeStepIndex : nil
            m.keyDown(p, at: time)
            m.keyUp(p, at: time + 0.1)
            time += 0.3
            if let locked {
                check(
                    m.freeStepIndex.map { (-4...3).contains($0 - locked) } == true,
                    "each attack stays within four steps back and three forward")
            }
        }
        for index in Lesson.library.indices {
            m.choose(index)
            for hand in m.allowedHands {
                m.changeHands(hand)
                for (i, step) in m.steps.enumerated() {
                    for note in step.keys.reversed() {
                        m.keyDown(note.pitch, at: time)
                    }
                    for note in step.keys { m.keyUp(note.pitch, at: time + 0.1) }
                    time += 0.4
                    check(
                        m.freeStepIndex == i, "free follower stays in order on repeated notes and simultaneous chords"
                    )
                }
            }
        }
        let phrase = [
            60, 62, 64, 65, 67, 66, 65, 65,
            60, 62, 64, 71, 67, 66, 66, 70,
            73, 75, 74, 72, 76, 77, 79, 78,
            60, 62, 64, 71, 81, 80, 82, 83,
        ]
        m.imported = [
            Lesson(title: "Repeats", caption: "", tempo: 100, targets: phrase.map { Target($0, 0) })
        ]
        m.choose(Lesson.library.count)
        m.changeHands(.right)
        for p in phrase[0...2] { play(p) }
        check(m.freeStepIndex == 2, "the opening takes priority over identical later phrases")
        play(71)
        check(m.freeStepIndex == 2, "a wrong note completing a distant phrase cannot pull the cursor there")
        play(65)
        check(m.freeStepIndex == 3, "the immediate successor wins over nearby repeated notes")
        time += 12
        for p in phrase[16...19] { play(p) }
        check(m.freeStepIndex == 3, "a long pause does not unlock global searching")
        m.relocateFreeScore()
        for p in phrase[24...27] { play(p) }
        check(
            m.freeStepIndex == nil,
            "a fresh search waits through an ambiguous repeat instead of choosing its first copy")
        play(81)
        check(m.freeStepIndex == 28, "the distinguishing note locates the later occurrence")
        m.relocateFreeScore()
        for p in phrase[16...19] { play(p) }
        check(m.freeStepIndex == 19, "a fresh search can locate a distant phrase")

        m.measuresPerRow = 2
        m.setViewport(1)
        m.turnRows(-1)
        check(m.manualTop == 1, "scroll to the row starting in bar three")
        for p in phrase[8...10] { play(p) }
        check(m.freeStepIndex == 10 && m.manualTop == nil, "manual scroll disambiguates identical phrases")
        play(71)
        check(m.freeStepIndex == 11, "after a manual jump the new phrase continues in order")
        for p in phrase[8...10] { play(p) }
        check(m.freeStepIndex == 11, "an ambiguous repeated fragment cannot even trigger a local rewind")
        time += 12
        play(65)
        check(m.freeStepIndex == 11, "one unrelated key after a pause cannot move the page")
        for p in phrase[0...4] { play(p) }
        check(m.nowBar >= 3 && m.nowBar <= 4, "an earlier repeated phrase stays near the current line")
        m.relocateFreeScore()
        for p in phrase[0...4] { play(p) }
        check(m.freeStepIndex == 4, "an explicit restart permits returning to the first line")
        m.replay(demo: true)
        check(m.freeStep == nil, "demo takes over the display")
        m.stopReplay()
        check(m.freeStepIndex == 4 && m.nowBar == 2, "return to the free position after demonstration")
        check(m.hits.isEmpty && m.saved.isEmpty && m.clock == nil, "following produces no practice record")
        print("PASS free score location, repeated phrases, manual scroll, simultaneous chords, restart and demo")
    }

    @MainActor private static func checkReadingPosition() {
        let m = Studio()
        m.audio.disabled = true
        defer { m.shutdown() }
        let ascending = Array(40..<88)
        m.imported = [
            Lesson(title: "Location", caption: "", tempo: 80, targets: ascending.map { Target($0, 0) })
        ]
        m.navigate(.score)
        m.choose(Lesson.library.count)
        m.changeHands(.right)
        m.measuresPerRow = 2
        m.originalRows = 2
        m.focus = true
        m.setViewport(3)
        var t = m.now
        func play(_ i: Int) {
            m.keyDown(ascending[i], at: t)
            m.keyUp(ascending[i], at: t + 0.11)
            t += 0.35
        }
        func top() -> Int { m.viewportTop(line: (m.nowBar - 1) / 2, rows: 6, visible: 3) }
        for i in 0...16 { play(i) }
        check(m.readingScore && top() == 1, "entering a third row reveals the following row")
        play(14)
        play(15)
        check(m.freeStepIndex == 15 && top() == 1, "a local correction can cross a line without flipping the page")
        play(16)
        play(19)
        check(m.freeStepIndex == 16, "a single stray key ahead does not turn the page")
        play(20)
        play(21)
        check(m.freeStepIndex == 21, "recover after two missing attacks with bounded movement")
        for i in 22...32 { play(i) }
        for i in [28, 29, 25, 26, 22, 23] { play(i) }
        check((m.freeStepIndex ?? 0) >= 28, "several local guesses cannot walk backward through the piece")
        m.relocateFreeScore()
        for i in 44...47 { play(i) }
        check(top() == 3, "last window is clamped to the final three rows")
        m.turnRows(-1)
        check(m.manualTop == 2, "the first upward scroll at the end moves one row")
        m.focus = false
        check(
            !m.readingScore && m.originalRows == 2 && !m.largeScore, "restore the original keyboard and row choices")
        print("PASS bounded rewinds, two missed onsets, stable page turns and restored reading layout")
    }

    @MainActor private static func checkFollowingRecovery() {
        let m = Studio()
        m.audio.disabled = true
        defer { m.shutdown() }
        let scale = [60, 62, 64, 65, 67, 69, 71, 72, 74, 76, 77, 79]
        m.imported = [
            Lesson(
                title: "Ascending", caption: "", tempo: 120, targets: scale.map { Target($0, 0) },
                bass: [Target(48, 0, 12)])
        ]
        m.navigate(.score)
        m.choose(Lesson.library.count)
        m.changeHands(.right)
        m.continuous = true
        let start = m.now
        func play(_ p: Int, _ time: Double) {
            m.keyDown(p, at: start + time)
            m.keyUp(p, at: start + time + 0.1)
        }
        func checkTail(_ context: String) {
            let targets = m.hits.filter { $0.extra != true }.suffix(4)
            check(
                m.cursor == m.targetEnd && targets.map(\.beat) == [8, 9, 10, 11]
                    && targets.allSatisfy { $0.expected == $0.pitch && $0.kind == 0 }
                    && abs((m.bpm ?? 0) - 120) <= 5,
                "score and tempo recover after \(context)")
            m.finish()
        }

        m.armPractice()
        for (i, pitch) in scale.enumerated() {
            if i == 4 { play(66, 1.72) }
            play(pitch, Double(i) * 0.5)
        }
        check(
            m.hits.filter(\.pitchMiss).map(\.pitch) == [66] && m.hits.first { $0.pitch == 66 }?.extra == true
                && m.omissions.isEmpty, "an intervening extra note does not consume a target")
        checkTail("extra note")

        m.armPractice()
        // Skip the second note entirely, keeping the same spacing between played keys.
        for (i, pitch) in scale.enumerated() where i != 1 { play(pitch, Double(i == 0 ? 0 : i - 1) * 0.5) }
        check(
            m.omissions.map(\.pitch) == [62] && !m.hits.contains(where: \.pitchMiss),
            "an early omission without a pause does not turn into a string of substitutions")
        checkTail("early omission")

        m.armPractice()
        for (i, pitch) in scale.enumerated() { play(i == 3 ? 66 : pitch, Double(i) * 0.5) }
        let misses = m.hits.filter(\.pitchMiss)
        check(
            misses.map(\.pitch) == [66] && misses.first?.expected == 65 && misses.first?.extra != true
                && m.omissions.isEmpty, "a wrong note followed by the next target remains one substitution")
        checkTail("substitution")

        m.armPractice()
        for (i, pitch) in scale.enumerated() {
            play(pitch, Double(i) * 0.5 + (i >= 4 ? 0.36 : 0))
        }
        check(m.hits[4].kind == 1 && m.omissions.isEmpty, "preserve the original late attack")
        checkTail("a sustained clock offset")

        m.armPractice()
        for (i, pitch) in scale.enumerated() {
            if i == 5 {
                play(68, 2.2)
                play(70, 2.35)
            }
            play(pitch, Double(i) * 0.5)
        }
        check(m.hits.filter { $0.extra == true }.map(\.pitch) == [68, 70], "two intervening attacks")
        checkTail("two extras")

        m.armPractice()
        for (i, pitch) in scale.enumerated() where i != 5 && i != 6 {
            play(pitch, Double(i < 5 ? i : i - 2) * 0.5)
        }
        check(m.omissions.map(\.pitch) == [69, 71] && !m.hits.contains(where: \.pitchMiss), "two dropped notes")
        checkTail("two omissions after tempo lock")

        m.armPractice()
        for (i, pitch) in scale.enumerated() {
            if i == scale.count - 1 { play(78, 5.25) }
            play(pitch, Double(i) * 0.5)
        }
        check(m.hits.last?.expected == 79 && m.hits.dropLast().last?.extra == true, "correct the last target")
        checkTail("extra before the end")

        m.changeHands(.both)
        m.armPractice()
        for (i, pitch) in [48, 61, 60].enumerated() { m.keyDown(pitch, at: start + Double(i) * 0.015) }
        for pitch in [48, 61, 60] { m.keyUp(pitch, at: start + 0.2) }
        play(62, 0.5)
        check(
            m.cursor == 2 && m.matchedPairs.count == 1 && m.hits.filter(\.pitchMiss).map(\.pitch) == [61]
                && m.hits.last?.expected == 62 && m.omissions.isEmpty,
            "a simultaneous extra key does not steal the correct right-hand note")
        m.finish()

        m.armPractice()
        for (i, pitch) in [61, 48, 60].enumerated() { m.keyDown(pitch, at: start + Double(i) * 0.015) }
        for pitch in [61, 48, 60] { m.keyUp(pitch, at: start + 0.2) }
        play(62, 0.5)
        check(
            m.cursor == 2 && m.matchedPairs.count == 1 && m.hits.filter(\.pitchMiss).map(\.pitch) == [61]
                && m.hits.first?.extra == true && m.omissions.isEmpty, "wrong note arrived first in a chord")
        m.finish()

        m.choose(0)
        m.changeHands(.right)
        m.armPractice()
        for (i, p) in [60, 62, 64, 67, 65, 64, 62].enumerated() { play(p, Double(i) * 0.5) }
        check(
            m.cursor == 8 && m.omissions.map(\.beat) == [3] && !m.hits.contains(where: \.pitchMiss),
            "a turn after a missing note does not rewind to the repeated pitch")
        m.finish()

        m.changeHands(.right)
        m.continuous = false
        m.armPractice()
        play(60, 0)
        play(64, 0.5)
        play(65, 1)
        check(m.cursor == 1 && m.target?.pitch == 62 && m.omissions.isEmpty, "slow practice waits for D")
    }

    @MainActor private static func checkReviewFocus(_ root: URL) {
        let m = practiceStudio(root)
        defer { m.shutdown() }
        m.changeHands(.both)
        m.selectRange(8, 9)
        m.armPractice()
        let base = m.now
        for step in m.steps[m.targetStart...m.targetStart + 2] {
            let time = base + (step.beat - 28) * 0.5
            let right = step.keys.first { $0.hand == .right }!.pitch
            let left = step.keys.first { $0.hand == .left }!.pitch
            m.keyDown(right, at: time)
            m.keyDown(left, at: time + (step.beat == 32 ? 0.11 : 0.01))
            m.keyUp(left, at: time + 0.2)
            m.keyUp(right, at: time + 0.2)
        }
        m.finish()
        m.open(.report)
        check(
            m.summary.judged.isEmpty && m.hits.allSatisfy { $0.error == nil } && m.advice.contains("左手比另一手晚了 110 ms")
                && m.pageOffset == 28 && m.practiceBar == 9 && m.reviewInsight.hand == nil,
            "estimation can compare hands without manufacturing a timing error")
        m.practice(m.practiceTarget(for: m.reviewInsight)!)
        check(
            m.startBar == 9 && m.endBar == 9 && m.hands == .both && m.mode == .ready,
            "hand alignment suggestions keep both hands and wait for the player")
        let marks = (0..<16)
            .map { i in
                Hit(
                    pitch: 60, time: Double(i * 2), beat: Double(i * 4), error: i < 3 ? nil : 0,
                    group: i, expected: 60, hand: .right)
            }
        var take = Attempt(grid: m.currentGrid, lesson: 0, hits: marks, duration: 32, scoreID: m.lesson.id)
        take.hits[2].extra = true
        take.hits[8].pitch = 61
        m.restore(take)
        check(
            m.advice.contains("第 9 小节") && m.reviewSpot == 32 && m.pageOffset == 28 && m.practiceBar == 9,
            "text, 8–9 trace and shortcut all prioritize the wrong note over a prior extra")
        m.turnTrace(1)
        check(m.pageOffset == 32 && m.practiceBar == 9, "turn one measure from the focused page")
        m.selectedID = marks[9].id
        m.banner = "Other status"
        check(
            m.pageOffset == 32 && m.advice.contains("第 10 小节") && m.practiceBar == 10,
            "selected note wins over the original diagnosis and status message")
        m.turnTrace(1)
        m.replay(back: true)
        m.stopReplay()
        check(
            m.panel == .report && m.pageOffset == 36 && m.selected == nil && m.reviewSpot == 32,
            "manual page retained on return without losing the underlying diagnosis")
        take.hits = marks
        take.omissions = [StaffNote(beat: 4, key: Target(55, 0), hand: .left)]
        m.restore(take)
        check(
            m.advice.contains("左手漏了 G3") && m.pageOffset == 0 && m.practiceBar == 2, "locate a missed left-hand note")
        m.selectedID = marks[0].id
        let manual = m.practiceTarget(for: m.reviewInsight)!
        check(manual.hand == nil && manual.label == "单练第 1 小节", "manual choice cancels the hand suggestion")
        m.practice(manual)
        check(m.hands == .both && m.nowBar == 1, "manual practice keeps current hands")
        m.restore(take)
        let left = m.practiceTarget(for: m.reviewInsight)!
        check(left.label == "左手 · 第 2 小节", "label identifies the suggested hand and bar")
        m.practice(left)
        check(
            m.panel == nil && m.hands == .left && m.mode == .ready && m.startBar == 2 && m.endBar == 2
                && m.cursor == m.targetStart && m.needed.first?.pitch == 55, "wait for left-hand G3 only")
        take.omissions?[0].hand = .both
        m.restore(take)
        check(
            m.reviewInsight.hand == nil && m.practiceBar == 2 && !m.advice.contains("这只手"),
            "unknown hand cannot trigger a hand change")
        take.omissions = nil
        for i in take.hits.indices { take.hits[i].velocity = 64 }
        take.hits[8].error = 145
        m.restore(take)
        check(
            m.advice.contains("力度") && m.reviewSpot == nil && m.practiceBar == nil && m.pageOffset == 56,
            "device-only advice has no unrelated practice shortcut")
        take.hits = marks
        m.restore(take)
        check(m.practiceBar == nil, "a clean take has no inferred problem bar")
        take.hits[4].error = 78
        take.hits[4].window = 85
        take.hits[8].error = 53
        take.hits[8].window = 42
        m.restore(take)
        check(
            m.practiceBar == 9 && m.advice.contains("53 ms"), "prefer a real timing miss to a larger in-window delta")
        for i in 4...14 { take.hits[i].error = i == 8 ? -124 : -88 }
        m.restore(take)
        check(
            m.advice.contains("中位数") && m.advice.contains("第 9 小节") && m.pageOffset == 28 && m.practiceBar == 9,
            "recommended timing example names its actual measure")
        print("PASS review focus, hand advice, manual note, trace paging, device-only advice and ungraded hand lag")
    }

    @MainActor private static func checkRangeFallbacks(_ root: URL) throws {
        let settings = root.appendingPathComponent("settings.json")
        let original = try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as! [String: Any]
        for (first, last) in [(0, 1), (7, 6), (6, Int.max), (Int.max, Int.max)] {
            var bad = original
            bad["loopBar"] = first
            bad["throughBar"] = last
            try JSONSerialization.data(withJSONObject: bad).write(to: settings)
            let m = practiceStudio(root)
            check(
                m.loopBar == nil && m.throughBar == nil && m.isScoreAvailable && m.tempo == 83,
                "ignore stale bounds without discarding other preferences")
            m.shutdown()
        }
        var missing = original
        missing["lesson"] = UUID().uuidString
        try JSONSerialization.data(withJSONObject: missing).write(to: settings)
        let fallback = practiceStudio(root)
        check(
            fallback.loopBar == nil && fallback.throughBar == nil && fallback.isScoreAvailable,
            "a missing score cannot transfer its passage to another score")
        var score = Lesson(title: "Rest", caption: "", tempo: 65, targets: [], referenceID: UUID().uuidString)
        score.barCount = 2
        score.engraved = [
            StaffNote(beat: 0, key: Target(62, 0), hand: .right),
            StaffNote(beat: 4, key: Target(53, 0), hand: .left),
        ]
        try fallback.storeScore(score, source: nil)
        fallback.changeHands(.left)
        fallback.selectRange(1)
        fallback.shutdown()
        let silent = practiceStudio(root)
        check(
            silent.lesson.id == score.id && silent.hands == .left && silent.loopBar == nil
                && silent.throughBar == nil && silent.isScoreAvailable && !silent.mic.armed,
            "preserve the preferred hand but drop a now-silent selection")
        silent.shutdown()
    }

    @MainActor private static func checkPassEndings(_ root: URL) async throws {
        let m = practiceStudio(root)
        defer { m.shutdown() }
        var score = Lesson(title: "Grace", caption: "", tempo: 90, targets: [], referenceID: UUID().uuidString)
        score.barCount = 2
        let principal = StaffNote(beat: 0, key: Target(60, 0), hand: .right)
        let after = GraceNote(pitch: 64, slash: true, after: true)
        score.engraved = [
            principal,
            StaffNote(beat: 1, key: Target(62, 0), hand: .right, symbols: NoteSymbols(graces: [after])),
            StaffNote(beat: 4, key: Target(65, 0), hand: .right),
        ]
        try m.storeScore(score, source: nil)
        m.selectRange(1)
        m.armPractice()
        let t = m.now
        func key(_ p: Int, _ time: Double, held: Double = 0.1) {
            m.keyDown(p, at: t + time)
            m.keyUp(p, at: t + time + held)
        }
        key(60, 0)
        key(62, 0.5, held: 0.8)
        key(64, 1.32)
        key(60, 1.44)
        check(
            m.saved.count == 1 && m.saved[0].hits.last?.grace == true && m.saved[0].hits.count == 3
                && m.hits.map(\.pitch) == [60] && m.live, "a late after-grace belongs to the previous pass")
        key(62, 1.94)
        m.finish()
        try await Task.sleep(nanoseconds: 250_000_000)
        check(
            m.mode == .review && !m.practiceArmed && m.panel == nil && m.saved.count == 2,
            "manual finish takes precedence over a delayed restart")
        m.selectRange(nil)
        m.armPractice()
        key(60, 3)
        key(62, 3.5)
        key(65, 5)
        try await Task.sleep(nanoseconds: 250_000_000)
        check(
            m.mode == .review && !m.practiceArmed && m.panel == nil && m.saved.count == 3,
            "whole score returns to free play with the report available on request")
        m.selectRange(1)
        let pipe = SilentInput()
        m.micSource = pipe
        m.open(.microphone)
        m.requestListening()
        pipe.ready()
        m.practiceWithMicrophone(hand: .right)
        let start = m.now
        pipe.key(60, at: start)
        pipe.key(62, at: start + 0.5)
        try await Task.sleep(nanoseconds: 250_000_000)
        check(
            !m.mic.enabled && pipe.send == nil && m.panel == nil && m.saved.count == 4
                && m.saved.first?.hits.first?.acoustic == true, "microphone ends after a single selected take")
        m.choose(1)
        m.changeHands(.both)
        m.selectRange(2)
        m.continuous = true
        m.armPractice()
        for step in m.steps[m.targetStart..<m.targetEnd] {
            for n in step.keys where step.beat != 7 || n.hand == .right { key(n.pitch, step.beat + 3) }
        }
        try await Task.sleep(nanoseconds: 1_600_000_000)
        check(
            m.previousPass?.omissions?.map(\.hand) == [.left] && m.saved.count == 5 && m.nowBar == 2,
            "a released incomplete last chord records one omission and returns to the start")
    }
}
