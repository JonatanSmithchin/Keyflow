import AVFoundation
import AppKit
import CoreMedia
import Foundation

enum MicEvent: Sendable {
    case opened(String)
    case sound(ListeningFrame)
    case unavailable(String)
    case denied
}

@MainActor protocol MicSource: AnyObject {
    func start(_ callback: @escaping @MainActor (MicEvent) -> Void)
    func stop()
}

/// This is only reached through the user's microphone button. Nothing in
/// session restore, preview rendering, or MIDI hot-plug requests permission.
@MainActor final class Microphone: MicSource {
    private var pipe: MicPipe?
    private var attempt = UUID()
    func start(_ callback: @escaping @MainActor (MicEvent) -> Void) {
        stop()
        let token = attempt
        let open: @MainActor (Bool) -> Void = { [weak self] allowed in
            guard let self, self.attempt == token else { return }
            guard allowed else {
                callback(.denied)
                return
            }
            // A permission alert can outlive the window which requested it.
            guard NSApp.isActive, NSApp.keyWindow != nil else {
                callback(.unavailable("请回到键间窗口，再点一次开启。"))
                return
            }
            let pipe = MicPipe { [weak self] event in
                DispatchQueue.main.async {
                    guard let self, self.attempt == token else { return }
                    callback(event)
                }
            }
            self.pipe = pipe
            pipe.begin()
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: open(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { allowed in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { open(allowed) }
            }
        default: open(false)
        }
    }
    func stop() {
        attempt = UUID()
        pipe?.end()
        pipe = nil
    }
}

/// The same conversion is exercised by tests using memory-backed sample
/// buffers. PCM never goes to a file, the audio output, or the UI thread.
enum MicSamples {
    // A capture device can negotiate its own channel count and precision.
    // Request linear PCM only, then inspect the *actual* format on every callback.
    static var settings: [String: Any] { [AVFormatIDKey: kAudioFormatLinearPCM] }
    static func read(_ sample: CMSampleBuffer) -> (pcm: [Float], rate: Double, time: Double)? {
        guard CMSampleBufferDataIsReady(sample),
            let fmt = CMSampleBufferGetFormatDescription(sample),
            let ptr = CMAudioFormatDescriptionGetStreamBasicDescription(fmt)
        else { return nil }
        let asbd = ptr.pointee
        let count = CMSampleBufferGetNumSamples(sample)
        let channels = Int(asbd.mChannelsPerFrame)
        let flags = asbd.mFormatFlags
        let float = flags & kAudioFormatFlagIsFloat != 0
        let planar = flags & kAudioFormatFlagIsNonInterleaved != 0
        let bits = Int(asbd.mBitsPerChannel)
        let frameSize = Int(asbd.mBytesPerFrame)
        guard asbd.mFormatID == kAudioFormatLinearPCM, (1...16).contains(channels),
            flags & kAudioFormatFlagIsBigEndian == 0,
            (8000...192000).contains(asbd.mSampleRate), count > 0, count <= 131072,
            float
                ? [32, 64].contains(bits)
                : flags & kAudioFormatFlagIsSignedInteger != 0 && [16, 24, 32].contains(bits)
        else { return nil }
        let stride = planar ? frameSize : frameSize / channels
        guard (bits / 8...8).contains(stride), planar || frameSize == stride * channels else { return nil }
        let list = AudioBufferList.allocate(maximumBuffers: planar ? channels : 1)
        defer { list.unsafeMutablePointer.deallocate() }
        var block: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sample, bufferListSizeNeededOut: nil,
            bufferListOut: list.unsafeMutablePointer,
            bufferListSize: AudioBufferList.sizeInBytes(maximumBuffers: planar ? channels : 1),
            blockBufferAllocator: kCFAllocatorDefault, blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: 0, blockBufferOut: &block)
        guard status == noErr, list.count == (planar ? channels : 1) else { return nil }
        var samples = [Float](repeating: 0, count: count)
        let offset = flags & kAudioFormatFlagIsAlignedHigh == 0 ? 0 : stride - bits / 8
        let ok = withExtendedLifetime(block) { () -> Bool in
            for buffer in list {
                let width = Int(buffer.mNumberChannels)
                guard let raw = buffer.mData, width == (planar ? 1 : channels),
                    Int(buffer.mDataByteSize) >= frameSize * count
                else { return false }
                for c in 0..<width {
                    var p = UnsafeRawPointer(raw) + stride * c + offset
                    for i in samples.indices {
                        let value: Float
                        switch (float, bits) {
                        case (true, 32): value = p.loadUnaligned(as: Float.self)
                        case (true, 64): value = Float(p.loadUnaligned(as: Double.self))
                        case (false, 16): value = Float(p.loadUnaligned(as: Int16.self)) / 32768.0
                        case (false, 24):
                            let lo = UInt32(p.loadUnaligned(as: UInt16.self))
                            let hi = UInt32(p.load(fromByteOffset: 2, as: UInt8.self))
                            value = Float(Int32(bitPattern: (hi << 24) | (lo << 8))) / 2147483648.0
                        default: value = Float(p.loadUnaligned(as: Int32.self)) / 2147483648.0
                        }
                        if value.isFinite { samples[i] += value / Float(channels) }
                        p += frameSize
                    }
                }
            }
            return true
        }
        guard ok else { return nil }
        let stamp = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        let time = stamp.isFinite && abs(stamp - now) < 1 ? stamp : now - Double(count) / asbd.mSampleRate
        return (samples, asbd.mSampleRate, time)
    }
}

