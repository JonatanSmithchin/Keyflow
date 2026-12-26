import Foundation

/// File MIDI is independent from CoreMIDI. The reader accepts synchronous tracks
/// and keeps absolute ticks until quantization, so chords stay together.
enum MIDIFile {
    private static var malformed: ScoreFailure { ScoreFailure("MIDI 数据不完整，或事件顺序不受支持。") }
    private struct Bytes {
        var data: [UInt8]
        var position = 0
        mutating func int(_ length: Int) throws -> Int {
            guard position + length <= data.count else { throw MIDIFile.malformed }
            var v = 0
            for _ in 0..<length {
                v = v * 256 + Int(data[position])
                position += 1
            }
            return v
        }
        mutating func variable() throws -> Int {
            var v = 0
            for _ in 0..<4 {
                let b = try int(1)
                v = v * 128 + (b & 0x7f)
                if b < 128 { return v }
            }
            throw MIDIFile.malformed
        }
    }
    private struct Raw {
        var track: Int
        var channel: Int
        var pitch: Int
        var start: Int
        var end: Int
    }
    static func read(_ data: Data, title: String) throws -> Lesson {
        guard data.count <= ScoreCodec.limit else { throw malformed }
        var r = Bytes(data: Array(data))
        guard try r.int(4) == 0x4D54_6864 else { throw malformed }
        let header = try r.int(4)
        let format = try r.int(2)
        let tracks = try r.int(2)
        let ppq = try r.int(2)
        guard format == 0 || format == 1, ppq > 0, ppq < 32768, (1...128).contains(tracks), header >= 6 else {
            throw ScoreFailure("请导出 MIDI 格式 0 或 1，使用每拍时钟分辨率。")
        }
        r.position = header + 8
        var events = [Raw]()
        var trackHands = [Int: Hand]()
        var meter = 4
        var den = 4
        var meterKnown = false
        var tempo: Int?
        var tempoAt = Int.max
        var tempoChange = false
        var signatures = [Int: Int]()
        var drums = false
        var count = 0
        var missing = false
        for track in 0..<tracks {
            guard try r.int(4) == 0x4D54_726B else { throw malformed }
            let length = try r.int(4)
            let limit = r.position + length
            guard limit <= data.count else { throw malformed }
            var time = 0
            var previous = 0
            var held = [Int: Int]()
            while r.position < limit {
                count += 1
                guard count < 1_000_000 else { throw ScoreFailure("MIDI 事件过多，请分段导入。") }
                time += try r.variable()
                var status = try r.int(1)
                if status < 128 {
                    guard previous > 0 else { throw malformed }
                    status = previous
                    r.position -= 1
                }
                if status == 0xff {
                    let type = try r.int(1)
                    let size = try r.variable()
                    let end = r.position + size
                    guard end <= limit else { throw malformed }
                    if type == 0x03 && size > 0 && size < 128 {
                        let label = String(decoding: r.data[r.position..<end], as: UTF8.self)
                            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        if ["keyflow left hand", "left hand", "lh", "左手"].contains(label) {
                            trackHands[track] = .left
                        }
                        if ["keyflow right hand", "right hand", "rh", "右手"].contains(label) {
                            trackHands[track] = .right
                        }
                    } else if type == 0x51 && size == 3 {
                        let value = try r.int(3)
                        if value > 0 {
                            if let tempo, tempo != value { tempoChange = true }
                            if time < tempoAt {
                                tempoAt = time
                                tempo = value
                            }
                        }
                    } else if type == 0x58 && size >= 2 {
                        let up = try r.int(1)
                        let exponent = try r.int(1)
                        guard (1...16).contains(up), exponent <= 4 else { throw ScoreFailure("MIDI 中包含暂不支持的拍号。") }
                        let down = 1 << exponent
                        if meterKnown && (meter != up || den != down) { throw ScoreFailure("曲中有变拍，请按拍号分别导入。") }
                        meterKnown = true
                        meter = up
                        den = down
                    } else if type == 0x59 && size >= 2 {
                        let key = Int(Int8(bitPattern: UInt8(try r.int(1))))
                        if (-7...7).contains(key), signatures[time] == nil { signatures[time] = key }
                    }
                    r.position = end
                    if type == 0x2F {
                        r.position = limit
                        break
                    }
                } else if status == 0xf0 || status == 0xf7 {
                    let n = try r.variable()
                    r.position += n
                    previous = 0
                } else {
                    guard status < 0xf0 else { throw malformed }
                    previous = status
                    let category = status >> 4
                    let c = status & 0x0f
                    let first = try r.int(1)
                    let second = category == 12 || category == 13 ? 0 : try r.int(1)
                    guard first < 128, second < 128 else { throw malformed }
                    if category == 8 || category == 9 {
                        if c == 9 {
                            drums = true
                        } else {
                            let k = c * 128 + first
                            if let i = held.removeValue(forKey: k) { events[i].end = max(events[i].start + 1, time) }
                            if category == 9 && second > 0 {
                                held[k] = events.count
                                events.append(
                                    Raw(track: track, channel: c, pitch: first, start: time, end: time + ppq))
                                guard events.count <= 50_000 else { throw ScoreFailure("音符过多，请先分段。") }
                            }
                        }
                    }
                }
                guard r.position <= limit else { throw malformed }
            }
            if !held.isEmpty { missing = true }
        }
        guard !events.isEmpty else { throw ScoreFailure("没有找到钢琴音符。已排除通道 10 的打击乐。") }
        let usedTracks = Set(events.map(\.track))
        let trackCount = usedTracks.count
        let named = trackCount <= 2 && Set(usedTracks.compactMap { trackHands[$0] }).count == trackCount
        let channelCount = Set(events.map(\.channel)).count
        let byTrack = trackCount == 2
        let split = byTrack || (trackCount == 1 && channelCount == 2)
        let groups = Dictionary(grouping: events, by: { byTrack ? $0.track : $0.channel })
        let left = groups.keys
            .sorted { a, b in
                let avgA = median(groups[a]!.map { Double($0.pitch) })
                let avgB = median(groups[b]!.map { Double($0.pitch) })
                return avgA == avgB ? a > b : avgA < avgB
            }
            .first
        let units = Double(den) / 4 / Double(ppq)
        // Prefer the coarsest rhythm that explains the onsets. Do not turn a human
        // performance with small deviations into a sea of very short rests.
        let grids = [1, 2, 3, 4, 6, 8, 12, 16, 24, 48]
        let shortest =
            grids.first { g in
                let fits = events.prefix(1500)
                    .filter {
                        let x = Double($0.start) * units * Double(g)
                        return abs(x - x.rounded()) <= min(0.17, 0.025 * Double(g))
                    }
                    .count
                return Double(fits) / Double(min(events.count, 1500)) >= 0.96
            } ?? 48
        let g = Double(shortest)
        var notes = [StaffNote]()
        var seen = Set<String>()
        var quantized = false
        var high = 0.0
        for raw in events {
            let rawT = Double(raw.start) * units
            let exact = named && ppq == ticks
            let t = exact ? rawT.roundedToTick : ((rawT * g).rounded() / g).roundedToTick
            let length = Double(raw.end - raw.start) * units
            let value =
                ([
                    0.0625, 0.125, 1.0 / 6, 0.25, 1.0 / 3, 0.375, 0.5, 2.0 / 3, 0.75, 1.0, 1.5, 2.0, 3.0, 4.0, 6.0,
                    8.0, 12.0, 16.0,
                ] as [Double])
                .min { abs($0 - length) < abs($1 - length) } ?? 1
            let duration =
                exact
                ? length.roundedToTick
                : (abs(value - length) < max(0.05, 0.18 * value)
                    ? value : max(1.0 / 48, (length * 48).rounded() / 48))
                    .roundedToTick
            guard t + duration <= Double(meter * 1400) else { throw ScoreFailure("MIDI 超过 1400 小节，请分段导入。") }
            if abs(t - rawT) > 0.00001 || abs(duration - length) > 0.00001 { quantized = true }
            let low =
                named
                ? trackHands[raw.track] == .left
                : split ? (byTrack ? raw.track : raw.channel) == left : raw.pitch < 60
            let name = "\(t):\(raw.pitch):\(low)"
            guard seen.insert(name).inserted else { continue }
            notes.append(StaffNote(beat: t, key: Target(raw.pitch, 0, duration), hand: low ? .left : .right))
            high = max(high, t + duration)
        }
        let bars = max(1, Int(ceil((high - 0.00001) / Double(meter))))
        let bpm = Lesson.initialPracticeTempo
        var lesson = Lesson(
            title: String(title.prefix(140)), caption: "MIDI · \(bars) 小节 · \(notes.count) 个音", tempo: bpm,
            targets: [])
        lesson.referenceID = UUID().uuidString
        lesson.meter = meter
        lesson.denominator = den
        if let tempo, tempoAt <= (events.map(\.start).min() ?? 0) {
            lesson.adoptTempo(.init(source: .midi, value: 60_000_000 / Double(tempo)))
        } else if tempo != nil {
            tempoChange = true
        }
        lesson.keySignature = signatures[0] ?? 0
        var changes = [KeyChange]()
        for (tick, key) in signatures.sorted(by: { $0.key < $1.key }) where tick > 0 {
            let beat = (Double(tick) * units).roundedToTick
            let bar = Int(beat) / meter + 1
            guard bar <= bars, key != (changes.last?.fifths ?? lesson.keySignature) else { continue }
            let offset = beat - Double((bar - 1) * meter)
            changes.append(.init(bar: bar, fifths: key, offset: offset == 0 ? nil : offset))
        }
        lesson.keyChanges = changes.isEmpty ? nil : changes
        lesson.engraved = notes.sorted(by: StaffNote.order)
        lesson.barCount = bars
        lesson.warnings = named ? [] : [split ? "按两条声部的音域分手，请核对交叉处。" : "按中央 C 划分左右手，可在校对时改手。"]
        if quantized { lesson.warnings.append("为方便读谱，对齐了相近的拍点和时值，原文件保留。") }
        if missing { lesson.warnings.append("部分按键缺少松键信息，已暂按一个四分音符处理。") }
        if tempoChange { lesson.warnings.append("示范使用起始速度。") }
        if drums { lesson.warnings.append("未导入通道 10 的打击乐。") }
        if notes.contains(where: { !(36...96).contains($0.pitch) }) { lesson.warnings.append("有音符超出琴的默认 61 键范围。") }
        return lesson
    }

