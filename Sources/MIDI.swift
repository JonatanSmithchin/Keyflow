import AVFAudio
import CoreAudio
import CoreMIDI
import Foundation
import IOKit

/// Convert the actual host timestamp. UI scheduling delays never become timing errors.
struct KeyMessage: Sendable {
    enum Kind: Sendable { case down, up, pedal, allOff, controllers }
    var kind: Kind
    var number: Int
    var value: Int
    var channel: Int
    var time: Double
    static func decode(_ message: MIDIUniversalMessage, _ timestamp: MIDITimeStamp) -> KeyMessage? {
        guard message.type.rawValue == 2 else { return nil }
        let cv = message.channelVoice1
        var number = 0
        var value = 0
        let kind: Kind
        switch cv.status.rawValue {
        case 8, 9:
            number = Int(cv.note.number)
            value = Int(cv.note.velocity)
            kind = (cv.status.rawValue == 9 && value != 0) ? .down : .up
        case 11:
            number = Int(cv.controlChange.index)
            value = Int(cv.controlChange.data)
            switch number {
            case 64: kind = .pedal
            case 120, 123: kind = .allOff
            case 121: kind = .controllers
            default: return nil
            }
        default: return nil
        }
        let time = AVAudioTime.seconds(forHostTime: timestamp == 0 ? mach_absolute_time() : timestamp)
        return Self(kind: kind, number: number, value: value, channel: Int(cv.channel) + 1, time: time)
    }
    static func messages(_ list: UnsafePointer<MIDIEventList>) -> [KeyMessage] {
        var batch = [KeyMessage]()
        withUnsafeMutablePointer(to: &batch) { ptr in
            MIDIEventListForEachEvent(
                list,
                { context, stamp, msg in
                    guard let context, let item = KeyMessage.decode(msg, stamp) else { return }
                    context.assumingMemoryBound(to: [KeyMessage].self).pointee.append(item)
                }, UnsafeMutableRawPointer(ptr))
        }
        return batch
    }
}

/// Transient diagnostics. No notes are appended to the practice log here.
struct PianoSignal {
    private(set) var last: KeyMessage?
    private(set) var received = 0
    private(set) var released = 0
    private(set) var pedalPressed = false
    private(set) var pedalReleased = false
    private var active = Set<Int>()
    mutating func observe(_ e: KeyMessage, accepted: Bool = true) {
        let key = (e.channel << 8) | e.number
        switch e.kind {
        case .down:
            last = e
            guard accepted else { return }
            received += 1
            active.insert(key)
        case .up:
            if active.remove(key) != nil { released += 1 }
        case .pedal:
            if e.value >= 64 { pedalPressed = true } else if pedalPressed { pedalReleased = true }
        case .allOff: active.removeAll()
        case .controllers: break
        }
    }
}

struct MIDIEndpoint: Equatable, Identifiable, Sendable {
    let ref: MIDIEndpointRef
    let id: Int32
    let name: String
    let manufacturer: String
    let isCasio: Bool
    static func matchesCasio(_ ids: [String]) -> Bool {
        ids.contains { id in
            let normalized = id.lowercased().filter { $0.isLetter || $0.isNumber }
            return normalized.contains("casio") || normalized.contains("cts300") || normalized.contains("卡西欧")
        }
    }
    init(_ ref: MIDIEndpointRef) {
        self.ref = ref
        func str(_ key: CFString, on object: MIDIObjectRef? = nil) -> String {
            var value: Unmanaged<CFString>?
            guard MIDIObjectGetStringProperty(object ?? ref, key, &value) == noErr, let v = value else { return "" }
            return v.takeRetainedValue() as String
        }
        var uid: Int32 = 0
        MIDIObjectGetIntegerProperty(ref, kMIDIPropertyUniqueID, &uid)
        id = uid != 0 ? uid : Int32(bitPattern: ref)
        let display = str(kMIDIPropertyDisplayName)
        let base = str(kMIDIPropertyName)
        name = display.isEmpty ? (base.isEmpty ? "MIDI \(uid)" : base) : display
        // A user can rename a port in Audio MIDI Setup. USB devices may
        // advertise the manufacturer only on the parent device.
        var identity = [display, base, str(kMIDIPropertyModel)]
        var maker = str(kMIDIPropertyManufacturer)
        var entity: MIDIEntityRef = 0
        var device: MIDIDeviceRef = 0
        if MIDIEndpointGetEntity(ref, &entity) == noErr && entity != 0 {
            if MIDIEntityGetDevice(entity, &device) == noErr && device != 0 {
                identity += [str(kMIDIPropertyName, on: device), str(kMIDIPropertyModel, on: device)]
                let vendor = str(kMIDIPropertyManufacturer, on: device)
                identity.append(vendor)
                if maker.isEmpty { maker = vendor }
            }
        }
        manufacturer = maker
        isCasio = Self.matchesCasio(identity + [maker])
    }
}

