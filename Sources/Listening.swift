import Foundation

struct ListeningState {
    enum Phase: Equatable {
        case off, requesting, measuring, ready, denied
        case failed(String)
    }
    var phase: Phase = .off
    var token = UUID()
    var device = ""
    var level = -100.0
    var threshold = -60.0
    var lastKey: Int?
    var currentKey: Int?
    var count = 0
    var cents = 0
    var armedAt: Double?
    var armed: Bool { armedAt != nil }
    var enabled: Bool { phase == .requesting || phase == .measuring || phase == .ready }
}

/// The microphone is an opt-in, foreground, one-take input. Closing the
/// check sheet cancels capture unless the user chose a practice destination.
@MainActor extension Studio {
    func lostMicFocus() {
        // The first system permission prompt may momentarily take focus.
        // On return the source rechecks that this window is still active.
        if mic.phase != .requesting { endListening() }
    }
    func requestListening() {
        guard !closing, panel == .microphone, connected == nil, !mic.enabled else { return }
        audio.silence()
        mic = ListeningState(phase: .requesting)
        let token = mic.token
        micSource.start { [weak self] event in
            guard let self, !self.closing, self.mic.token == token, self.mic.enabled else { return }
            self.handleMic(event)
        }
    }
    func measureRoomAgain() {
        guard mic.phase == .ready, !mic.armed, panel == .microphone else { return }
        endListening()
        requestListening()
    }
    private func handleMic(_ event: MicEvent) {
        switch event {
        case .opened(let name):
            guard micInForeground() else {
                endListening()
                return
            }
            mic.device = name
            mic.phase = .measuring
        case .denied:
            closeMicrophone()
            mic.phase = .denied
        case .unavailable(let reason):
            let inPractice = mic.armed
            endListening()
            if inPractice { show(reason) } else { mic.phase = .failed(reason) }
        case .sound(let frame):
            guard mic.phase == .measuring || mic.phase == .ready else { return }
            if frame.measuringRoom && mic.armed {
                endListening()
                show("声音输入已变化，请重新开启麦克风。")
                return
            }
            if !mic.armed {
                var state = mic
                state.phase = frame.measuringRoom ? .measuring : .ready
                state.level = frame.levelDB
                state.threshold = frame.gateDB
                state.currentKey = frame.pitch
                state.cents = frame.cents
                for key in frame.events where key.down {
                    state.count += 1
                    state.lastKey = key.pitch
                }
                mic = state
                return
            }
            guard let start = mic.armedAt, panel == nil, !playing, page != .history else { return }
            for key in frame.events where key.time >= start && (36...96).contains(key.pitch) {
                guard mic.armed else { break }
                if key.down {
                    if let old = mic.currentKey { keyUp(old, at: key.time) }
                    mic.currentKey = key.pitch
                    keyDown(key.pitch, at: key.time, acoustic: true)
                } else if key.pitch == mic.currentKey {
                    keyUp(key.pitch, at: key.time)
                    mic.currentKey = nil
                }
            }
        }
    }
    func singleNotePassages() -> [ListeningPassage] {
        guard page == .score, startBar <= endBar else { return [] }
        return allowedHands.compactMap { ListeningPassage.find(lesson, hand: $0, within: startBar...endBar) }
    }
    func practiceWithMicrophone(hand: Hand? = nil) {
        guard panel == .microphone, mic.phase == .ready, connected == nil else { return }
        if let hand {
            guard let selected = singleNotePassages().first(where: { $0.hand == hand }) else { return }
            if selected.bars != startBar...endBar {
                loopBar = selected.bars.lowerBound
                throughBar = selected.bars.upperBound
            }
            hands = hand
        } else {
            page = .pulse
        }
        mic.currentKey = nil
        mic.armedAt = now
        banner = nil
        focus = false
        reset()
    }
    func closeMicrophone() {
        guard mic.enabled else { return }
        mic = ListeningState()
        micSource.stop()
    }
    func endListening() {
        guard mic.enabled else { return }
        let performing = mic.armed && live
        closeMicrophone()
        if performing { finish(report: false) }
    }
}
