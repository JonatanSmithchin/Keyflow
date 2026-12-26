import AVFAudio
import Foundation

@main struct VocalTests {
    static func main() throws {
        let before = Date()
        var slowest = 0.0
        for p in 36...96 {
            let start = Date()
            let buffer = Solfeggio.buffer(p, seconds: 0.54)!
            slowest = max(slowest, -start.timeIntervalSinceNow)
            let samples = buffer.floatChannelData![0]
            let n = Int(buffer.frameLength)
            let wavelength = Int((Solfeggio.sampleRate / Solfeggio.frequency(p)).rounded())
            var energy = 0.0
            var maxPeak = 0.0
            var error = 0.0
            for i in (n / 3)..<(n * 2 / 3) {
                let v = Double(samples[i])
                let diff = v - Double(samples[i - wavelength])
                energy += v * v
                error += diff * diff
                maxPeak = max(maxPeak, abs(v))
            }
            precondition(energy > 10 && maxPeak <= 0.521 && maxPeak >= 0.08)
            precondition(error / energy < 0.24)
            precondition(abs(samples[n - 1]) < 0.002 && samples[0] == 0)
            precondition((Solfeggio.sungPitch(p) - p) % 12 == 0)
        }
        print(
            "PASS all 61 key names: finite amplitude, pitch period, releases, register. \(Int(-before.timeIntervalSinceNow*1000)) ms total, max \(slowest*1000) ms"
        )
        if CommandLine.arguments.contains("--exercise") {
            let file = try AVAudioFile(
                forWriting: URL(fileURLWithPath: ".build/SyllableTest.wav"),
                settings: [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 24000, AVNumberOfChannelsKey: 1,
                    AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                ], commonFormat: .pcmFormatFloat32, interleaved: false)
            for p in [60, 62, 64, 65, 67, 69, 71, 72] { try file.write(from: Solfeggio.buffer(p, seconds: 0.385)!) }
        }
    }
}
