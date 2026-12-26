import Foundation
import zlib

struct ScoreFailure: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
    init(_ reason: String) { self.reason = reason }
}

private final class Node {
    var tag: String, value = ""
    var fields: [String: String]
    var children = [Node]()
    init(_ name: String, _ fields: [String: String] = [:]) {
        tag = name
        self.fields = fields
    }
    var text: String { value.trimmingCharacters(in: .whitespacesAndNewlines) }
    func one(_ tag: String) -> Node? { children.first { $0.tag == tag } }
    func all(_ tag: String) -> [Node] { children.filter { $0.tag == tag } }
    func field(_ tag: String) -> String? { one(tag)?.text }
    func num(_ tag: String) -> Int? { field(tag).flatMap { Int($0) } }
    func dec(_ tag: String) -> Double? { field(tag).flatMap { Double($0) }.flatMap { $0.isFinite ? $0 : nil } }
}
extension Node {
    fileprivate var notePitch: (pitch: Int, spelling: String, accidental: Int)? {
        guard let pitch = one("pitch"), let letter = pitch.field("step"), let natural = ScoreCodec.pitchTable[letter],
            let oct = pitch.num("octave"), (-1...9).contains(oct)
        else { return nil }
        let alt = Int(cap(pitch.dec("alter") ?? 0, -2, 2).rounded())
        let p = (oct + 1) * 12 + natural + alt
        return (0...127).contains(p) ? (p, letter, alt) : nil
    }
    fileprivate var measuredMark: Tremolo? {
        guard let mark = all("notations").flatMap({ $0.all("ornaments") }).compactMap({ $0.one("tremolo") }).first,
            let kind = Tremolo.Kind(rawValue: mark.fields["type"] ?? "single"), let count = Int(mark.text)
        else { return nil }
        let sign = Tremolo(kind: count == 0 ? .unmeasured : kind, strokes: count)
        return sign.valid ? sign : nil
    }
    fileprivate var signs: NoteSymbols {
        var value = NoteSymbols()
        value.tremolo = measuredMark
        for notation in all("notations") {
            for item in notation.children {
                switch item.tag {
                case "arpeggiate": value.signs.insert(.arpeggiate)
                case "fermata": value.signs.insert(item.fields["type"] == "inverted" ? .invertedFermata : .fermata)
                case "slur":
                    if let kind = SlurEnd.Kind(rawValue: item.fields["type"] ?? "") {
                        value.slurs.append(
                            SlurEnd(
                                kind: kind, number: cap(Int(item.fields["number"] ?? "") ?? 1, 1, 1023),
                                above: item.fields["placement"].map { $0 == "above" }))
                    }
                case "ornaments", "articulations":
                    for glyph in item.children {
                        if let sign = ScoreSign(rawValue: glyph.tag) { value.signs.insert(sign) }
                        if glyph.tag == "wavy-line" {
                            if item.one("trill-mark") != nil || glyph.fields["type"] == "start" {
                                value.signs.insert(.trill)
                            }
                            if glyph.fields["type"] == "start" { value.signs.insert(.trembleStart) }
                            if glyph.fields["type"] == "stop" { value.signs.insert(.trembleEnd) }
                        }
                    }
                default: break
                }
            }
        }
        return value
    }
}
/// MusicXML stores sounding time, metrical scaling and engraving separately.
/// Track brackets independently for each part, staff and voice. Chord members
/// share the attack's markings and never advance an implicit group twice.
private struct XMLRhythmReader {
    private var serial = 0
    private var active = [Int: [TupletMark]]()
    private var previous = [Int: Rhythm]()
    private struct Pending {
        var group: TupletMark
        var remaining: Double
        var end: Double
        var first: Int
        var last: Int
    }
    private var implicit = [Int: Pending]()
    private var incomplete = Set<Int>()
    private(set) var uncertain = Set<Int>()
    private var openingBars = [Int: Int]()

    private mutating func interrupted(_ value: Pending?) {
        guard let value else { return }
        incomplete.insert(value.group.id)
        uncertain.formUnion(value.first...value.last)
    }

    mutating func finish(notes: inout [StaffNote], rests: inout [RestMark]) -> Set<Int> {
        uncertain.formUnion(openingBars.values)
        for v in implicit.values { interrupted(v) }
        // Remove only an unconfirmed inference, including the other chord
        // members and rests. Leave the scale, elapsed time and any explicit
        // bracket intact. Exporting a synthetic start with no end would
        // absorb the following ordinary notes when the file was reopened.
        if !incomplete.isEmpty {
            func clean(_ rhythm: inout Rhythm?) {
                if rhythm?.groups.contains(where: { incomplete.contains($0.id) }) == true {
                    rhythm?.groups.removeAll { incomplete.contains($0.id) }
                }
            }
            for i in notes.indices { clean(&notes[i].rhythm) }
            for i in rests.indices { clean(&rests[i].rhythm) }
        }
        return uncertain
    }

