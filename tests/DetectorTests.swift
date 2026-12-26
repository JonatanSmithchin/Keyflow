import AVFoundation
import CoreMedia
import Foundation

struct Instrument {
    let engine = AVAudioEngine()
    let unit = AVAudioUnitSampler()
    let fmt: AVAudioFormat
    let scratch: AVAudioPCMBuffer
    init(_ program: UInt8, rate: Double = 44100) throws {
        let dls = URL(
            fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")
        fmt = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        scratch = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 1024)!
        engine.attach(unit)
        engine.connect(unit, to: engine.mainMixerNode, format: fmt)
        try unit.loadSoundBankInstrument(at: dls, program: program, bankMSB: 0x79, bankLSB: 0)
        try engine.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 1024)
        try engine.start()
    }
    func render(_ secs: Double) throws -> [Float] {
        var remaining = Int((secs * fmt.sampleRate).rounded())
        var output = [Float]()
        while remaining > 0 {
            let count = min(remaining, 1024)
            guard try engine.renderOffline(AVAudioFrameCount(count), to: scratch) == .success else {
                fatalError("render")
            }
            output.append(contentsOf: UnsafeBufferPointer(start: scratch.floatChannelData![0], count: count))
            remaining -= count
        }
        return output
    }
    func note(_ pitch: Int, _ velocity: Int, _ length: Double, _ gap: Double) throws -> [Float] {
        unit.startNote(UInt8(pitch), withVelocity: UInt8(velocity), onChannel: 0)
        let tone = try render(length)
        unit.stopNote(UInt8(pitch), onChannel: 0)
        return tone + (try render(gap))
    }
}
@main enum DetectorTests {
    static var checks = 0
    static func check(_ valid: Bool, _ note: String) {
        checks += 1
        if !valid {
            print("FAIL \(note)")
            exit(1)
        }
    }
    static func buffer<T>(
        _ samples: [T], rate: Double, time: CMTime, channels: UInt32 = 1,
        kind: AVAudioCommonFormat = .pcmFormatFloat32, planar: Bool = false
    ) -> CMSampleBuffer {
        let format = AVAudioFormat(
            commonFormat: kind, sampleRate: rate, channels: channels, interleaved: !planar)!
        let bytes = samples.count * MemoryLayout<T>.size
        var block: CMBlockBuffer?
        check(
            CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: bytes,
                blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0, dataLength: bytes,
                flags: 0, blockBufferOut: &block) == noErr, "create PCM block")
        let status = samples.withUnsafeBytes { source in
            CMBlockBufferReplaceDataBytes(
                with: source.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: bytes)
        }
        check(status == noErr, "write PCM")
        var buffer: CMSampleBuffer?
        check(
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                allocator: kCFAllocatorDefault, dataBuffer: block!,
                formatDescription: format.formatDescription, sampleCount: samples.count / Int(channels),
                presentationTimeStamp: time,
                packetDescriptions: nil, sampleBufferOut: &buffer) == noErr, "sample buffer")
        return buffer!
    }
    static func sine(_ pitch: Int, _ seconds: Double, _ rate: Double, cents: Double = 0, gain: Double = 0.1)
        -> [Float]
    {
        let radians = 2 * Double.pi * 440 * exp2((Double(pitch - 69) + cents / 100) / 12) / rate
        return (0..<Int(seconds * rate))
            .map { i -> Float in
                let x = Double(i) * radians
                let env = min(1, Double(i) / (0.004 * rate)) * exp(-Double(i) / rate * 2.4)
                let energy = sin(x) + 0.46 * sin(2 * x) + 0.22 * sin(3 * x)
                return Float(gain * env * energy)
            }
    }
    static func process(_ samples: [Float], _ rate: Double, _ block: Int = 389, noise: Float = 0) -> [HeardKey] {
        let test = PianoDetector(sampleRate: rate)
        var events = [HeardKey]()
        var seed: UInt64 = 13777
        for i in stride(from: 0, to: samples.count, by: block) {
            var pcm = Array(samples[i..<min(i + block, samples.count)])
            if noise > 0 {
                for j in pcm.indices {
                    seed = seed &* 6_364_136_223_846_793_005 &+ 1
                    pcm[j] += noise * (Float(seed >> 40) / 8_388_608 - 1)
                }
            }
            let state = test.push(pcm, at: 10 + Double(i) / rate)
            events += state.events
        }
        return events
    }
    static func checkSampler() throws {
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = MicSamples.settings
        check(output.audioSettings?[AVFormatIDKey] as? UInt32 == kAudioFormatLinearPCM, "linear PCM negotiation")
        var total = 0
        var worst = 0.0
        for program: UInt8 in [0, 4] {
            let sound = try Instrument(program)
            defer { sound.engine.stop() }
            for pitch in 36...96 {
                let signal = try sound.render(0.6) + sound.note(pitch, 83, 0.65, 0.5)
                let notes = process(signal, 44100).filter(\.down)
                check(notes.map(\.pitch) == [pitch], "piano \(program) pitch \(pitch) gave \(notes)")
                worst = max(worst, abs(notes[0].time - 10.60))
                total += 1
            }
            for gap in [0.048, 0.020] {
                for step in [0, 1, 2, 5, 12, -1, -12] {
                    for p in 36...96 where (36...96).contains(p + step) {
                        let pcm =
                            try sound.render(0.6) + sound.note(p, 88, 0.24, gap)
                            + sound.note(p + step, 80, 0.24, 0.45)
                        let notes = process(pcm, 44100, 341).filter(\.down)
                        check(
                            notes.map(\.pitch) == [p, p + step],
                            "piano \(program) \(p) step \(step) gap \(gap) gave \(notes)")
                        worst = max(worst, abs(notes[0].time - 10.60), abs(notes[1].time - 10.84 - gap))
                        total += 1
                    }
                }
            }
        }
        check(worst < 0.05, "onset error over 50ms")
        print(
            "PASS \(total) offline piano samples, 122 individual keys and \(total-122) pairs, max onset error \(Int(ceil(1000*worst))) ms"
        )
    }
    static func main() throws {
        if CommandLine.arguments.contains("--sound") { try checkSampler() }
        let clock = CMClockGetTime(CMClockGetHostTimeClock())
        let bench = sine(60, 0.16, 44100)
        let copy = MicSamples.read(buffer(bench, rate: 44100, time: clock))
        check(copy?.pcm == bench && copy?.rate == 44100, "Float32 conversion")
        check(abs((copy?.time ?? 0) - clock.seconds) < 1e-6, "PTS and host time")
        let stereo = bench.flatMap { [$0, $0] }
        check(MicSamples.read(buffer(stereo, rate: 44100, time: clock, channels: 2))?.pcm == bench, "downmix stereo")
        let ints = [Int16.min, -8192, 0, 8192, 16384]
        let mono = MicSamples.read(buffer(ints, rate: 48000, time: clock, kind: .pcmFormatInt16))
        check(mono?.pcm == [-1, -0.25, 0, 0.25, 0.5], "signed 16-bit mono")
        let wide = [Int32.min, Int32.zero, 0, 1 << 30]
        let split = MicSamples.read(
            buffer(wide, rate: 48000, time: clock, channels: 2, kind: .pcmFormatInt32, planar: true))
        check(split?.pcm == [-0.5, 0.25], "split 32-bit channels")
        let doubles = MicSamples.read(
            buffer([Double(0), 0.5, -1, -0.5], rate: 48000, time: clock, channels: 2, kind: .pcmFormatFloat64))
        check(doubles?.pcm == [0.25, -0.75], "stereo double")
        let planar = MicSamples.read(buffer(bench + bench, rate: 44100, time: clock, channels: 2, planar: true))
        check(planar?.pcm == bench, "split Float32")
        var runs = 0
        for rate: Double in [16000, 22050, 32000, 44100, 48000, 96000] {
            let start = Array(repeating: Float.zero, count: Int(rate * 0.5))
            let tail = Array(repeating: Float.zero, count: Int(rate * 0.15))
            for pitch in 36...96 {
                let samples = start + sine(pitch, 0.26, rate, cents: Double(pitch % 3 - 1) * 13) + tail
                let notes = process(samples, rate, [97, 213, 512, 1024][pitch % 4], noise: 0.001)
                let hint = "rate \(rate) pitch \(pitch) notes \(notes)"
                check(
                    notes.count == 2 && notes[0].down && !notes[1].down && notes.allSatisfy { $0.pitch == pitch },
                    hint)
                check(abs(notes[0].time - 10.5) < 0.018 && abs(notes[1].time - 10.76) < 0.032, "timing \(hint)")
                runs += 1
            }
            let silence = Array(repeating: Float.zero, count: Int(rate * 2.0))
            check(process(silence, rate, 317, noise: 0.002).isEmpty, "white noise isn't a key")
            var spikes = silence
            for i in stride(from: Int(rate * 0.6), to: spikes.count, by: Int(rate * 0.071)) {
                spikes[i] = i % 3 == 0 ? .nan : 1.0
            }
            check(process(spikes, rate).isEmpty, "impulses and non-finite samples")
            let repeated =
                start
                + Array(
                    repeating: sine(60, 0.180, rate) + Array(repeating: Float.zero, count: Int(rate * 0.08)), count: 4
                )
                .flatMap { $0 } + tail
            let repeats = process(repeated, rate)
            check(repeats.filter(\.down).map(\.pitch) == [60, 60, 60, 60], "repeated strikes \(repeats)")
            let pause = PianoDetector(sampleRate: rate)
            _ = pause.push(start + sine(60, 0.18, rate), at: 10)
            let after = pause.push(start, at: 13)
            check(
                after.events.count == 1 && after.events.first?.down == false && after.pitch == nil,
                "capture gap releases held note")
        }
        print(
            "PASS \(runs) isolated pitch and timing comparisons at 6 sample rates, noise, repeated strikes, discontinuity and CoreMedia conversion (\(checks) checks)"
        )
    }
}
