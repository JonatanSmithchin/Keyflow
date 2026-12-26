import CoreGraphics
import CryptoKit
import Darwin
import Foundation

/// Local-only regression suite. Scores are opened read-only. A baseline
/// contains SHA-256 digests and counts only, no notes, filenames or paths.
@main enum LibraryChecks {
    struct Metrics: Codable, Equatable {
        var pages: Int
        var bars: Int
        var systems: Int
        var notes: Int
        var grace: Int
        var rests: Int
        var ties: Int
        var ornaments: Int
        var reviews: Int
        var digest: String
        var marks: [String]
        var phrases: Int
        var graceLinks: Int
        var holds: Int
        var pedals: Int
    }
    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    static func tick(_ value: Double) -> Int { Int((value * 10080).rounded()) }
    static func events(_ lesson: Lesson, v07Accents: Bool = false) -> [String] {
        var rows = [String]()
        for n in lesson.parts {
            let prefix = "\(tick(n.beat)) \(n.hand.rawValue)"
            let clef = lesson.clef(for: n.hand, at: n.beat).rawValue
            let signs = n.signs.map { v07Accents && $0 == .marcato ? ScoreSign.accent.rawValue : $0.rawValue }
                .sorted().joined(separator: ",")
            let style = "\(n.printedName) \(n.printedAccidental == true) \(n.finger) \(clef)"
            let slurs = n.slurs.map { "\($0.number) \($0.kind.rawValue) \($0.above.map(String.init) ?? "-")" }
                .sorted().joined(separator: ",")
            rows.append("\(prefix) \(n.pitch) \(tick(n.length)) \(n.tieIn) \(n.tieOut) \(signs) \(style) \(slurs)")
            if !n.graces.isEmpty {
                let grace = n.graces
                    .map { g in
                        let links = (g.slurs ?? [])
                            .map { "\($0.number)\($0.kind.rawValue)\($0.above.map(String.init) ?? "-")" }.joined()
                        return
                            "\(g.note.printedName):\(g.showAccidental == true):\(g.slash):\(g.after):\(g.flags):\(g.finger ?? 0):\(links)"
                    }
                    .joined(separator: ",")
                rows.append("\(prefix) grace \(grace)")
            }
        }
        for p in lesson.pedalSigns ?? [] { rows.append("pedal \(tick(p.beat)) \(p.kind.rawValue) \(p.line)") }
        return rows.sorted()
    }
    static func silences(_ lesson: Lesson) -> [String: Int] {
        var out = [String: Int]()
        for r in lesson.restMarks where r.hidden != true {
            let s = "\(tick(r.beat)) \(tick(r.length)) \(r.hand.rawValue) \(r.fermata.map(String.init) ?? "-")"
            out[s, default: 0] += 1
        }
        return out
    }
    static func audit(_ l: Lesson, url: URL, pages: Int, v07Accents: Bool = false) throws -> Metrics {
        let rows = events(l)
        let stored = try JSONDecoder().decode(Lesson.self, from: JSONEncoder().encode(l))
        guard l.sane, stored.sane, l.parts == stored.parts, l.restMarks == stored.restMarks,
            l.systems == stored.systems, l.tempo == stored.tempo, l.sourceTempo == stored.sourceTempo,
            l.tempoWord == stored.tempoWord, l.navigation == stored.navigation, l.playOrder == stored.playOrder,
            l.verifiedBars == stored.verifiedBars, l.reviewReasons == stored.reviewReasons,
            l.pedalSigns == stored.pedalSigns, l.keyChanges == stored.keyChanges, l.clefs == stored.clefs,
            !l.parts.isEmpty,
            l.parts.allSatisfy({ (0...127).contains($0.pitch) && $0.beat >= 0 && $0.beat < l.length && $0.length > 0 }
            )
        else {
            throw ScoreFailure("曲库保存再读回不一致")
        }
        let repeatScore = try ScoreCodec.musicXML(ScoreCodec.write(l), title: "round trip")
        guard repeatScore.tempo == l.tempo && repeatScore.tempoWord == l.tempoWord,
            repeatScore.sourceTempo?.unit == l.sourceTempo?.unit,
            repeatScore.sourceTempo?.dots == l.sourceTempo?.dots,
            repeatScore.sourceTempo?.value == l.sourceTempo?.value
        else { throw ScoreFailure("MusicXML 重读后速度标记或起始拍值改变") }
        func navigation(_ score: Lesson) -> [String] {
            (score.navigation ?? []).map { "\($0.bar) \($0.kind) \($0.times) \($0.passes)" }.sorted()
        }
        guard navigation(l) == navigation(repeatScore), repeatScore.playOrder == nil else {
            throw ScoreFailure("MusicXML 反复或跳转位置改变，或未经选择就开始反复")
        }
        guard rows == events(repeatScore) else {
            let other = events(repeatScore)
            let diff = Set(rows).subtracting(other).count
            throw ScoreFailure("MusicXML 往返不一致，共 \(diff) 种音高、左右手、时值或记号存在差异")
        }
        func graceOwners(_ score: Lesson) -> [String] {
            score.parts.filter { !$0.graces.isEmpty }
                .map { n in
                    let group = n.graces.map { "\($0.pitch)\($0.after ? "+" : "-")" }.joined(separator: ",")
                    return "\(tick(n.beat)) \(n.hand.rawValue) \(n.pitch) \(tick(n.length)) \(group)"
                }
                .sorted()
        }
        guard graceOwners(l) == graceOwners(repeatScore) else {
            throw ScoreFailure("MusicXML 重读后倚音所属的主音改变")
        }
        let restored = silences(repeatScore)
        guard restored == silences(l) else {
            throw ScoreFailure("MusicXML 往返增减了可见休止或延长记号")
        }
        guard l.bars == repeatScore.bars, l.meter == repeatScore.meter, l.denominator == repeatScore.denominator,
            l.keySignature == repeatScore.keySignature, (l.keyChanges ?? []) == (repeatScore.keyChanges ?? []),
            (l.shortBars ?? []) == (repeatScore.shortBars ?? []), l.curves().count == repeatScore.curves().count,
            (l.pedalSigns ?? []).count == (repeatScore.pedalSigns ?? []).count
        else {
            throw ScoreFailure("往返时小节、拍号、调号、连线或踏板改变")
        }
        if pages > 0 && l.systems == nil { throw ScoreFailure("缺少可验证的原谱坐标") }
        if let lines = l.systems {
            guard lines.flatMap(\.measures).map(\.bar) == Array(1...l.bars),
                Set(lines.map(\.page)) == Set(1...max(1, pages)),
                lines.allSatisfy({ line in
                    line.left < line.right && line.top < line.bottom && line.top >= 0 && line.bottom <= 1.0001
                        && line.measures.allSatisfy { bar in
                            bar.left < bar.right
                                && bar.slots.allSatisfy { bar.left - 0.002 <= $0.x && $0.x <= bar.right + 0.002 }
                        }
                })
            else { throw ScoreFailure("原谱定位缺页或小节坐标溢出") }
        }
        let barCounts = l.systems ?? []
        if l.verifiedBars != nil, let pdf = CGPDFDocument(url as CFURL) {
            // Independent of duration assignment and score construction.
            var expectedArcs = 0
            for i in 1...pages {
                guard let p = pdf.page(at: i), let ink = PrintedPage.read(p) else { throw ScoreFailure("原始符头计数失败") }
                let heads = ink.glyphs.filter { $0.isHead }
                let unit = median(heads.map(\.size)) / 4
                guard let systems = PrintedGeometry(ink)?.systems, !systems.isEmpty else {
                    throw ScoreFailure("缺少谱行边界")
                }
                // Read raw ribbons independently of endpoint matching. The first
                // Bezier can run in either direction. Each continuation counts
                // only at its rightmost endpoint, away from the staff margin.
                for arc in ink.arcs where arc.count >= 7 && abs(arc[3].x - arc[0].x) > 0.52 * unit {
                    let end = arc[0].x < arc[3].x ? arc[3] : arc[0]
                    let y = end.y / unit
                    let line =
                        systems.first { $0.cropTop <= y && y < $0.cropBottom }
                        ?? systems.min { abs(($0.top + $0.bottom) / 2 - y) < abs(($1.top + $1.bottom) / 2 - y) }
                    if let line, end.x / unit < line.right - 0.8 { expectedArcs += 1 }
                }
                let bars = Set(barCounts.filter { $0.page == i }.flatMap(\.measures).map(\.bar))
                let notes = l.parts.filter { bars.contains(1 + Int($0.beat) / l.meter) }
                let rests = l.restMarks.filter { bars.contains(1 + Int($0.beat) / l.meter) && $0.hidden != true }
                let small = heads.filter { $0.size < 3.3 * unit }.count
                guard notes.count == heads.count - small, notes.flatMap(\.graces).count == small,
                    rests.count == ink.glyphs.filter({ $0.isRest }).count
                else { throw ScoreFailure("第 \(i) 页符头或休止计数不符") }
                for (sign, codes) in [
                    (ScoreSign.trill, [0xe566]), (.staccato, [0xe4a2, 0xe4a3, 0xe4ae, 0xe4af, 0xe4b0, 0xe4b1]),
                    (.staccatissimo, Array(0xe4a6...0xe4ab)), (.detachedLegato, [0xe4b2, 0xe4b3]),
                    (.tenuto, [0xe4a4, 0xe4a5, 0xe4b4, 0xe4b5, 0xe4bc, 0xe4bd]),
                    (.marcato, [0xe4ac, 0xe4ad, 0xe4ae, 0xe4af, 0xe4bc, 0xe4bd]),
                    (.accent, [0xe4a0, 0xe4a1, 0xe4b0, 0xe4b1, 0xe4b4, 0xe4b5]),
                ] {
                    let printed = ink.glyphs.filter { codes.contains($0.code) }.count
                    guard notes.filter({ $0.signs.contains(sign) }).count == printed else {
                        throw ScoreFailure("第 \(i) 页\(sign.label)计数不符")
                    }
                }
                // The original 0.7 digest classified marcato as accent.
                // Independently verify every printed chevron before comparing
                // an old digest, including its bar and horizontal position.
                let chevrons = ink.glyphs.filter {
                    [0xe4ac, 0xe4ad, 0xe4ae, 0xe4af, 0xe4bc, 0xe4bd].contains($0.code)
                }
                let strong = notes.filter { $0.signs.contains(.marcato) }
                for line in barCounts where line.page == i {
                    for bar in line.measures {
                        let printed =
                            chevrons.filter {
                                let x = $0.x / ink.width
                                let y = $0.y / ink.height
                                return x >= bar.left && x < bar.right && y >= line.top && y < line.bottom
                            }
                            .map(\.x).sorted()
                        let anchored = strong.filter { Int($0.beat) / l.meter + 1 == bar.bar }
                            .compactMap { $0.anchor?.x }.map { $0 * ink.width }.sorted()
                        guard printed.count == anchored.count,
                            zip(printed, anchored).allSatisfy({ abs($0 - $1) <= 1.6 * unit })
                        else { throw ScoreFailure("第 \(bar.bar) 小节的强重音数量或位置与原稿不符") }
                    }
                }
                let holds =
                    notes.filter { $0.signs.contains(.fermata) || $0.signs.contains(.invertedFermata) }.count
                    + rests.filter { $0.fermata != nil }.count
                guard holds == ink.glyphs.filter({ (0xe4c0...0xe4c9).contains($0.code) }).count else {
                    throw ScoreFailure("第 \(i) 页延长记号计数不符")
                }
            }
            let curves = l.curves().filter { $0.kind != .trill }
            let decoration = l.parts.flatMap(\.graces).flatMap { $0.slurs ?? [] }
            let phrasing = l.parts.flatMap(\.slurs)
            guard curves.count + decoration.count == expectedArcs,
                curves.filter({ $0.kind == .slur }).count * 2 + decoration.count == phrasing.count,
                curves.filter({ $0.kind == .tie }).count == l.parts.filter({ $0.tieIn }).count
            else {
                throw ScoreFailure(
                    "原谱 \(expectedArcs) 条弧线，电子谱 \(curves.count) 条常规、\(decoration.count) 条装饰音连线，请核对跨行端点")
            }
        }
        if l.verifiedBars == nil && pages > 0 {
            var raw = [Int: RasterScale]()
            if url.pathExtension.lowercased() == "pdf", let pdf = CGPDFDocument(url as CFURL) {
                for i in 1...pages {
                    guard let p = pdf.page(at: i) else { throw ScoreFailure("缺页") }
                    let grid = RasterScale(p, turn: 0)
                    raw[i] = grid?.rows.isEmpty == false ? grid : RasterScale(p, turn: 0, longEdge: 3100)
                }
            } else {
                raw[1] = RasterScale(
                    try Recognition.bitmap(url, longEdge: 3980, turn: 0, enhance: false, deskew: true))
            }
            let report = OpticalAudit(pages: raw, range: 1...pages).test(l)
            if report.conflict { throw ScoreFailure("原图的谱行或小节线与电子谱对不上") }
        }
        let keys = (l.keyChanges ?? []).map { "\($0.bar) \($0.fifths) \(tick($0.offset ?? 0))" }
        // This transformation is confined to archived v0.7 digests.
        // New baselines, the full XML round trip and the checks above
        // always distinguish accent and marcato.
        let digestRows: [String]
        if v07Accents, l.verifiedBars != nil, l.parts.contains(where: { $0.signs.contains(.marcato) }) {
            let count = l.parts.filter { $0.signs.contains(.marcato) }.count
            print("原谱和 MusicXML 已核对 \(count) 个强重音，按 0.7 的重音分类比对旧摘要")
            digestRows = events(l, v07Accents: true)
        } else {
            digestRows = rows
        }
        var summary = digestRows + silences(l).map { "\($0.key) \($0.value)" }.sorted() + keys
        summary += ["\(l.meter)/\(l.denominator) \(l.keySignature) \(l.tempo)", "review \(l.checkBars)"]
        summary += barCounts.map { "\($0.page) \($0.measures.map(\.bar))" }
        summary += (l.shortBars ?? []).map { "\($0.bar) \(tick($0.beats)) \($0.pickup)" }
        // A separate digest per bar lets a failure identify where it
        // happened without putting any sheet material in the baseline.
        var grouped = Array(repeating: [String](), count: l.bars)
        for v in digestRows + silences(l).map({ "\($0.key) \($0.value)" }) {
            let tokens = v.split(separator: " ", maxSplits: 2)
            guard tokens.count > 1, let t = Int(tokens[tokens[0] == "pedal" ? 1 : 0]) else { continue }
            grouped[cap(t / (10080 * l.meter), 0, l.bars - 1)].append(v)
        }
        for i in l.checkBars { grouped[i - 1].append("check") }
        for v in l.shortBars ?? [] { grouped[v.bar - 1].append("short \(tick(v.beats)) \(v.pickup)") }
        for v in l.keyChanges ?? [] { grouped[v.bar - 1].append("key \(v.fifths) \(tick(v.offset ?? 0))") }
        for n in l.parts {
            grouped[Int(n.beat) / l.meter].append("voice \(tick(n.beat)) \(n.hand.rawValue) \(n.pitch) \(n.voice)")
        }
        for r in l.restMarks {
            grouped[Int(r.beat) / l.meter]
                .append(
                    "rest \(tick(r.beat)) \(r.hand.rawValue) \(r.voice ?? 0) \(r.hidden == true) \(tick(r.length))")
        }
        let links = l.parts.flatMap(\.graces).flatMap { $0.slurs ?? [] }.count
        let holds =
            l.parts.filter { $0.signs.contains(.fermata) || $0.signs.contains(.invertedFermata) }.count
            + l.restMarks.filter { $0.fermata != nil }.count
        return Metrics(
            pages: pages, bars: l.bars, systems: barCounts.count, notes: l.parts.count,
            grace: l.parts.flatMap(\.graces).count,
            rests: l.restMarks.filter { $0.hidden != true }.count, ties: l.curves().filter { $0.kind == .tie }.count,
            ornaments: l.ornamentCount, reviews: l.checkBars.count,
            digest: hash(Data(summary.joined(separator: "\n").utf8)),
            marks: grouped.map { hash(Data($0.sorted().joined(separator: "\n").utf8)) },
            phrases: l.curves().filter { $0.kind == .slur }.count, graceLinks: links, holds: holds,
            pedals: l.pedalSigns?.count ?? 0)
    }
    static func main() async {
        do { try await run() } catch {
            print("FAIL", error.localizedDescription)
            exit(1)
        }
    }
    static func run() async throws {
        let fm = FileManager.default
        var args = Array(CommandLine.arguments.dropFirst())
        func option(_ name: String) -> String? {
            guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
            let path = args[i + 1]
            args.removeSubrange(i...i + 1)
            return path
        }
        let helper = URL(fileURLWithPath: option("--app") ?? ".build/键间.app")
            .appendingPathComponent(Recognition.helperPath)
        let record = option("--record")
        let baseline = option("--baseline")
        let strict = args.contains("--strict")
        let known = args.contains("--recorded-only")
        let v07 = args.contains("--v07-accents")
        args.removeAll { $0 == "--strict" || $0 == "--recorded-only" || $0 == "--v07-accents" }
        if v07 && (baseline == nil || record != nil) { throw ScoreFailure("0.7 重音分类只用于核对旧版摘要") }
        guard !args.isEmpty, record == nil || baseline == nil, !known || baseline != nil else {
            throw ScoreFailure(
                "用法  scripts/test-library.sh [--app 应用] [--record 新文件 | --baseline 快照] [--recorded-only] [--strict] 目录或乐谱…"
            )
        }
        if let record, fm.fileExists(atPath: record) { throw ScoreFailure("对照文件已经存在，请另存到新文件。") }
        var reference = [String: Metrics]()
        if let baseline {
            reference = try JSONDecoder()
                .decode([String: Metrics].self, from: Data(contentsOf: URL(fileURLWithPath: baseline)))
        }
        var files = [URL]()
        for path in args {
            let u = URL(fileURLWithPath: path)
            if (try u.resourceValues(forKeys: [.isDirectoryKey])).isDirectory == true {
                files +=
                    try fm.contentsOfDirectory(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
                    .filter {
                        $0.pathExtension.lowercased() == "pdf"
                            || Recognition.imageTypes.contains($0.pathExtension.lowercased())
                    }
            } else {
                files.append(u)
            }
        }
        var results = [String: Metrics]()
        var failed = 0
        for u in files.sorted(by: { $0.path < $1.path }) {
            var info = stat()
            if lstat(u.path, &info) != 0 || (info.st_flags & 0x4000_0000) != 0 || (info.st_mode & S_IFMT) != S_IFREG {
                if strict || record != nil {
                    failed += 1
                    print("FAIL 需要本机可读的普通文件")
                    continue
                }
                print("SKIP 未下载的文件或非普通文件")
                continue
            }
            do {
                guard info.st_size > 0 && info.st_size < 256 * 1024 * 1024 else {
                    if known { continue }
                    throw ScoreFailure("请检查乐谱文件大小")
                }
                let token = hash(try Data(contentsOf: u, options: .mappedIfSafe))
                if known && reference[token] == nil { continue }
                if results[token] != nil { continue }
                let pages = try Recognition.inspect(u)
                let options = ScanOptions(
                    first: 1, last: max(1, pages),
                    deskew: Recognition.imageTypes.contains(u.pathExtension.lowercased()))
                let l = try await Recognition.read(u, options: options, using: helper)
                let m = try audit(l, url: u, pages: pages, v07Accents: v07)
                var passages = [String]()
                for hand in [Hand.left, .right] {
                    guard let part = ListeningPassage.find(l, hand: hand, within: 1...l.bars) else { continue }
                    let first = Double((part.bars.lowerBound - 1) * l.meter)
                    let last = Double(part.bars.upperBound * l.meter)
                    let events = l.playable(hand).filter { $0.beat >= first && $0.beat < last }
                        .sorted(by: StaffNote.order)
                    guard !events.isEmpty, events.allSatisfy({ (36...96).contains($0.pitch) && $0.hand == hand }),
                        zip(events, events.dropFirst()).allSatisfy({ $0.beat + $0.length <= $1.beat + 0.0001 })
                    else { throw ScoreFailure("麦克风练习选段包含重叠或超出范围的音") }
                    passages.append("\(hand.rawValue) \(part.span) 小节")
                }
                print("单音选段", m.notes, passages.joined(separator: "，"))
                let route = l.verifiedBars == nil ? "图像" : "矢量"
                if baseline != nil, reference[token] != m {
                    guard let old = reference[token] else { throw ScoreFailure("乐谱版本或文件集合已变化") }
                    let changed = m.marks.indices
                        .filter { !old.marks.indices.contains($0) || old.marks[$0] != m.marks[$0] }.map { $0 + 1 }
                    throw ScoreFailure(
                        "与本机基线不一致。变化的小节 \(changed)，小节数 \(old.bars) → \(m.bars)，待核 \(old.reviews) → \(m.reviews)")
                }
                if strict && m.reviews > 0 { throw ScoreFailure("尚有小节待核对") }
                print(
                    "PASS", u.lastPathComponent, route,
                    "页 \(m.pages) 谱行 \(m.systems) 小节 \(m.bars) 音符 \(m.notes) 小音符 \(m.grace) 休止 \(m.rests) 延音线 \(m.ties) 待核 \(m.reviews)"
                )
                results[token] = m
            } catch {
                failed += 1
                print("FAIL", u.lastPathComponent, error.localizedDescription)
            }
            fflush(stdout)
        }
        guard failed == 0, !results.isEmpty else { throw ScoreFailure("有效文件 \(results.count) 份，失败 \(failed) 份") }
        if baseline != nil && Set(results.keys) != Set(reference.keys) { throw ScoreFailure("回归集不完整") }
        if let record {
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try enc.encode(results).write(to: URL(fileURLWithPath: record), options: .withoutOverwriting)
        }
        let all = results.values
        func total(_ k: KeyPath<Metrics, Int>) -> Int { all.reduce(0) { $0 + $1[keyPath: k] } }
        print(
            "合计 \(all.count) 份，\(total(\.pages)) 页，\(total(\.systems)) 行，\(total(\.bars)) 小节，\(total(\.notes)) 主音符，\(total(\.grace)) 小音符，\(total(\.rests)) 休止，\(total(\.ties)) 延音线，\(total(\.phrases)) 乐句线，\(total(\.graceLinks)) 条倚音连线，\(total(\.reviews)) 小节待核。"
        )
        print("结构和往返一致不等于逐音人工校验。")
    }
}