    mutating func read(
        _ node: Node, track: Int, bar: Int, beat: Double, duration: Double,
        denominator: Int, divisions: Double, chord: Bool
    ) -> Rhythm {
        let elapsed: QuarterSpan
        if let ticks = node.num("duration"), (1...1_000_000_000).contains(ticks),
            divisions.rounded() == divisions,
            abs(Double(ticks) / divisions - duration * 4 / Double(denominator)) < 0.00001
        {
            elapsed = QuarterSpan(ticks, Int(divisions))
        } else {
            elapsed = QuarterSpan(beats: duration, in: denominator)
        }
        var r = Rhythm(
            unit: node.field("type").flatMap(NoteUnit.init(rawValue:)),
            dots: min(3, node.all("dot").count), elapsed: elapsed)
        if let m = node.one("time-modification") {
            let scale = TupletRatio(m.num("actual-notes") ?? 0, m.num("normal-notes") ?? 0)
            if scale.valid { r.modification = scale } else { uncertain.insert(bar) }
            r.normalUnit = m.field("normal-type").flatMap(NoteUnit.init(rawValue:))
            r.normalDots = min(3, m.all("normal-dot").count)
        }
        if r.unit == nil {
            let q = elapsed.quarters * Double(r.modification?.actual ?? 1) / Double(r.modification?.normal ?? 1)
            if let (unit, dots) = NoteUnit.matching(quarters: q) {
                r.unit = unit
                r.dots = dots
            }
        }
        if let value = node.field("stem"), value == "up" || value == "down" { r.stemUp = value == "up" }
        for beam in node.all("beam") {
            let level = Int(beam.fields["number"] ?? "1") ?? 1
            guard (1...8).contains(level), r.beam(level) == nil,
                let kind = BeamMark.Kind(rawValue: beam.text.lowercased())
            else { continue }
            r.beams.append(.init(level: level, kind: kind))
        }
        let marks = node.all("notations").flatMap { $0.all("tuplet") }
        if chord, let lead = previous[track], marks.isEmpty {
            r.groups = lead.groups
            if r.modification == nil { r.modification = lead.modification }
            if r.beams.isEmpty { r.beams = lead.beams }
            if r.stemUp == nil { r.stemUp = lead.stemUp }
            return r
        }
        // A double-note tremolo has two written notes in the time of
        // one. The 2:1 factor belongs to sounding time, not a tuplet.
        var grouping = r.modification
        let paired = node.measuredMark?.paired == true
        if paired { grouping = grouping?.withoutTremolo }
        var groups = active[track] ?? []
        for mark in marks where mark.fields["type"] == "start" {
            let number = cap(Int(mark.fields["number"] ?? "1") ?? 1, 1, 16)
            if let old = groups.firstIndex(where: { $0.number == number }) {
                uncertain.insert(bar)
                groups.remove(at: old)
            }
            let shown = mark.one("tuplet-actual")?.num("tuplet-number")
            var normal = mark.one("tuplet-normal")?.num("tuplet-number") ?? grouping?.normal
            if let shown, (1...64).contains(shown), let scale = grouping,
                mark.one("tuplet-normal") == nil, (shown * scale.normal) % scale.actual == 0
            {
                normal = shown * scale.normal / scale.actual
            }
            if normal == nil, let shown, (1...64).contains(shown), let nominal = r.writtenQuarters {
                let count = Double(shown) * elapsed.quarters / nominal
                if abs(count - count.rounded()) < 0.0001 { normal = Int(count.rounded()) }
            }
            let ratio = TupletRatio(shown ?? grouping?.actual ?? 0, normal ?? 0)
            guard ratio.valid else {
                uncertain.insert(bar)
                continue
            }
            serial += 1
            var group = TupletMark(id: serial, number: number, ratio: ratio, start: true, evidence: .musicXML)
            group.bracket = mark.fields["bracket"].map { $0 == "yes" }
            group.above = mark.fields["placement"].map { $0 == "above" }
            group.display = mark.fields["show-number"].flatMap(TupletMark.NumberStyle.init(rawValue:)) ?? .actual
            openingBars[group.id] = bar
            groups.append(group)
        }
        for mark in marks where mark.fields["type"] == "stop" {
            let number = Int(mark.fields["number"] ?? "1") ?? 1
            guard let i = groups.firstIndex(where: { $0.number == number }) else {
                uncertain.insert(bar)
                continue
            }
            groups[i].stop = true
            openingBars.removeValue(forKey: groups[i].id)
        }
        active[track] = groups.filter { !$0.stop }
            .map {
                var g = $0
                g.start = false
                return g
            }
        let prior = implicit.removeValue(forKey: track)
        if !groups.isEmpty {
            r.groups = groups
            interrupted(prior)
            if r.modification == nil && groups.count == 1 { r.modification = groups[0].ratio }
        } else if let scale = grouping, let unit = r.normalUnit ?? r.unit, let nominal = r.writtenQuarters,
            scale.actual != scale.normal && marks.isEmpty
        {
            // A time-modification without bracket tags still gives the written
            // number. Accumulate written units, not the number of noteheads.
            var pending = prior
            if pending?.group.ratio != scale || abs((pending?.end ?? -1) - beat) > 0.0001 {
                interrupted(pending)
                serial += 1
                let base = unit.duration(dots: r.normalUnit != nil ? r.normalDots : r.dots).quarters
                let group = TupletMark(id: serial, ratio: scale, start: true, evidence: .modification)
                pending = Pending(
                    group: group, remaining: Double(scale.actual) * base, end: beat, first: bar, last: bar)
            }
            if var value = pending {
                value.last = bar
                value.remaining -= paired ? nominal / 2 : nominal
                value.end = beat + duration
                value.group.stop = abs(value.remaining) < 0.0001
                if value.remaining < -0.0001 { interrupted(value) }
                r.groups = [value.group]
                value.group.start = false
                implicit[track] = value.remaining > 0.0001 ? value : nil
            }
        } else {
            interrupted(prior)
        }
        previous[track] = r
        return r
    }
}

