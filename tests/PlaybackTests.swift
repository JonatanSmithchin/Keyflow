import Foundation

extension TestHarness {
    @MainActor static func checkPlayback() {
        let notes: [Hit] = [
            Hit(pitch: 48, time: 0, duration: 3.75, beat: 0),
            Hit(pitch: 60, time: 0, duration: 0.5, beat: 0),
            Hit(pitch: 64, time: 0, duration: 1.25, beat: 0),
            Hit(pitch: 69, time: 1, duration: 0.045, beat: 1, grace: true),
            Hit(pitch: 60, time: 1.05, duration: 0.45, beat: 1),
            Hit(pitch: 72, time: 2, duration: 0.20, beat: 2),
            Hit(pitch: 67, time: 4, duration: 0.55, beat: 4),
        ]
        let cc: [Pedal] = [
            .init(time: 0.25, down: true), .init(time: 2, down: false), .init(time: 2, down: true),
            .init(time: 3, down: false),
        ]
        let timeline = PlaybackIndex(notes, cc, until: 5)
        func frame(_ at: Double, _ pressed: Set<Int>, _ ringing: Set<Int>, _ pedal: Bool) {
            let f = timeline.frame(at: at)
            check(Set(f.held.map(\.pitch)) == pressed && f.held.count == pressed.count, "keys @ \(at)")
            check(Set(f.sustained.map(\.pitch)) == ringing && f.sustained.count == ringing.count, "tails @ \(at)")
            check(f.down == pedal, "pedal @ \(at)")
            check(f.attack == notes.filter { $0.time <= at }.count, "next attack @ \(at)")
        }
        frame(0, [48, 60, 64], [], false)
        frame(0.25, [48, 60, 64], [], true)
        frame(0.5, [48, 64], [60], true)
        frame(1.03, [48, 64, 69], [60], true)
        frame(1.05, [48, 60, 64], [69], true)
        frame(1.5, [48], [60, 64, 69], true)
        frame(2, [48, 72], [], true)
        frame(2.7, [48], [72], true)
        frame(3, [48], [], false)
        frame(3.75, [], [], false)
        frame(4, [67], [], false)
        frame(5, [], [], false)
        let third = 1.0 / 3
        let computed = (8 + third) - 8
        let seam = PlaybackIndex(
            [
                .init(pitch: 53, time: 0, duration: computed, beat: 0),
                .init(pitch: 55, time: computed, duration: third, beat: third),
            ], [], until: 1)
        check(seam.frame(at: third).held.map(\.pitch) == [55], "same boundary regardless of bar offset")
        check(
            seam.frame(at: third - 0.000001).held.map(\.pitch) == [53],
            "one microsecond earlier still belongs to first key")

        let m = Studio()
        m.audio.disabled = true
        m.navigate(.score)
        var score = Lesson(title: "Seek test", caption: "", tempo: 60, targets: [])
        score.referenceID = UUID().uuidString
        score.barCount = 5
        score.shortBars = [.init(bar: 1, beats: 1, pickup: true), .init(bar: 3, beats: 2, pickup: false)]
        score.engraved = [
            StaffNote(beat: 3, key: Target(48, 0, 1), hand: .left),
            StaffNote(beat: 3, key: Target(60, 0, 1), hand: .right),
            StaffNote(beat: 4, key: Target(48, 0, 3), hand: .left),
            StaffNote(beat: 5, key: Target(62, 0, 0.5), hand: .right),
            StaffNote(beat: 9, key: Target(67, 0, 1), hand: .right),
            StaffNote(beat: 12, key: Target(52, 0, 2), hand: .left),
            StaffNote(beat: 16, key: Target(64, 0, 1), hand: .right),
        ]
        score.engraved![3].changeSymbols { $0.graces.append(.init(pitch: 61, slash: true)) }
        score.pedalSigns = [.init(beat: 4, kind: .start, line: true), .init(beat: 8, kind: .stop, line: true)]
        m.imported = [score]
        m.choose(Lesson.library.count)
        m.manualTop = 1
        m.cursor = 2
        m.replay(demo: true)
        check(m.clock != nil && m.motion == .running && !m.paused, "start running clock")
        check(m.until == 15 && m.barTimes == [0, 1, 5, 7, 11], "partial bars are timed by heard length")
        check(m.progress == 0 && m.lit == [48, 60] && m.nowBar == 1 && m.playBeat == 3, "pickup in sync")
        m.dragPlayback(to: 2.03)
        check(m.clock == nil && m.motion == .seeking(resume: true), "drag suspends timer")
        check(m.lit == [48, 61] && m.pedalDown && m.displayHit?.grace == true, "inside grace")
        m.dragPlayback(to: 2.3)
        check(m.lit == [48, 62] && m.displayHit?.grace != true, "principal after grace")
        m.dragPlayback(to: 4.7)
        check(m.lit.isEmpty && m.pedalDown, "pedal tails are not pressed keys")
        m.tick()
        m.advancePlayback(to: 9)
        check(m.progress == 4.7, "queued wakeup ignored while pointer held")
        m.dragPlayback(to: 5.1)
        check(m.lit.isEmpty && !m.pedalDown && m.nowBar == 3, "leading printed rest in short bar")
        m.finishPlaybackDrag()
        check(m.progress == 5.1 && m.clock != nil && !m.paused, "release keeps playing")
        m.togglePause()
        check(m.paused && m.clock == nil, "pause")
        m.seek(to: 7.45)
        check(m.paused && m.progress == 7.45 && m.lit == [52] && m.nowBar == 4, "silent seek stays paused")
        m.skipPlayback(-1)
        check(m.progress == 5 && m.nowBar == 3, "bar back across short ending")
        m.skipPlayback(1)
        check(m.progress == 7 && m.nowBar == 4, "bar forward across short ending")
        m.seek(to: .infinity)
        m.seek(to: .nan)
        check(m.progress == 7, "nonfinite input ignored")
        m.seek(to: -100)
        check(m.progress == 0 && m.pedalIndex == 0 && m.lit == [48, 60], "rewind to zero")
        m.seek(to: 100)
        check(m.paused && m.progress == m.until && m.lit.isEmpty && m.nowBar == 5, "right edge")
        m.primary()
        check(m.progress == 0 && m.clock != nil && m.lit == [48, 60], "space replays from the end")
        m.seek(to: m.until)
        check(m.paused && m.clock == nil && m.playing, "drag to the end remains available")
        m.seek(to: 1)
        m.togglePause()
        check(m.progress == 1 && m.pedalDown && m.lit == [48], "resume mid pedal")
        m.advancePlayback(to: 6.03)
        check(m.nowBar == 3 && m.lit == [67] && m.currentPlaybackIndex == 6, "a stalled clock skips stale notes")
        m.stopReplay()
        check(m.mode == .ready && m.cursor == 2 && m.manualTop == 1, "restore practice position")
        check(m.clock == nil && m.lit.isEmpty && !m.pedalDown && m.activeNotes.isEmpty, "no ghost keys")
        m.selectRange(2, 3)
        m.repeatDemo = true
        m.replay(demo: true)
        check(m.until == 6 && m.barTimes == [0, 4] && m.startBar == 2, "excerpt origin")
        m.seek(to: 5.25)
        check(m.lit == [67] && m.nowBar == 3 && m.cursor == m.stepIndex(at: 9), "excerpt time and actual bar")
        m.advancePlayback(to: 6)
        check(m.mode == .demo && m.progress == 0 && m.lit == [48] && m.pedalDown, "loop from range start")
        m.repeatDemo = false
        m.advancePlayback(to: 6)
        check(!m.playing && m.clock == nil && !m.pedalDown, "natural completion")

        m.style = .staff
        m.measuresPerRow = 2
        m.toggleRowDemo(0)
        check(m.until == 5 && m.lit == [48, 60] && m.barTimes == [0, 1], "one row keeps the pickup")
        m.seek(to: 2.03)
        check(m.pedalDown && m.lit == [48, 61], "row demo retains grace notes and pedal timing")
        m.toggleRowDemo(1)
        check(
            m.until == 6 && !m.pedalDown && m.lit.isEmpty && m.nowBar == 3,
            "clean pedal and opening rest after switching rows")
        m.stopReplay()
        m.changeHands(.left)
        m.toggleRowDemo(2)
        check(!m.playing && m.banner != nil && m.startBar == 2, "entirely resting hand leaves practice untouched")
        m.playOther = true
        m.toggleRowDemo(2)
        check(m.lit == [64] && m.nowBar == 5, "row demonstration respects the accompaniment switch")
        m.stopReplay()
        m.playOther = false
        m.changeHands(.both)
        m.navigate(.pulse)
        m.mode = .review
        m.hits = notes
        m.pedals = cc
        m.selectedID = notes.last?.id
        m.pageOffset = 4
        let ids = m.hits.map(\.id)
        m.replay(back: true)
        m.seek(to: 2.7)
        check(m.mode == .playback && m.lit == [48] && m.pedalDown, "play a take with CC64")
        m.seek(to: 1.03)
        check(m.displayHit?.pitch == 69 && m.lit == [48, 64, 69], "replay rewind")
        m.togglePause()
        m.seek(to: 2)
        check(m.pedalIndex == 3 && m.pedalDown && m.lit == [48, 72], "same-time pedal reset")
        m.skipPlayback(1)
        check(m.paused && m.progress == 2.5, "short replay half-second nudge")
        m.stopReplay()
        check(m.mode == .review && m.panel == .report && m.hits.map(\.id) == ids, "review and stored take intact")
        check(m.pageOffset == 4 && m.selectedID == notes.last?.id, "return to selected note")
        m.panel = nil
        m.replay()
        m.dragPlayback(to: 0.52)
        check(m.pedalDown, "recorded sustain at takeover")
        m.inputEvent(KeyMessage(kind: .down, number: 63, value: 82, channel: 1, time: m.now))
        m.finishPlaybackDrag()
        check(
            !m.live && !m.playing && m.hits.map(\.id) == ids && m.freeKeys == [63] && m.lit.isEmpty,
            "unarmed input takes over drag without overwriting the take")
        m.inputEvent(KeyMessage(kind: .up, number: 63, value: 0, channel: 1, time: m.now))
        check(m.freeKeys.isEmpty && !m.pedalDown && m.saved.isEmpty, "free MIDI never inherits recorded sustain")
        m.panel = .importing
        let f = m.intake
        f.startEdit(score)
        f.jump(2)
        let pick = f.pick
        f.listen(m)
        check(f.listening && f.review.playing && f.review.replayAudio === m.audio, "single audio route")
        check(f.review.until == 4 && f.review.nowBar == 2 && f.review.pedalDown, "single measure clock")
        f.review.seek(to: 1.04)
        check(f.review.lit == [48, 61] && f.pick == pick, "review follows grace without editing")
        f.review.togglePause()
        f.review.seek(to: 2.2)
        check(f.review.paused && f.review.lit == [48] && f.review.clock == nil, "paused bar")
        f.review.togglePause()
        f.review.advancePlayback(to: 4)
        check(!f.listening && !f.review.playing && f.pick == pick, "end preview restores selection")
        f.listen(m)
        f.review.dragPlayback(to: 3)
        m.panel = nil
        f.review.finishPlaybackDrag()
        check(
            !f.listening && !f.review.playing && f.review.clock == nil && f.review.borrowedOutput == nil,
            "dismiss mid drag")
        print("PASS replay drag, pause/resume, bar navigation, performance, pedal, range and proofreading")
    }
}