private final class MicPipe: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    // Recalibration must finish closing the old input before opening another.
    private static let processing = DispatchQueue(label: "keyflow.mono.input", qos: .userInitiated)
    private let queue = MicPipe.processing
    private let report: (MicEvent) -> Void
    private let session = AVCaptureSession()
    private let output = AVCaptureAudioDataOutput()
    private var timer: DispatchSourceTimer?
    private var detector: PianoDetector?
    private var rate = 0.0
    private var lastMeter = -Double.infinity
    private var lastAudio = 0.0
    private var finished = false
    init(report: @escaping (MicEvent) -> Void) { self.report = report }
    func begin() { queue.async { self.startCapture() } }
    func end() { queue.async { self.stopCapture() } }
    private func startCapture() {
        guard !finished else { return }
        guard let device = AVCaptureDevice.default(for: .audio),
            let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input)
        else {
            fail("无法使用当前麦克风。请在 Mac 的声音设置里选择可用的输入。")
            return
        }
        session.addInput(input)
        output.audioSettings = MicSamples.settings
        guard session.canAddOutput(output) else {
            fail("这个输入暂时不能用于单音识别。")
            return
        }
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: queue)
        session.startRunning()
        if !session.isRunning {
            fail("麦克风未能启动，请检查声音输入后再试。")
            return
        }
        report(.opened(device.localizedName))
        lastAudio = ProcessInfo.processInfo.systemUptime
        let watchdog = DispatchSource.makeTimerSource(queue: queue)
        watchdog.schedule(deadline: .now() + 2, repeating: 1)
        watchdog.setEventHandler { [weak self] in
            guard let self, !self.finished else { return }
            if !self.session.isRunning || ProcessInfo.processInfo.systemUptime - self.lastAudio > 2 {
                self.fail("声音输入已中断。请确认麦克风后重新开启。")
            }
        }
        timer = watchdog
        watchdog.resume()
    }
    private func fail(_ reason: String) {
        if !finished { report(.unavailable(reason)) }
        stopCapture()
    }
    private func stopCapture() {
        guard !finished else { return }
        finished = true
        timer?.cancel()
        timer = nil
        output.setSampleBufferDelegate(nil, queue: nil)
        if session.isRunning { session.stopRunning() }
        for input in session.inputs { session.removeInput(input) }
        for sink in session.outputs { session.removeOutput(sink) }
        detector = nil
    }
    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard !finished else { return }
        guard let data = MicSamples.read(sampleBuffer) else {
            report(.unavailable("麦克风未返回支持的音频格式。请切换到 Mac 内建麦克风。"))
            end()
            return
        }
        if rate != data.rate {
            rate = data.rate
            detector = PianoDetector(sampleRate: rate)
        }
        lastAudio = ProcessInfo.processInfo.systemUptime
        guard let result = detector?.push(data.pcm, at: data.time) else { return }
        if !result.events.isEmpty || lastAudio - lastMeter > 0.05 {
            report(.sound(result))
            lastMeter = lastAudio
        }
    }
}