private final class XMLTree: NSObject, XMLParserDelegate {
    var stack = [Node("root")]
    var count = 0
    static func read(_ data: Data) throws -> Node {
        guard !data.isEmpty && data.count <= ScoreCodec.limit else { throw ScoreFailure("电子谱为空或太大，请分段导入。") }
        guard data.range(of: Data("<!ENTITY".utf8)) == nil else { throw ScoreFailure("这份文件包含不受支持的外部定义。") }
        let tree = XMLTree()
        let parser = XMLParser(data: data)
        parser.delegate = tree
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        guard parser.parse(), tree.stack.count == 1, let root = tree.stack.first?.children.first else {
            throw ScoreFailure("无法解析 MusicXML，请确认文件完整。")
        }
        return root
    }
    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
        attributes fields: [String: String]
    ) {
        count += 1
        if count > 580000 || stack.count > 80 {
            parser.abortParsing()
            return
        }
        let n = Node(name, fields)
        stack.last?.children.append(n)
        stack.append(n)
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if stack.count > 1 { stack.removeLast() }
    }
    func parser(_ parser: XMLParser, foundCharacters text: String) {
        if (stack.last?.value.count ?? 0) < 16384 { stack.last?.value += text }
    }
    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        stack.last?.value += String(decoding: data, as: UTF8.self)
    }
}

