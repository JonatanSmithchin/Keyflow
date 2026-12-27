import Combine
import Foundation

enum HarmonyInput { case midi, keyboard, pointer }

@MainActor extension Studio {
    private func locallyHeld(_ pitch: Int) -> Bool {
        harmonyTouches.contains { source, keys in
            (source != .midi || monitoring) && keys.contains(pitch)
        }
    }

    // A late release can belong to a different device or an earlier example.
    // Only the last owner of a pitch releases its sound.
    func playHarmonyKey(_ pitch: Int, from source: HarmonyInput, velocity: Int = 85) {
        guard harmonyActive, !harmonyReading, canStudyHarmony, (0...127).contains(pitch) else { return }
        let sounding = locallyHeld(pitch)
        guard harmonyTouches[source, default: []].insert(pitch).inserted else { return }
        if harmonyPlayer.index != nil || harmonyPlayer.error != nil { harmonyPlayer.stop() }
        testKeys.insert(pitch)
        if !sounding && locallyHeld(pitch) && !routePaused {
            audio.note(pitch - audio.shift, velocity: UInt8(cap(velocity, 1, 127)))
            audioProblem = audio.lastError
        }
    }

    func releaseHarmonyKey(_ pitch: Int, from source: HarmonyInput) {
        let sounding = locallyHeld(pitch)
        guard harmonyTouches[source]?.remove(pitch) != nil else { return }
        if harmonyTouches[source]?.isEmpty == true { harmonyTouches[source] = nil }
        if !harmonyTouches.values.contains(where: { $0.contains(pitch) }) { testKeys.remove(pitch) }
        if sounding && !locallyHeld(pitch) { audio.release(pitch - audio.shift) }
    }

    func clearHarmonyInput() {
        harmonyPlayer.stop()
        harmonyTouches.removeAll()
        testKeys.removeAll()
        audio.silence()
        pedalDown = false
    }
}

/// A short, local audition. Never enter the practice or score playback transport.
@MainActor final class HarmonyPlayer: ObservableObject {
    @Published private(set) var current: HarmonyFrame?
    var index: Int? { current?.index }
    var atPairTarget: Bool { frames.count == 2 && position == 1 }
    @Published private(set) var paused = false
    @Published private(set) var error: String?

    private weak var studio: Studio?
    private var frames: [HarmonyFrame] = []
    private var position = 0
    private var sounding = Set<Int>()
    private var wake: Task<Void, Never>?
    private let clock = ContinuousClock()
    private var deadline = ContinuousClock().now
    private var remaining = Duration.zero

    func play(_ frames: [HarmonyFrame], on m: Studio) {
        stop()
        guard !frames.isEmpty,
            frames.allSatisfy({ frame in
                (0..<4).contains(frame.index) && !frame.pitches.isEmpty
                    && frame.pitches.allSatisfy { (0...127).contains($0) }
            })
        else { return }
        if m.harmonyActive && !m.testKeys.isEmpty { m.clearHarmonyInput() }
        studio = m
        self.frames = frames
        position = 0
        sound(for: frameDuration)
    }

    func togglePause() {
        guard index != nil else { return }
        if paused {
            sound(for: remaining)
        } else {
            remaining = max(.zero, clock.now.duration(to: deadline))
            silence()
            paused = true
        }
    }

    func stop() {
        silence()
        studio = nil
        frames.removeAll()
        current = nil
        paused = false
        error = nil
    }

    private func silence() {
        wake?.cancel()
        wake = nil
        if !sounding.isEmpty, let m = studio, !m.live, !m.playing, !m.audio.disabled {
            m.audio.silence()
        }
        sounding.removeAll()
    }

    private var frameDuration: Duration {
        frames.indices.contains(position) && frames[position].runOffset != nil ? .milliseconds(560) : .seconds(1)
    }

    private func sound(for duration: Duration) {
        guard frames.indices.contains(position), let m = studio, m.harmonyActive, !m.closing,
            !m.live, !m.playing
        else { return stop() }
        if m.routePaused || m.volume <= 0 {
            stop()
            error = m.routePaused ? "请先确认 Mac 输出设备。" : "键间音量为零，请在声音设置中调整。"
            return
        }

        let frame = frames[position]
        let next = Set(frame.pitches)
        if !m.audio.disabled {
            // Hold shared keys only for a pair. In a complete comparison all
            // unchanged chords must have identical attacks in both versions.
            let held = frames.count == 2 && sounding != next ? sounding.intersection(next) : []
            // PianoSound adds its own transpose to both note-on and note-off.
            if sounding.isEmpty { m.audio.pedal(false) }
            for p in sounding.subtracting(held) { m.audio.release(p - m.audio.shift) }
            for p in next.subtracting(held).sorted() {
                m.audio.note(p - m.audio.shift, velocity: 72)
            }
            sounding = next
            if let message = m.audio.lastError {
                stop()
                error = message
                return
            }
        }
        paused = false
        current = frame
        deadline = clock.now.advanced(by: duration)
        wake = Task { [weak self, deadline] in
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            // A replacement can cancel this task after the sleep has finished
            // but before it gets the main actor back.
            guard !Task.isCancelled, let self else { return }
            self.position += 1
            self.sound(for: self.frameDuration)
        }
    }
}
