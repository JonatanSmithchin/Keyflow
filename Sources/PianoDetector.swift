import Accelerate
import Foundation

/// One pitch at a time. The analysis queue owns the detector and all of its PCM.
/// Times refer to the source samples, not to delivery on the main actor.
struct HeardKey: Equatable, Sendable {
    let pitch: Int
    let down: Bool
    let time: Double
}

struct ListeningFrame: Sendable {
    var levelDB = -100.0
    var gateDB = -52.0
    var measuringRoom = true
    var pitch: Int?
    var cents = 0
    var events = [HeardKey]()
}

final class PianoDetector {
    private let rate: Double
    private let factor: Int
    private let hop: Int
    private let span: Int
    private let lowLag: Int
    private let highLag: Int
    private var samples: [Float]
    private var previous = Float.zero
    private var highPassed = Float.zero
    private var sum = Float.zero
    private var phase = 0
    private var offset = 0
    private var powers: [Double]
    private var curve: [Float]
    private var baseline = [Double]()
    private var recent = [Double]()
    private var residuals = [Double]()
    private var impulsePeak = -100.0
    private var texture = [Double]()
    private var transient = false
    private var attack = -Double.infinity
    private var active: Int?
    private var started = -Double.infinity
    private var activePeak = -100.0
    private var candidate: Int?
    private var candidateCount = 0
    private var unvoicedCount = 0
    private var quietCount = 0
    private var lastEnd: Double?
    private var frame = ListeningFrame()
    private let gateBias: Double
    private var priorFloor = -100.0
    init(sampleRate: Double, gateBias: Double = 0) {
        rate = sampleRate
        self.gateBias = gateBias
        factor = max(1, Int((sampleRate / 22050).rounded()))
        let analysisRate = sampleRate / Double(factor)
        hop = max(1, Int((analysisRate * 0.008).rounded()))
        span = hop * 7
        lowLag = max(2, Int(analysisRate / 2240))
        highLag = min(span / 2 - 2, Int(analysisRate / 61))
        samples = Array(repeating: 0, count: span)
        powers = Array(repeating: 0, count: span + 1)
        curve = Array(repeating: 0, count: highLag + 2)
    }
    func push(_ pcm: [Float], at start: Double) -> ListeningFrame {
        frame.events.removeAll(keepingCapacity: true)
        if let end = lastEnd, abs(start - end) > 0.10 {
            release(at: end)
            samples = Array(repeating: 0, count: span)
            phase = 0
            offset = 0
            previous = 0
            highPassed = 0
            sum = 0
            recent.removeAll()
            texture.removeAll()
            attack = -.infinity
        }
        lastEnd = start + Double(pcm.count) / rate
        for (index, raw) in pcm.enumerated() {
            let x = raw.isFinite ? min(1, max(-1, raw)) : 0
            sum += x
            phase += 1
            guard phase == factor else { continue }
            let value = sum / Float(factor)
            phase = 0
            sum = 0
            highPassed = 0.991 * highPassed + value - previous
            previous = value
            samples[span - hop + offset] = highPassed
            offset += 1
            if offset == hop {
                analyse(at: start + Double(index + 1) / rate)
                samples.withUnsafeMutableBufferPointer { buffer in
                    if let p = buffer.baseAddress { memmove(p, p + hop, (span - hop) * MemoryLayout<Float>.size) }
                }
                offset = 0
            }
        }
        return frame
    }
    private func release(at t: Double) {
        if let note = active {
            frame.events.append(HeardKey(pitch: note, down: false, time: max(t, started + 0.008)))
        }
        active = nil
        residuals.removeAll(keepingCapacity: true)
        frame.pitch = nil
        candidate = nil
        candidateCount = 0
        quietCount = 0
        unvoicedCount = 0
        activePeak = -100
    }
    private func analyse(at time: Double) {
        var energy = 0.0
        var upperEnergy = 0.0
        for i in (span - hop)..<span {
            let edge = samples[i] - 2 * samples[i - 1] + samples[i - 2]
            upperEnergy += Double(edge * edge)
            energy += Double(samples[i] * samples[i])
        }
        let upper = 10 * log10(max(1e-11, upperEnergy / Double(hop)))
        let rms = 10 * log10(max(1e-10, energy / Double(hop)))
        frame.levelDB = rms
        if frame.measuringRoom {
            baseline.append(rms)
            if baseline.count == 48 {
                let floor = baseline.sorted()[32]
                frame.gateDB = min(-24, max(-67, min(-34, max(-60, floor + 12)) + gateBias))
                frame.measuringRoom = false
            }
            return
        }
        let prior = recent.isEmpty ? -100 : recent.suffix(4).reduce(0, +) / Double(min(4, recent.count))
        let peak = recent.suffix(4).max() ?? -100
        let upperBase = texture.isEmpty ? -110 : texture.suffix(3).reduce(0, +) / Double(min(3, texture.count))
        let short = recent.isEmpty ? -100 : recent.suffix(2).reduce(0, +) / Double(min(2, recent.count))
        texture.append(upper)
        if texture.count > 8 { texture.removeFirst() }
        recent.append(rms)
        if recent.count > 24 { recent.removeFirst() }
        let energyDB = recent.suffix(3).max() ?? rms
        let likelyAttack = rms > frame.gateDB && rms > prior + 6 && rms > peak + 3.5
        // Hammer attacks briefly add broadband energy even if the preceding
        // fundamental is still ringing. A simple gate misses soft repetitions.
        let edgeAttack = upper > upperBase + 5.2 && rms >= frame.gateDB && (rms > short + 1 || upper > upperBase + 7)
        // Compare the incoming waveform with the last stable period. This
        // also works when a speaker or the room attenuates high frequencies.
        var phaseAttack = false
        if let active {
            let period = rate / Double(factor) / (440 * exp2((Double(active - 69) + Double(frame.cents) / 100) / 12))
            let integer = Int(period)
            let blend = Float(period - Double(integer))
            var difference = 0.0
            if integer + 1 < span - hop {
                for i in (span - hop)..<span {
                    let predicted = (1 - blend) * samples[i - integer] + blend * samples[i - integer - 1]
                    let error = samples[i] - predicted
                    difference += Double(error * error)
                }
                let change = 10 * log10(max(1e-11, difference / Double(hop)))
                if residuals.count >= 6, rms > frame.gateDB, change > rms - 22 {
                    let background = residuals.suffix(6).reduce(0, +) / 6
                    phaseAttack =
                        change > background + 6 && change > (residuals.last ?? -100) + 2.5
                        && (rms > short + 1.05
                            || (change > rms - 9
                                && (upper > upperBase + 3.5
                                    || (change > background + 16 && rms > short && upper > upperBase))))
                }
                residuals.append(change)
                if residuals.count > 8 { residuals.removeFirst() }
            }
        }
        if (likelyAttack || edgeAttack || phaseAttack
            || (active == nil && prior < frame.gateDB - 2 && rms >= frame.gateDB)) && time - attack > 0.070
        {
            priorFloor = min(prior, short, recent.dropLast().suffix(2).min() ?? short)
            attack = time - 0.008
            transient = edgeAttack || likelyAttack || phaseAttack
            impulsePeak = rms
        }
        if time - attack < 0.048 { impulsePeak = max(impulsePeak, rms) }
        if energyDB < max(frame.gateDB - 5, activePeak - 32) {
            quietCount += 1
            if quietCount >= 3 {
                release(at: time - 0.032)
                attack = -.infinity
            }
            return
        }
        quietCount = 0
        guard energyDB >= frame.gateDB || active != nil else { return }
        guard let note = estimate() else {
            candidate = nil
            candidateCount = 0
            unvoicedCount += 1
            if active != nil && unvoicedCount >= 10 {
                release(at: time - 0.08)
            }
            return
        }
        unvoicedCount = 0
        if note.pitch != candidate {
            candidate = note.pitch
            candidateCount = 0
        }
        candidateCount += 1
        let sinceAttack = time - attack
        let freshAttack = attack - started > 0.085 && sinceAttack < 0.115
        let repeated =
            active == note.pitch && freshAttack && transient && impulsePeak > priorFloor + 2.25
            && priorFloor < activePeak - 1.35
        if note.pitch == active && !repeated {
            frame.cents = note.cents
            activePeak = max(activePeak, energyDB)
            return
        }
        guard candidateCount >= (active == nil || freshAttack ? 2 : 4) else { return }
        if freshAttack && sinceAttack < (repeated ? 0.068 : active == nil ? 0.043 : 0.058) { return }
        if active != nil && !freshAttack && (energyDB < activePeak - 13 || time - started < 0.078) { return }
        // Overtone balance can move an entire octave as a sustained note
        // decays. Do not infer another strike from that change alone.
        if let old = active, !freshAttack,
            abs(note.pitch - old) % 12 == 0 && (time - started < 0.18 || energyDB < activePeak - 8)
        {
            return
        }
        guard energyDB >= frame.gateDB else { return }
        let onset = max(started + 0.025, freshAttack ? attack : time - 0.008 * Double(min(candidateCount, 6) + 2))
        if active != nil { release(at: onset) }
        frame.events.append(HeardKey(pitch: note.pitch, down: true, time: onset))
        started = onset
        active = note.pitch
        activePeak = energyDB
        frame.pitch = note.pitch
        frame.cents = note.cents
    }