/// Read only the declared score from MXL. Never extract paths or execute external archive tools.
struct MXLReader {
    struct Entry {
        var name: String
        var method: Int
        var compressed: Int
        var size: Int
        var offset: Int
        var checksum: UInt32
    }
    let bytes: [UInt8]
    var files = [Entry]()
    func int(_ i: Int, _ n: Int = 2) -> Int {
        if i < 0 || i + n > bytes.count { return -1 }
        var v = 0
        for j in 0..<n { v |= Int(bytes[i + j]) << (8 * j) }
        return v
    }
    static var failure: ScoreFailure { ScoreFailure("压缩电子谱无法读取，请尝试导出未压缩的 .musicxml 文件。") }
    init(_ data: Data) throws {
        guard data.count >= 22 && data.count <= ScoreCodec.limit else { throw Self.failure }
        bytes = [UInt8](data)
        var end = bytes.count - 22
        while end > max(0, bytes.count - 65558) && int(end, 4) != 0x0605_4b50 { end -= 1 }
        guard int(end, 4) == 0x0605_4b50 else { throw Self.failure }
        let n = int(end + 10)
        var next = int(end + 16, 4)
        guard n > 0 && n <= 2048 && next >= 0 else { throw Self.failure }
        for _ in 0..<n {
            guard next + 46 <= end && int(next, 4) == 0x0201_4b50 else { throw Self.failure }
            let length = int(next + 28)
            let start = next + 46
            guard start + length <= bytes.count else { throw Self.failure }
            let name = String(decoding: bytes[start..<start + length], as: UTF8.self)
            files.append(
                Entry(
                    name: name, method: int(next + 10), compressed: int(next + 20, 4), size: int(next + 24, 4),
                    offset: int(next + 42, 4), checksum: UInt32(int(next + 16, 4))))
            next = start + length + int(next + 30) + int(next + 32)
        }
    }
    func load(_ entry: Entry) throws -> Data {
        let i = entry.offset
        guard
            i >= 0 && i + 30 <= bytes.count && int(i, 4) == 0x0403_4b50 && entry.compressed > 0 && entry.size > 0
                && entry.size <= ScoreCodec.limit
        else { throw Self.failure }
        let at = i + 30 + int(i + 26) + int(i + 28)
        guard at + entry.compressed <= bytes.count else { throw Self.failure }
        var out = Data(count: entry.size)
        if entry.method == 0 {
            guard entry.size == entry.compressed else { throw Self.failure }
            out = Data(bytes[at..<at + entry.size])
        } else if entry.method == 8 {
            var stream = z_stream()
            guard inflateInit2_(&stream, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
                throw Self.failure
            }
            defer { inflateEnd(&stream) }
            let status = bytes.withUnsafeBufferPointer { src in
                out.withUnsafeMutableBytes { dest -> Int32 in
                    stream.next_in = UnsafeMutablePointer(mutating: src.baseAddress!.advanced(by: at))
                    stream.avail_in = UInt32(entry.compressed)
                    stream.next_out = dest.bindMemory(to: UInt8.self).baseAddress
                    stream.avail_out = UInt32(entry.size)
                    return inflate(&stream, Z_FINISH)
                }
            }
            guard status == Z_STREAM_END && stream.total_out == entry.size else { throw Self.failure }
        } else {
            throw Self.failure
        }
        let sum = out.withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, UInt32(entry.size)) }
        guard UInt32(sum) == entry.checksum else { throw Self.failure }
        return out
    }
    func payload() throws -> Data {
        if let container = files.first(where: { $0.name == "META-INF/container.xml" }),
            let root = try? XMLTree.read(load(container)),
            let path = root.one("rootfiles")?.one("rootfile")?.fields["full-path"],
            let entry = files.first(where: { $0.name == path })
        {
            return try load(entry)
        }
        guard
            let e = files.first(where: {
                !$0.name.hasPrefix("META-INF/")
                    && ($0.name.lowercased().hasSuffix(".xml") || $0.name.lowercased().hasSuffix(".musicxml"))
            })
        else { throw Self.failure }
        return try load(e)
    }
}
enum ScoreCodec {
    static let limit = 36 * 1024 * 1024
    static let pitchTable = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
    /// The optical engine sometimes separates a single system at a page break
    /// into two single-staff parts. Only rejoin complementary G/F fragments
    /// that never play alongside the piano. Real ensemble imports stay intact.
    private static func splitStaves(primary: Node, others: [Node]) -> Set<Int> {
        guard others.count == 2 else { return [] }
        let main = primary.all("measure")
        let parts = others.map { $0.all("measure") }
        for (i, rows) in parts.enumerated() {
            guard rows.count == main.count,
                rows.first?.one("attributes")?.one("clef")?.field("sign") == (i == 0 ? "G" : "F"),
                !rows.contains(where: { ($0.one("attributes")?.num("staves") ?? 1) > 1 })
            else { return [] }
        }
        var active = Set<Int>()
        var both = false
        for i in main.indices {
            let playing = parts.map { $0[i].children.contains { $0.one("pitch") != nil } }
            guard playing.contains(true) else { continue }
            guard main[i].children.allSatisfy({ $0.tag != "note" || $0.one("rest")?.fields["measure"] == "yes" }),
                parts.allSatisfy({ $0[i].fields["number"] == main[i].fields["number"] })
            else { return [] }
            if playing.allSatisfy({ $0 }) { both = true }
            active.insert(i)
        }
        return both ? active : []
    }
    static func readFile(_ url: URL, title: String? = nil, optical: Bool = false) throws -> Lesson {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let fallback = title ?? url.deletingPathExtension().lastPathComponent
        guard data.count <= limit else { throw ScoreFailure("文件过大，请先按乐章拆分。") }
        if data.starts(with: Data("MThd".utf8)) { return try MIDIFile.read(data, title: fallback) }
        let raw = data.starts(with: [80, 75]) ? try MXLReader(data).payload() : data
        return try musicXML(raw, title: fallback, optical: optical)
    }
    static func musicXML(_ bytes: Data, title: String, optical: Bool = false) throws -> Lesson {
        let doc = try XMLTree.read(bytes)
        guard doc.tag == "score-partwise" else { throw ScoreFailure("需要按声部组织的 MusicXML（score-partwise）。") }
        let all = doc.all("part")
        guard !all.isEmpty else { throw ScoreFailure("这份乐谱没有可用声部。") }
        var warnings = [String]()
        var badBars = Set<Int>()
        func warn(_ reason: String) { if !warnings.contains(reason) { warnings.append(reason) } }
        let pair = all.first { p in
            p.all("measure").prefix(4).contains { m in (m.one("attributes")?.num("staves") ?? 0) >= 2 }
        }
        let parts: [Node]
        var split = Set<Int>()
        if let pair {
            let others = all.filter { $0 !== pair }
            if optical {
                split = splitStaves(primary: pair, others: others)
            }
            if !split.isEmpty {
                // Preserve divisions, backup and voices independently for each
                // of the two fragments. Skip the empty grand-staff placeholders.
                parts = [pair] + others
                warn("有 \(split.count) 个小节的双手被分成两个声部，已按谱表顺序还原。")
            } else {
                parts = [pair]
                if !others.isEmpty { warn("已选含双行谱的钢琴声部，其余声部未导入。") }
            }
        } else {
            parts = Array(all.prefix(2))
            if all.count > 2 { warn("共有 \(all.count) 个声部，已选前两个作为左右手。") }
        }
        var notes = [StaffNote]()
        var rests = [RestMark]()
        var shortBars = [ShortBar]()
        var keyChanges = [KeyChange]()
        var navigation = [NavigationMark]()
        var changes = [ClefChange]()
        var pedals = [PedalSign]()
        var bars = 0
        var meter = 4
        var den = 4
        var fifths = 0
        var tempoMark: TempoMark?
        var tempoWord: String?
        var practice = doc.one("identification")?.one("miscellaneous")?.all("miscellaneous-field")
            .first(where: { $0.fields["name"] == "KeyflowPracticeTempo" }).flatMap { Int($0.text) }
        let first = parts.first?.one("measure")?.one("attributes")
        if let time = first?.one("time") {
            meter = time.num("beats") ?? 4
            den = time.num("beat-type") ?? 4
        } else {
            warn("未读到拍号，先按 4/4 处理。")
        }
        guard (1...16).contains(meter), [1, 2, 4, 8, 16].contains(den) else {
            throw ScoreFailure("暂不支持这个拍号，请选取常规拍号的乐段。")
        }
        fifths = cap(first?.one("key")?.num("fifths") ?? 0, -7, 7)
        var scrollPage = 1
        var pageStarts = [1]
        var timing = XMLRhythmReader()
        for (pi, part) in parts.enumerated() {
            let measures = part.all("measure")
            guard measures.count <= 1400 else { throw ScoreFailure("小节太多，请按乐章拆分。") }
            bars = max(bars, measures.count)
            var divisions = 1.0
            var clef = "G"
            var staffCount = 1
            var waiting = [Int: [GraceNote]]()
            var lastRegular = [Int: Int]()
            func owner(_ staff: Int) -> Hand {
                if !split.isEmpty && pi > 0 { return pi == 1 ? .right : .left }
                if staffCount > 1 || staff > 1 { return staff > 1 ? .left : .right }
                if parts.count == 2 { return pi == 0 ? .right : .left }
                return clef == "F" ? .left : .right
            }
            for (mi, m) in measures.enumerated() {
                let bar = mi + 1
                let base = Double(mi * meter)
                var cursor = 0.0
                var previous = 0.0
                var maximum = 0.0
                let from = notes.count
                let restFrom = rests.count
                let pedalFrom = pedals.count
                let clefFrom = changes.count
                let keyFrom = keyChanges.count
                let enabled = split.isEmpty || (pi == 0) != split.contains(mi)
                for node in m.children {
                    if !enabled && node.tag != "attributes" && !(pi == 0 && node.tag == "print") { continue }
                    let units = Double(den) / (divisions * 4.0)
                    func duration() -> Double {
                        if let v = node.dec("duration"), v > 0 && v < 1e9 { return min(128, v * units) }
                        let byType = [
                            "whole": 4.0, "half": 2.0, "quarter": 1.0, "eighth": 0.5, "16th": 0.25, "32nd": 0.125,
                            "64th": 0.0625,
                        ]
                        if let s = node.field("type"), let q = byType[s] {
                            let dots = min(3, node.all("dot").count)
                            let ratio = node.one("time-modification")
                            let normal = cap(ratio?.num("normal-notes") ?? 1, 1, 64)
                            let actual = cap(ratio?.num("actual-notes") ?? 1, 1, 64)
                            return q * Double(den) / 4 * (2 - pow(0.5, Double(dots))) * Double(normal)
                                / Double(actual)
                        }
                        if node.one("rest")?.fields["measure"] == "yes" { return Double(meter) }
                        return 0
                    }
                    switch node.tag {
                    case "attributes":
                        if let d = node.dec("divisions"), (1...1_000_000).contains(d) { divisions = d }
                        if let k = node.one("clef")?.field("sign") { clef = k }
                        if let sc = node.num("staves") { staffCount = sc }
                        if pi > 0 && !enabled { continue }
                        for key in node.all("clef") {
                            guard let value = StaffClef(rawValue: key.field("sign") ?? "") else { continue }
                            let which = Int(key.fields["number"] ?? "") ?? 1
                            changes.append(
                                ClefChange(beat: (base + cursor).roundedToTick, hand: owner(which), clef: value))
                        }
                        if let time = node.one("time"), let a = time.num("beats"), let b = time.num("beat-type"),
                            a != meter || b != den
                        {
                            throw ScoreFailure("第 \(bar) 小节开始变拍。为避免错位，请按拍号分段导入。")
                        }
                        if let f = node.one("key")?.num("fifths"), f != (keyChanges.last?.fifths ?? fifths), pi == 0 {
                            keyChanges.append(
                                KeyChange(
                                    bar: bar, fifths: cap(f, -7, 7), offset: cursor > 0 ? cursor.roundedToTick : nil))
                        }
                    case "print":
                        if pi == 0 && mi > 0 && node.fields["new-page"] == "yes" {
                            scrollPage += 1
                            pageStarts.append(bar)
                        }
                    case "backup": cursor = max(0, cursor - duration())
                    case "forward":
                        cursor += duration()
                        maximum = max(maximum, cursor)
                    case "direction", "sound":
                        let sound = node.tag == "sound" ? node : node.one("sound")
                        let location = cursor + (node.dec("offset") ?? 0) * units
                        navigation += node.roadSigns(bar: bar, offset: location, meter: meter)
                        for d in node.all("direction-type") {
                            if let pedal = d.one("pedal"),
                                let kind = PedalSign.Kind(rawValue: pedal.fields["type"] ?? "")
                            {
                                let beat = cap(
                                    base + cursor + (node.dec("offset") ?? 0) * units, base, base + Double(meter))
                                pedals.append(
                                    PedalSign(
                                        beat: beat.roundedToTick, kind: kind, line: pedal.fields["line"] == "yes"))
                            }
                        }
                        let directions = node.all("direction-type")
                        let words = directions.flatMap { $0.all("words") }.map(\.text)
                        if bar == 1, tempoWord == nil { tempoWord = words.compactMap(TempoMark.term).first }
                        var display: TempoMark?
                        for metronome in directions.compactMap({ $0.one("metronome") }) {
                            guard let number = metronome.dec("per-minute"), let name = metronome.field("beat-unit"),
                                let unit = NoteUnit(rawValue: name), metronome.all("beat-unit").count == 1
                            else { continue }
                            let t = TempoMark(
                                source: .metronome, value: number, unit: unit,
                                dots: metronome.all("beat-unit-dot").count)
                            if t.valid {
                                display = t
                                break
                            }
                        }
                        let playback = sound?.fields["tempo"].flatMap(Double.init)
                            .map { TempoMark(source: .sound, value: $0) }.flatMap { $0.valid ? $0 : nil }
                        if let display, let playback, abs(display.quarterRate - playback.value) > 1 {
                            warn("速度标记和文件播放速度不同，按谱面标记示范。")
                        }
                        if let mark = display ?? playback {
                            if words == ["Keyflow"] && display == nil {
                                // Older releases exported a practice rate as a <sound>.
                                if practice == nil { practice = mark.practice(denominator: den) }
                            } else if bar == 1
                                && (tempoMark == nil || (tempoMark?.source == .sound && display != nil))
                            {
                                tempoMark = mark
                            } else if tempoMark == nil || abs(tempoMark!.quarterRate - mark.quarterRate) > 1 {
                                warn("乐谱有中途变速。示范保持选定的起始速度。")
                            }
                        }
                    case "note":
                        let staff = node.num("staff") ?? 1
                        let hand = owner(staff)
                        let voice = cap(node.num("voice") ?? 1, 1, 99)
                        let track = voice + (hand == .left ? 100 : 0)
                        if let grace = node.one("grace") {
                            if let data = node.notePitch {
                                let after =
                                    grace.fields["steal-time-previous"] != nil || cursor >= Double(meter) - 0.00001
                                let curves = node.signs.slurs
                                let item = GraceNote(
                                    pitch: data.pitch, slash: grace.fields["slash"] == "yes", after: after,
                                    flags: ["quarter": 0, "16th": 2, "32nd": 3, "64th": 4, "128th": 5, "256th": 6][
                                        node.field("type") ?? ""] ?? 1,
                                    spelling: data.spelling, accidental: data.accidental,
                                    showAccidental: node.one("accidental") != nil,
                                    finger: node.one("notations")?.one("technical")?.num("fingering"),
                                    slurs: curves.isEmpty ? nil : curves)
                                if after, let index = lastRegular[track] {
                                    notes[index].changeSymbols { $0.graces.append(item) }
                                } else {
                                    waiting[track, default: []].append(item)
                                }
                            }
                            continue
                        }
                        let d = duration()
                        if d <= 0 {
                            badBars.insert(bar)
                            continue
                        }
                        let chord = node.one("chord") != nil
                        if !chord {
                            previous = cursor
                            cursor += d
                        }
                        let onset = previous
                        maximum = max(maximum, onset + d)
                        if onset >= Double(meter) - 0.00001 {
                            badBars.insert(bar)
                            continue
                        }
                        let t = (base + onset).roundedToTick
                        let rhythm = timing.read(
                            node, track: pi * 1000 + track, bar: bar,
                            beat: t, duration: d, denominator: den, divisions: divisions, chord: chord)
                        var symbols = node.signs
                        if symbols.tremolo?.kind == .unmeasured { warn("含无定量震音。保留记号，示范按写出的时值持音，可在校对中指定轮指速度。") }
                        if symbols.tremolo != nil && (node.one("tie") != nil || !waiting[track, default: []].isEmpty)
                        {
                            badBars.insert(bar)
                        }
                        if let rest = node.one("rest") {
                            let mark: Bool? =
                                symbols.signs.contains(.fermata)
                                ? true : symbols.signs.contains(.invertedFermata) ? false : nil
                            rests.append(
                                RestMark(
                                    beat: t, length: d.roundedToTick, hand: hand, voice: voice, fermata: mark,
                                    hidden: node.fields["print-object"] == "no" ? true : nil,
                                    fullBar: rest.fields["measure"] == "yes" ? true : nil, rhythm: rhythm))
                            continue
                        }
                        guard let (p, letter, alt) = node.notePitch else {
                            badBars.insert(bar)
                            continue
                        }
                        let f = cap(node.one("notations")?.one("technical")?.num("fingering") ?? 0, 0, 5)
                        let ties = node.all("tie") + (node.one("notations")?.all("tied") ?? [])
                        var n = StaffNote(beat: t, key: Target(p, f, d.roundedToTick), hand: hand)
                        n.tieIn = ties.contains { $0.fields["type"] == "stop" || $0.fields["type"] == "continue" }
                        n.tieOut = ties.contains { $0.fields["type"] == "start" || $0.fields["type"] == "continue" }
                        n.spelling = letter
                        n.accidental = alt
                        n.printedAccidental = node.one("accidental") == nil ? nil : true
                        if ["natural-sharp", "natural-flat"].contains(node.field("accidental")) {
                            n.cancelBeforeAlteration = true
                        }
                        n.voice = voice
                        n.rhythm = rhythm
                        symbols.graces = waiting.removeValue(forKey: track) ?? []
                        if !symbols.isEmpty { n.symbols = symbols }
                        lastRegular[track] = notes.count
                        notes.append(n)
                    case "barline":
                        navigation += node.roadSigns(bar: bar, offset: cursor, meter: meter)
                    default: break
                    }
                }
                if !enabled { continue }
                if maximum < Double(meter) - 0.003 && maximum > 0 && mi == 0 {
                    let shift = (Double(meter) - maximum).roundedToTick
                    for j in from..<notes.count { notes[j].beat += shift }
                    for j in restFrom..<rests.count { rests[j].beat += shift }
                    for j in pedalFrom..<pedals.count { pedals[j].beat += shift }
                    for j in clefFrom..<changes.count where changes[j].beat > 0 { changes[j].beat += shift }
                    for j in keyFrom..<keyChanges.count where keyChanges[j].offset != nil {
                        keyChanges[j].offset = (keyChanges[j].offset ?? 0) + shift
                    }
                    if pi == 0 { shortBars.append(ShortBar(bar: bar, beats: maximum.roundedToTick, pickup: true)) }
                    warn("开头不足一小节，按弱起对齐。")
                } else if maximum > 0 && maximum < Double(meter) - 0.003 && m.fields["implicit"] == "yes" {
                    if pi == 0 { shortBars.append(ShortBar(bar: bar, beats: maximum.roundedToTick, pickup: false)) }
                } else if abs(maximum - Double(meter)) > 0.003
                    && (mi != measures.count - 1 || maximum > Double(meter))
                {
                    badBars.insert(bar)
                }
            }
        }
        guard notes.count <= 50000 else { throw ScoreFailure("超过五万个音符，请分段导入。") }
        guard !notes.isEmpty, bars > 0 else { throw ScoreFailure("未找到可演奏音符。请换一张清晰、完整的五线谱，并保留谱号与小节线。") }
        let groupIssues = timing.finish(notes: &notes, rests: &rests)
        badBars.formUnion(groupIssues)
        if notes.contains(where: { !(36...96).contains($0.pitch) }) { warn("有音符超出 CT-S300 默认音域。请检查谱号或切换八度。") }
        if notes.contains(where: { $0.tieIn || $0.tieOut }) { warn("延音线连接的音只需要在起点按下。") }
        if parts.count == 1 && Set(notes.map(\.hand)).count == 1 { warn("仅识别到一个谱表，可在校对时修改左右手。") }
        let label = (doc.one("work")?.field("work-title") ?? doc.field("movement-title") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = label.isEmpty || label.lowercased().hasPrefix("untitled") ? title : label
        var lesson = Lesson(
            title: String(finalTitle.prefix(140)), caption: "乐谱导入 · \(bars) 小节 · \(notes.count) 个音",
            tempo: Lesson.initialPracticeTempo,
            targets: [])
        lesson.referenceID = UUID().uuidString
        lesson.keySignature = fifths
        lesson.keyChanges = keyChanges.isEmpty ? nil : keyChanges
        lesson.shortBars = shortBars.isEmpty ? nil : shortBars
        lesson.meter = meter
        lesson.denominator = den
        if let tempoMark { lesson.adoptTempo(tempoMark) }
        if let practice, (25...240).contains(practice) { lesson.tempo = practice }
        lesson.tempoWord = tempoWord
        lesson.barCount = bars
        lesson.addNavigation(navigation)
        lesson.restMarks = rests
        lesson.clefs = changes.isEmpty ? nil : changes.sorted { $0.beat < $1.beat }
        lesson.pedalSigns = pedals.isEmpty ? nil : pedals.sorted { $0.beat < $1.beat }
        lesson.engraved = notes.sorted(by: StaffNote.order)
        lesson.warnings = warnings
        lesson.sourcePages = pageStarts
        var reasons = Dictionary(uniqueKeysWithValues: groupIssues.map { ($0, "连音分组不完整或比例有疑问，请核对起止点") })
        for b in lesson.unresolvedTremolos {
            let previous = reasons[b].map { $0 + "。" } ?? ""
            reasons[b] = previous + Tremolo.review
            badBars.insert(b)
        }
        lesson.reviewReasons = reasons.isEmpty ? nil : reasons
        lesson.checkBars = badBars.sorted()
        return lesson
    }
}
extension Double {
    var roundedToTick: Double { (self * 10080).rounded() / 10080 }
}

extension Node {
    fileprivate func roadSigns(bar: Int, offset: Double, meter: Int) -> [NavigationMark] {
        var found = [NavigationMark]()
        let constrained = fields["location"] == "middle" || (offset > 0.001 && offset < Double(meter) - 0.001)
        if tag == "barline" {
            if let sign = one("repeat"), let raw = sign.fields["direction"], raw == "forward" || raw == "backward" {
                let count = Int(sign.fields["times"] ?? "2") ?? 0
                let manual =
                    fields["location"] == "middle" || !(2...16).contains(count)
                    || sign.fields["after-jump"] != nil
                found.append(
                    .init(
                        bar: bar, kind: raw == "forward" ? .forward : .backward,
                        times: cap(count, 0, 999), manual: manual))
            }
            if let e = one("ending"), let type = e.fields["type"] {
                let raw = (e.fields["number"] ?? e.text).split(separator: ",")
                let n = raw.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                    .filter { (1...32).contains($0) }
                let kind: NavigationMark.Kind =
                    type == "start" ? .ending : type == "discontinue" ? .discontinue : .close
                let bad = n.isEmpty || n.count != raw.count || fields["location"] == "middle"
                found.append(.init(bar: bar, kind: kind, passes: Array(n.prefix(16)), manual: bad))
            }
        }
        let sound = tag == "sound" ? self : one("sound")
        let codes: [(String, NavigationMark.Kind)] = [
            ("segno", .segno), ("coda", .coda), ("tocoda", .toCoda), ("dalsegno", .dalSegno), ("dacapo", .daCapo),
            ("fine", .fine),
        ]
        for (name, kind) in codes {
            guard let value = sound?.fields[name], !value.isEmpty, kind != .daCapo || value == "yes" else { continue }
            let manual = constrained || sound?.fields["time-only"] != nil || value.count > 64
            found.append(.init(bar: bar, kind: kind, target: String(value.prefix(64)), manual: manual))
        }
        let signs = tag == "barline" ? [self] : all("direction-type")
        for d in signs {
            func append(_ kind: NavigationMark.Kind) {
                if !found.contains(where: { $0.kind == kind }) {
                    found.append(.init(bar: bar, kind: kind, manual: tag != "barline" && constrained))
                }
            }
            if d.one("segno") != nil { append(.segno) }
            if d.one("coda") != nil { append(.coda) }
            for text in d.all("words") where text.text.count <= 48 {
                let compact = text.text.uppercased().filter { $0 != "." && !$0.isWhitespace }
                switch compact {
                case "DC", "DCALFINE", "DCALCODA", "DACAPO", "DACAPOALFINE", "DACAPOALCODA": append(.daCapo)
                case "DS", "DSALFINE", "DSALCODA", "DALSEGNO", "DALSEGNOALFINE", "DALSEGNOALCODA": append(.dalSegno)
                case "TOCODA", "ALCODA": append(.toCoda)
                case "SEGNO": append(.segno)
                case "CODA": append(.coda)
                case "FINE": append(.fine)
                default: break
                }
            }
        }
        return found
    }
}