/// Only used while the connection sheet is visible and there is no MIDI port.
/// A USB product alone is not evidence of a working MIDI signal.
enum PianoUSB {
    static func detected() -> Bool? {
        guard let match = IOServiceMatching("IOUSBHostDevice") else { return nil }
        var devices: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, match, &devices) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(devices) }
        while true {
            let entry = IOIteratorNext(devices)
            guard entry != IO_OBJECT_NULL else { break }
            defer { IOObjectRelease(entry) }
            let names = ["USB Product Name", "USB Vendor Name"]
                .compactMap { key -> String? in
                    IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?
                        .takeRetainedValue() as? String
                }
            if MIDIEndpoint.matchesCasio(names) { return true }
        }
        return IOIteratorIsValid(devices) != 0 ? false : nil
    }
}

/// Single receive-only port. Route changes are serialized on the main thread.
@MainActor final class MIDIInput {
    private(set) var client: MIDIClientRef = 0
    private var port: MIDIPortRef = 0
    private(set) var live: MIDIEndpoint?
    private(set) var sources = [MIDIEndpoint]()
    var preferred: Int32?
    var onState: (([MIDIEndpoint], MIDIEndpoint?, String?) -> Void)?
    var receive: (([KeyMessage]) -> Void)?
    private var reload: DispatchWorkItem?
    private var generation: UInt = 0
    private var noAutoSelect = false
    init(automatic: Bool = true) { noAutoSelect = !automatic }
    func start() {
        guard client == 0 else {
            scan()
            return
        }
        let result = MIDIClientCreateWithBlock("键间 · Keyflow" as CFString, &client) { [weak self] _ in
            DispatchQueue.main.async { self?.scheduleScan() }
        }
        guard result == noErr else {
            onState?([], nil, "无法启动 CoreMIDI（\(result)）")
            return
        }
        let result2 = MIDIInputPortCreateWithProtocol(client, "CT-S300 输入" as CFString, ._1_0, &port) {
            [weak self] list, context in
            let events = KeyMessage.messages(list)
            let serial = UInt(bitPattern: context)
            if !events.isEmpty {
                DispatchQueue.main.async {
                    guard let self, self.live != nil, self.generation == serial else { return }
                    self.receive?(events)
                }
            }
        }
        guard result2 == noErr else {
            MIDIClientDispose(client)
            client = 0
            onState?([], nil, "MIDI 输入端口不可用（\(result2)）")
            return
        }
        scan()
    }
    func select(_ id: Int32?) {
        preferred = id
        scan()
    }
    func scheduleScan() {
        reload?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.scan() }
        reload = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: item)
    }
    func scan() {
        guard port != 0 else { return }
        sources = (0..<MIDIGetNumberOfSources())
            .compactMap { index -> MIDIEndpoint? in
                let src = MIDIGetSource(index)
                guard src != 0 else { return nil }
                var offline: Int32 = 0
                if MIDIObjectGetIntegerProperty(src, kMIDIPropertyOffline, &offline) == noErr && offline != 0 {
                    return nil
                }
                return MIDIEndpoint(src)
            }
        let choice =
            sources.first(where: { $0.id == preferred })
            ?? (noAutoSelect ? nil : sources.first(where: { $0.isCasio }))
        attach(choice)
    }
    func attach(_ choice: MIDIEndpoint?) {
        var problem: String?
        if live != choice {
            generation &+= 1
            if let old = live {
                MIDIPortDisconnectSource(port, old.ref)
                live = nil
            }
            if let selected = choice {
                let result = MIDIPortConnectSource(
                    port, selected.ref, UnsafeMutableRawPointer(bitPattern: generation))
                if result == noErr { live = selected } else { problem = "未能接入 \(selected.name)（\(result)）" }
            }
        }
        onState?(sources, live, problem)
    }
    func stop() {
        reload?.cancel()
        generation &+= 1
        if let src = live { MIDIPortDisconnectSource(port, src.ref) }
        if port != 0 {
            MIDIPortDispose(port)
            port = 0
        }
        if client != 0 {
            MIDIClientDispose(client)
            client = 0
        }
        live = nil
        sources = []
    }
}