    /// Normalized square difference. Compare both overlapping energies to
    /// avoid favouring the long lags of a decaying piano note.
    private func estimate() -> (pitch: Int, cents: Int)? {
        for i in 0..<span { powers[i + 1] = powers[i] + Double(samples[i] * samples[i]) }
        let total = powers[span]
        guard total > 1e-10, lowLag < highLag else { return nil }
        var best: Float = 0
        samples.withUnsafeBufferPointer { buffer in
            let p = buffer.baseAddress!
            for lag in (lowLag - 1)...(highLag + 1) {
                var product: Float = 0
                vDSP_dotpr(p, 1, p + lag, 1, &product, vDSP_Length(span - lag))
                let power = total - powers[lag] + powers[span - lag]
                curve[lag] = 2 * product / Float(max(1e-12, power))
                if lag >= lowLag && lag <= highLag { best = max(best, curve[lag]) }
            }
        }
        guard best > 0.72 else { return nil }
        let threshold = max(0.72, best * (active == nil ? 0.904 : 0.871))
        for lag in lowLag...highLag {
            let v = curve[lag]
            let before = curve[lag - 1]
            let after = curve[lag + 1]
            guard v > before, v >= after else { continue }
            if v < threshold {
                guard let old = active, attack - started > 0.08, v >= 0.73 else { continue }
                let octavePeriod = (rate / Double(factor)) / (880 * exp2(Double(old - 69) / 12))
                guard abs(Double(lag) - octavePeriod) < max(0.55, octavePeriod * 0.03) else { continue }
            }
            let delta = Double(0.5 * (before - after) / (before + after - 2 * v))
            let hz = rate / (Double(factor) * (Double(lag) + delta))
            let number = 69 + 12 * log2(hz / 440)
            guard number.isFinite else { return nil }
            let pitch = Int(number.rounded())
            guard (36...96).contains(pitch) else { return nil }
            return (pitch, Int(((number - Double(pitch)) * 100).rounded()))
        }
        return nil
    }
}
