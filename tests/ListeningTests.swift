import AVFoundation
import Foundation

@MainActor final class SilentInput: MicSource {
    var requested = 0
    var closed = 0
    var send: (@MainActor (MicEvent) -> Void)?
    func start(_ callback: @escaping @MainActor (MicEvent) -> Void) {
        requested += 1
        send = callback
    }
    func stop() {
        closed += 1
        send = nil
    }
    func ready() {
        send?(.opened("Test"))
        send?(.sound(ListeningFrame(measuringRoom: false)))
    }
    func key(_ p: Int, at t: Double, held: Double = 0.12) {
        send?(
            .sound(
                ListeningFrame(
                    measuringRoom: false, pitch: p,
                    events: [HeardKey(pitch: p, down: true, time: t)])))
        send?(
            .sound(
                ListeningFrame(
                    measuringRoom: false,
                    events: [HeardKey(pitch: p, down: false, time: t + held)])))
    }
}

extension TestHarness {
    @MainActor static func checkListening(_ root: URL) throws {
        var mixed = Lesson(title: "Two voices", caption: "", tempo: 80, targets: [])
        mixed.barCount = 6
        func key(_ beat: Double, _ pitch: Int, _ length: Double = 1) -> StaffNote {
            StaffNote(beat: beat, key: Target(pitch, 0, length), hand: .right)
        }
        mixed.engraved = [
            key(0, 60), key(0, 64), key(4, 62), key(8, 65), key(9, 67), key(12, 70, 2), key(13, 72), key(16, 101),
            key(20, 64),
        ]
        check(
            ListeningPassage.find(mixed, hand: .right, within: 1...6)?.bars == 2...3, "best complete single-note span"
        )
        check(ListeningPassage.find(mixed, hand: .right, within: 1...1) == nil, "chord cannot be heard as one note")
        check(
            ListeningPassage.find(mixed, hand: .right, within: 4...5) == nil,
            "overlap and out-of-range do not qualify")
        check(
            ListeningPassage.find(mixed, hand: .right, within: 4...6)?.bars == 6...6,
            "restrict suggestions to selected bars")
        check(
            ListeningPassage.find(mixed, hand: .right, within: 2...3)?.bars == 2...3,
            "do not narrow a valid selection")
        check(ListeningPassage.find(mixed, hand: .left, within: 1...6) == nil, "silent hand not suggested")
        let m = Studio()
        m.audio.disabled = true
        let pipe = SilentInput()
        m.micSource = pipe
        m.startSession(dataAt: root, hardware: false)
        m.requestListening()
        check(!m.mic.enabled && pipe.requested == 0, "no microphone on startup")
        m.open(.microphone)
        check(!m.mic.enabled && pipe.requested == 0, "no microphone on open")
        m.requestListening()
        m.requestListening()
        check(pipe.requested == 1 && m.mic.phase == .requesting, "explicit single request")
        let old = pipe.send
        m.panel = nil
        old?(.opened("old"))
        check(pipe.closed == 1 && !m.mic.enabled, "cancelled prompt has no effect")
        m.open(.microphone)
        m.requestListening()
        m.micInForeground = { false }
        pipe.ready()
        check(pipe.send == nil && !m.mic.enabled, "returning from permission prompt in background")
        m.micInForeground = { true }
        m.requestListening()
        pipe.ready()
        m.lostMicFocus()
        check(pipe.send == nil && !m.mic.enabled, "switching windows during trial")
        m.requestListening()
        pipe.send?(.denied)
        check(m.mic.phase == .denied && !m.mic.enabled, "denial does not enable capture")
        m.requestListening()
        pipe.send?(.unavailable("missing"))
        check(m.mic.phase == .failed("missing") && pipe.send == nil, "unavailable input")
        m.requestListening()
        pipe.send?(.opened("Input"))
        check(m.mic.phase == .measuring, "warmup")
        m.practiceWithMicrophone()
        check(!m.mic.armed, "do not play before calibration")
        pipe.send?(.sound(ListeningFrame(measuringRoom: false)))
        let beforeMeasurement = pipe.send
        m.measureRoomAgain()
        beforeMeasurement?(.unavailable("old input"))
        check(m.mic.phase == .requesting, "recalibration invalidates old callbacks")
        pipe.ready()
        pipe.key(60, at: m.now)
        check(m.mic.lastKey == 60 && m.mic.count == 1 && m.saved.isEmpty && !m.live, "no trial in history")
        m.imported = [mixed]
        m.choose(m.library.count - 1)
        m.open(.microphone)
        m.requestListening()
        pipe.ready()
        m.practiceWithMicrophone(hand: .right)
        check(
            m.mic.armed && m.startBar == 2 && m.endBar == 3 && m.steps.count > m.targetEnd,
            "named passage chosen without editing score")
        m.endListening()
        m.choose(0)
        check(!m.mic.enabled, "switch lesson releases input")
        m.navigate(.score)
        m.open(.microphone)
        m.requestListening()
        pipe.ready()
        check(m.singleNotePassages().map(\.hand) == [.left, .right], "one-hand alternatives")
        m.practiceWithMicrophone(hand: .both)
        check(!m.mic.armed && m.panel == .microphone, "cannot score chords as single notes")
        m.playOther = true
        m.practiceWithMicrophone(hand: .right)
        check(m.mic.armed && m.panel == nil && !m.live && m.hands == .right, "arm selected hand")
        let start = m.now
        pipe.key(70, at: start - 1)
        m.keyDown(38)
        check(m.hits.isEmpty && !m.live && m.freeKeys.isEmpty, "no late test buffers or mixed input")
        pipe.key(60, at: start)
        pipe.key(62, at: start + 0.5)
        check(m.live && m.cursor == 2 && m.hits.count == 2 && m.held.isEmpty, "microphone moves score")
        check(
            m.hits.allSatisfy { $0.acoustic == true && $0.velocity == nil && $0.channel == nil },
            "never invent MIDI data")
        let pending = pipe.send
        m.finish()
        check(
            !m.mic.enabled && pipe.send == nil && m.saved.count == 1 && m.saved[0].name.contains("麦克风"),
            "finish stops microphone")
        pending?(.opened("stale"))
        check(!m.mic.enabled && !m.live && !m.practiceArmed && m.panel == nil, "stale callback cannot resume")
        m.open(.microphone)
        m.requestListening()
        pipe.ready()
        m.practiceWithMicrophone()
        for i in 0..<7 { pipe.key(60, at: start + 1 + 0.60 * Double(i)) }
        check(m.bpm == 100 && m.page == .pulse && m.hits.count == 7, "tempo follows sample times")
        check(abs(m.hits[4].duration - 0.12) < 0.001 && abs(m.hits[4].time - 2.4) < 0.001, "acoustic sample time")
        pipe.send?(.unavailable("Interruption"))
        check(!m.live && !m.mic.enabled && m.saved.count == 2, "interruption saves partial take and stops")
        m.open(.microphone)
        m.requestListening()
        pipe.ready()
        m.practiceWithMicrophone()
        m.navigate(.score)
        check(!m.mic.enabled, "leaving armed practice stops input")
        m.open(.microphone)
        m.requestListening()
        pipe.ready()
        m.practiceWithMicrophone(hand: .right)
        m.replay(demo: true)
        check(!m.mic.enabled && m.playing, "no simultaneous guide and microphone")
        m.stopReplay()
        m.open(.microphone)
        m.requestListening()
        pipe.ready()
        m.shutdown()
        check(!m.mic.enabled && pipe.requested == pipe.closed, "all captures stopped")
        let reopened = Studio()
        reopened.audio.disabled = true
        reopened.micSource = pipe
        reopened.startSession(dataAt: root, hardware: false)
        check(
            !reopened.mic.enabled && reopened.saved.count == 2
                && reopened.saved.allSatisfy { $0.hits.first?.acoustic == true },
            "reopen without automatic microphone")
        let dir = root.appendingPathComponent("Practice")
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        check(
            files.count == 2 && files.allSatisfy { $0.pathExtension == "json" },
            "practice data contains only event files")
        reopened.shutdown()
        print("PASS microphone opt-in, single-note scoring, trial isolation, timing, lost input, privacy and reopen")
    }
}
