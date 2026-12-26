import Foundation

extension TestHarness {
    @MainActor private static func practiceStudio(_ root: URL) -> Studio {
        let m = Studio()
        m.audio.disabled = true
        m.startSession(dataAt: root, hardware: false)
        return m
    }

    @MainActor static func checkDailyPractice(_ root: URL) async throws {
        let m = practiceStudio(root)
        m.changeHands(.right)
        m.selectRange(8, 9)
        m.setPracticeTempo(83)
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
            m.mode == .ready && m.panel == nil && m.cursor == m.targetStart && m.nowBar == 8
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
                && reopened.saved.count == 3 && !reopened.mic.enabled && reopened.previousPass == nil,
            "reopen at the beginning of the selected hand and passage, with three persisted takes")
        reopened.selectRange(nil)
        reopened.shutdown()
        let whole = practiceStudio(root)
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

    @MainActor private static func checkReviewFocus(_ root: URL) {
        let m = practiceStudio(root)
        defer { m.shutdown() }
        m.changeHands(.both)
        m.selectRange(8, 9)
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
            m.mode == .review && m.panel == .report && m.saved.count == 2,
            "manual finish takes precedence over a delayed restart")
        m.selectRange(nil)
        key(60, 3)
        key(62, 3.5)
        key(65, 5)
        try await Task.sleep(nanoseconds: 250_000_000)
        check(m.mode == .review && m.panel == .report && m.saved.count == 3, "whole score opens report")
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
            !m.mic.enabled && pipe.send == nil && m.panel == .report && m.saved.count == 4
                && m.saved.first?.hits.first?.acoustic == true, "microphone ends after a single selected take")
        m.choose(1)
        m.changeHands(.both)
        m.selectRange(2)
        m.continuous = true
        for step in m.steps[m.targetStart..<m.targetEnd] {
            for n in step.keys where step.beat != 7 || n.hand == .right { key(n.pitch, step.beat + 3) }
        }
        try await Task.sleep(nanoseconds: 1_600_000_000)
        check(
            m.previousPass?.omissions?.map(\.hand) == [.left] && m.saved.count == 5 && m.nowBar == 2,
            "a released incomplete last chord records one omission and returns to the start")
    }
}
