import AVFAudio
import Foundation

/// A monophonic, local vocal guide. The note source is always the open lesson.
/// Each sound consists of a brief consonant plus a band-limited voiced vowel.
/// No recorded voice, system speech service or network request is used.
enum Solfeggio {
    static let sampleRate = 24_000.0
    static let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
    static func sungPitch(_ p: Int) -> Int {
        var v = p
        while v > 76 { v -= 12 }
        while v < 43 { v += 12 }
        return v
    }
    static func frequency(_ p: Int) -> Double { 440 * pow(2, Double(sungPitch(p) - 69) / 12) }
    private enum Vowel {
        case oh, eh, ee, ah, uh, nasal, lateral, rhotic
        var resonances: [(Double, Double)] {
            switch self {
            case .oh: return [(515, 110), (960, 150), (2680, 215), (3460, 240)]
            case .eh: return [(535, 105), (2150, 155), (2880, 240), (3600, 300)]
            case .ee: return [(315, 100), (2450, 135), (3150, 205), (3700, 300)]
            case .ah: return [(860, 130), (1380, 165), (2830, 240), (3650, 280)]
            case .uh: return [(410, 115), (875, 150), (2350, 230), (3320, 310)]
            case .nasal: return [(260, 90), (1040, 260), (2290, 350), (3320, 430)]
            case .lateral: return [(380, 115), (1260, 190), (2580, 260), (3550, 300)]
            case .rhotic: return [(450, 140), (1420, 215), (1760, 265), (3200, 300)]
            }
        }
    }
    private struct Wave {
        let table: [Double]
        init(_ vowel: Vowel, _ hz: Double) {
            var wave = [Double](repeating: 0, count: 512)
            var power = 0.0
            for k in 1...min(55, Int(6900 / hz)) {
                let f = hz * Double(k)
                var gain = 1 / pow(Double(k), 1.25)
                var phase = 0.0
                for (center, band) in vowel.resonances {
                    let adjusted = center < 900 ? max(hz * 0.9, center) : center
                    let x = 1 - (f * f) / (adjusted * adjusted)
                    let y = band * f / (adjusted * adjusted)
                    gain /= sqrt(x * x + y * y)
                    phase -= atan2(y, x)
                }
                if vowel == .nasal && k > 2 { gain *= 0.13 }
                power += gain * gain
                let step = 2 * Double.pi * Double(k) / 512
                for i in wave.indices { wave[i] += gain * sin(Double(i) * step + phase) }
            }
            let norm = max(0.0001, sqrt(power))
            table = wave.map { $0 / norm }
        }
        func at(_ p: Double) -> Double {
            let index = Int(p)
            let distance = p - Double(index)
            return table[index] + (table[(index + 1) & 511] - table[index]) * distance
        }
    }
    static func buffer(_ pitch: Int, seconds: Double) -> AVAudioPCMBuffer? {
        let duration = cap(seconds, 0.085, 2.8)
        let n = Int(sampleRate * duration)
        guard let result = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)) else {
            return nil
        }
        result.frameLength = AVAudioFrameCount(n)
        let output = result.floatChannelData![0]
        let p = cap(pitch, 0, 127)
        let hz = frequency(p)
        let consonant: Character
        let vowel: Vowel
        let onset: Double
        let initial: Vowel
        let ending: Vowel
        switch p % 12 {
        case 0: (consonant, vowel, onset, initial, ending) = ("d", .oh, 0.041, .eh, .uh)
        case 1: (consonant, vowel, onset, initial, ending) = ("d", .ee, 0.041, .eh, .ee)
        case 2: (consonant, vowel, onset, initial, ending) = ("r", .eh, 0.063, .rhotic, .eh)
        case 3: (consonant, vowel, onset, initial, ending) = ("r", .ee, 0.063, .rhotic, .ee)
        case 4: (consonant, vowel, onset, initial, ending) = ("m", .ee, 0.086, .nasal, .ee)
        case 5: (consonant, vowel, onset, initial, ending) = ("f", .ah, 0.081, .uh, .ah)
        case 6: (consonant, vowel, onset, initial, ending) = ("f", .ee, 0.081, .uh, .ee)
        case 7: (consonant, vowel, onset, initial, ending) = ("s", .oh, 0.080, .eh, .lateral)
        case 8: (consonant, vowel, onset, initial, ending) = ("s", .ee, 0.070, .eh, .lateral)
        case 9: (consonant, vowel, onset, initial, ending) = ("l", .ah, 0.063, .lateral, .ah)
        case 10: (consonant, vowel, onset, initial, ending) = ("l", .ee, 0.063, .lateral, .ee)
        default: (consonant, vowel, onset, initial, ending) = ("s", .ee, 0.080, .eh, .ee)
        }
        let begin = Wave(initial, hz)
        let body = Wave(vowel, hz)
        let tail = vowel == ending ? body : Wave(ending, hz)
        let attack = min(onset, duration * 0.28)
        let transition = min(0.042, duration * 0.19)
        let release = min(0.07, duration * 0.22)
        let fade = min(0.102, duration * 0.22)
        var seed = UInt32(37 + p)
        var prev = 0.0
        var slow = 0.0
        var phase = 0.0
        for i in 0..<n {
            let t = Double(i) / sampleRate
            seed = 1_664_525 &* seed &+ 1_013_904_223
            let white = Double(seed >> 8) / 8_388_608 - 1
            let high = white - prev
            slow += 0.31 * (white - slow)
            prev = white
            let mix = cap((t - attack + transition * 0.56) / transition, 0, 1)
            let endMix = cap((t - duration + fade) / fade, 0, 1)
            let vibrato = 0.0048 * cap((t - 0.16) * 3.2, 0, 1) * sin(2 * Double.pi * 5.3 * t)
            let startBend = -0.025 * max(0, 1 - t / 0.055)
            phase += 512 * hz / sampleRate * (1 + startBend + vibrato + 0.0032 * slow)
            if phase >= 512 { phase -= 512 }
            let noise: Double
            let voice: Double
            switch consonant {
            case "m":
                noise = 0
                voice = 0.60
            case "l":
                noise = 0
                voice = 0.50
            case "r":
                noise = 0.04 * high
                voice = 0.52 * (abs(t - attack * 0.59) < attack * 0.14 ? 0.12 : 1)
            case "s":
                noise = 0.193 * high
                voice = 0
            case "f":
                noise = 0.27 * (white - slow)
                voice = 0
            default:
                let burst = cap(1 - abs(t - attack * 0.51) / (attack * 0.29), 0, 1)
                noise = 0.51 * high * burst
                voice = 0.14
            }
            let attackTone = (begin.at(phase) * voice + noise) * (1 - mix)
            let vowelTone = (body.at(phase) * (1 - endMix) + tail.at(phase) * endMix) * mix
            let onsetGain = min(1, t / min(0.012, attack * 0.45))
            let fadeGain = cap((duration - t) / release, 0, 1)
            let gain = onsetGain * fadeGain * (0.96 - 0.16 * t / duration)
            let value = (attackTone + vowelTone + slow * 0.022 * mix) * gain
            output[i] = Float(cap(value * 0.148, -0.52, 0.52))
        }
        return result
    }
}