struct OutputDevice: Equatable {
    var name: String
    var wireless: Bool
    var id = AudioDeviceID(0)
    var source: UInt32?
    var terminal: UInt32?
    // The built-in Mac device can expose either a USB terminal code
    // or a FourCC. Prefer the active source on a switchable output.
    var isSpeaker: Bool {
        if wireless || isHeadphones { return false }
        return source == 0x6973_706B || terminal == kAudioStreamTerminalTypeSpeaker || terminal == 0x0301
    }
    var isHeadphones: Bool {
        if source == 0x6973_706B { return false }  // ispk
        return source == 0x6864_706E || terminal == kAudioStreamTerminalTypeHeadphones || terminal == 0x0302
    }
    static func current() -> OutputDevice {
        let unknown = OutputDevice(name: "Mac 系统输出", wireless: false)
        var device = AudioDeviceID(0)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
                == noErr && device != 0
        else { return unknown }
        address.mSelector = kAudioObjectPropertyName
        var value: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr, let str = value else {
            return unknown
        }
        let name = str.takeRetainedValue() as String
        var transport: UInt32 = 0
        address.mSelector = kAudioDevicePropertyTransportType
        size = UInt32(MemoryLayout<UInt32>.size)
        _ = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport)
        func get(_ object: AudioObjectID, _ property: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope)
            -> UInt32?
        {
            var address = AudioObjectPropertyAddress(
                mSelector: property, mScope: scope, mElement: kAudioObjectPropertyElementMain)
            var value: UInt32 = 0
            var count = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectHasProperty(object, &address),
                AudioObjectGetPropertyData(object, &address, 0, nil, &count, &value) == noErr
            else { return nil }
            return value
        }
        let source = get(device, kAudioDevicePropertyDataSource, kAudioDevicePropertyScopeOutput)
        // Use the stream type where the driver exposes it. USB interfaces and
        // aggregate devices may have more than one stream and an unknown jack.
        let stream = get(device, kAudioDevicePropertyStreams, kAudioDevicePropertyScopeOutput)
        let terminal = stream.flatMap { get($0, kAudioStreamPropertyTerminalType, kAudioObjectPropertyScopeGlobal) }
        return OutputDevice(
            name: name,
            wireless: [
                kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE,
                kAudioDeviceTransportTypeAirPlay,
            ]
            .contains(transport), id: device, source: source, terminal: terminal)
    }
}

/// Receive default-output changes promptly. Polling also catches a port change
/// within the same audio device. No system volume or device settings are written.
@MainActor final class OutputWatcher {
    private var address = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
    private var listener: AudioObjectPropertyListenerBlock?
    func start(_ change: @escaping @MainActor () -> Void) {
        stop()
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            Task { @MainActor in change() }
        }
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, block)
            == noErr
        {
            listener = block
        }
    }
    func stop() {
        if let listener {
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
            self.listener = nil
        }
    }
}