    private struct Event {
        var tick: Int
        var order: Int
        var data: [UInt8]
        init(_ tick: Int, _ order: Int, _ data: [UInt8]) {
            self.tick = max(0, tick)
            self.order = order
            self.data = data
        }
    }
    private static func big(_ v: Int, _ count: Int) -> [UInt8] {
        (0..<count).reversed().map { UInt8(truncatingIfNeeded: v >> ($0 * 8)) }
    }
    private static func vlq(_ value: Int) -> [UInt8] {
        var v = cap(value, 0, 0x0fff_ffff)
        var data = [UInt8(v & 127)]
        while v >= 128 {
            v >>= 7
            data.insert(UInt8(v & 127) | 0x80, at: 0)
        }
        return data
    }
    private static let ticks = 10080
    private static func header(_ tracks: [[Event]]) -> Data {
        var output =
            Array("MThd".utf8) + big(6, 4) + big(tracks.count > 1 ? 1 : 0, 2) + big(tracks.count, 2) + big(ticks, 2)
        for track in tracks {
            var buffer = [UInt8]()
            var t = 0
            for e in track.sorted(by: { $0.tick == $1.tick ? $0.order < $1.order : $0.tick < $1.tick }) {
                buffer += vlq(e.tick - t)
                buffer += e.data
                t = e.tick
            }
            buffer += [0, 255, 47, 0]
            output += Array("MTrk".utf8) + big(buffer.count, 4) + buffer
        }
        return Data(output)
    }
    private static func meta(_ bpm: Double, _ meter: Int, _ denominator: Int) -> [Event] {
        let micros = cap(Int((60_000_000 / bpm).rounded()), 1, 0xffffff)
        let exp = Int(log2(Double(denominator)))
        return [
            Event(0, 0, [255, 0x51, 3] + big(micros, 3)),
            Event(0, 1, [255, 0x58, 4, UInt8(meter), UInt8(exp), denominator == 8 && meter % 3 == 0 ? 36 : 24, 8]),
        ]
    }
    static func score(_ lesson: Lesson) -> Data {
        let perBeat = Double(ticks) * 4 / Double(lesson.denominator)
        var tracks = [meta(Double(lesson.tempo) * 4 / Double(lesson.denominator), lesson.meter, lesson.denominator)]
        // The key is a change on the shared clock, not a property of
        // whichever note or track happened to be read last.
        let route = PlaybackRoute(lesson)
        var signatures = [Int: Int]()
        for change in route.signatures(lesson) {
            signatures[Int((change.at * perBeat).rounded())] = change.fifths
        }
        for (tick, value) in signatures {
            tracks[0].append(Event(tick, 2, [0xff, 0x59, 2, UInt8(truncatingIfNeeded: value), 0]))
        }
        for hand in [Hand.right, .left] {
            var events = [Event]()
            let ch: UInt8 = hand == .right ? 0 : 1
            let notes = lesson.measured(lesson.playable(hand))
            var next = [Int: Int]()
            for attack in route.attacks(lesson, notes: notes).reversed() {
                let start = Int((attack.at * perBeat).rounded())
                let stop = Int(((attack.at + attack.held(forMIDI: true)) * perBeat).rounded())
                let end = max(start + 1, min(stop, next[attack.pitch] ?? stop))
                next[attack.pitch] = start
                events.append(Event(start, 3, [0x90 | ch, UInt8(attack.pitch), 84]))
                events.append(Event(end, 2, [0x80 | ch, UInt8(attack.pitch), 0]))
            }
            for sign in route.pedals(lesson, seconds: perBeat) where !events.isEmpty {
                events.append(Event(Int(sign.time.rounded()), 1, [0xB0 | ch, 64, sign.down ? 127 : 0]))
            }
            if !events.isEmpty {
                let name = Array((hand == .left ? "Keyflow Left Hand" : "Keyflow Right Hand").utf8)
                events.append(Event(0, 0, [0xFF, 0x03, UInt8(name.count)] + name))
                tracks.append(events)
            }
        }
        if let credit = lesson.mutopia {
            let text = Array(credit.attribution.utf8)
            tracks[0].append(Event(0, 0, [0xff, 0x01] + vlq(text.count) + text))
        }
        return header(tracks)
    }
    static func performance(_ a: Attempt) -> Data {
        // Real seconds, original attacks, releases, channels and CC64, no quantization.
        let tempo = Double(cap(a.speed ?? 100, 15, 595)) * a.grid.quarterUnits
        let unit = Double(ticks) * tempo / 60
        var events = meta(tempo, a.grid.beatCount, a.grid.denominator)
        var channels = Set<UInt8>()
        for h in a.hits {
            let ch = UInt8(cap((h.channel ?? 1) - 1, 0, 15))
            let p = UInt8(cap(h.pitch, 0, 127))
            channels.insert(ch)
            let start = Int((h.time * unit).rounded())
            let end = max(start + 1, Int(((h.time + h.duration) * unit).rounded()))
            events.append(Event(start, 4, [0x90 | ch, p, UInt8(cap(h.velocity ?? 85, 1, 127))]))
            events.append(Event(end, 3, [0x80 | ch, p, 0]))
        }
        for c in channels.sorted() {
            for p in a.pedals {
                events.append(Event(Int((p.time * unit).rounded()), 2, [0xB0 | c, 64, p.down ? 127 : 0]))
            }
            if a.pedals.last?.down == true {
                events.append(Event(Int((a.duration * unit).rounded()) + 1, 5, [0xB0 | c, 64, 0]))
            }
        }
        return header([events])
    }
}
