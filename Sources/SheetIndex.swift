import CoreGraphics
import Foundation
import PDFKit

/// Audiveris stores a second, spatial representation alongside MusicXML.
/// Align only when an entire sequence of measures matches. Never place an
/// approximate rectangle on the wrong page of an incomplete scan.
private final class SheetIndex: NSObject, XMLParserDelegate {
    var output = [SourceLine]()
    var measures = [SourceMeasure]()
    var staff = [Double]()
    var nStaves = 0
    var inHead = false
    var inRest = false
    var pitchKnown = false
    private var touch: ScoreSign?
    var touches = [OpticalTouch]()
    struct InkTarget {
        let level: Int?
        let staff: String
        let anchor: SourceAnchor
    }
    var targets = [Int: [InkTarget]]()
    var staffPairs = [Int: [String]]()
    var highRest = false
    var halfRest = false
    var offsets = [DisplacedRest]()
    var headStaff: String?
    var samples = [Int: ScanInk.Measure]()
    private var slur = false
    private var black = false
    private var pitch = 0
    private var grade = 0.0
    var stavesByPart = [[String]]()
    var heads = [(x: Double, staff: String?)]()
    var pickups = [Int: Double]()
    var page = 1
    var number = 0
    var length = 4.0
    var width = 0.0
    var height = 0.0
    var insideStaff = false
    var insideLines = false
    var insideSystem = false
    var inStack = false
    var hasLine = false
    var step = 20.0
    var count = 0
    func ratio(_ raw: String?) -> Double? {
        guard let raw else { return nil }
        let vals = raw.split(separator: "/").compactMap { Double($0) }
        guard let v = vals.first else { return nil }
        let f = v / (vals.count == 2 ? vals[1] : 1)
        return f.isFinite && (0...64).contains(f) ? f : nil
    }
    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
        attributes attrs: [String: String]
    ) {
        count += 1
        if count > 1_500_000 {
            parser.abortParsing()
            return
        }
        func real(_ k: String) -> Double {
            guard let n = Double(attrs[k] ?? ""), n.isFinite, abs(n) < 1e6 else { return 0 }
            return n
        }
        switch name {
        case "picture":
            width = real("width")
            height = real("height")
        case "interline": if real("main") > 0 { step = real("main") }
        case "system":
            insideSystem = true
            staff = []
            nStaves = 0
            heads = []
            stavesByPart = []
            measures = []
        case "stack":
            guard width > 0 && insideSystem else { return }
            let a = real("left") / width
            let b = real("right") / width
            guard a >= 0, b <= 1.01, b > a else { return }
            number += 1
            inStack = true
            measures.append(
                SourceMeasure(
                    bar: number, left: a, right: min(1, b), slots: [],
                    startsRepeat: attrs["repeat"]?.contains("LEFT") == true ? true : nil,
                    endsRepeat: attrs["repeat"]?.contains("RIGHT") == true ? true : nil))
        case "slot":
            guard inStack, let t = ratio(attrs["time-offset"]), let last = measures.last, width > 0 else { return }
            let x = last.left + real("x-offset") / width
            if x >= last.left && x <= last.right {
                measures[measures.count - 1].slots.append(SourceSlot(beat: t * length + (pickups[number] ?? 0), x: x))
            }
        case "part": if insideSystem { stavesByPart.append([]) }
        case "staff":
            insideStaff = insideSystem
            if insideStaff, let id = attrs["id"] {
                nStaves += 1
                if !stavesByPart.isEmpty { stavesByPart[stavesByPart.count - 1].append(id) }
            }
        case "articulation":
            guard insideSystem else { return }
            switch attrs["shape"] {
            case "ACCENT": touch = .accent
            case "MARCATO": touch = .marcato
            case "STACCATO": touch = .staccato
            case "STACCATISSIMO": touch = .staccatissimo
            case "TENUTO": touch = .tenuto
            default: touch = nil
            }
        case "head", "grace-chord":
            inHead = insideSystem && attrs["shape"] != nil
            headStaff = attrs["staff"]
            black = attrs["shape"] == "NOTEHEAD_BLACK" && attrs["grade"] != nil && attrs["pitch"] != nil
            pitchKnown = attrs["pitch"] != nil && name == "head"
            pitch = Int(real("pitch").rounded())
            grade = real("grade")
        case "slur": slur = insideSystem && nStaves == 2
        case "curve":
            if slur, width > 0, height > 0 {
                func coordinate(_ label: String) -> CGPoint {
                    CGPoint(x: real(label + "x1") / width, y: real(label + "y1") / height)
                }
                let p = [
                    coordinate(""), coordinate("ctrl"),
                    CGPoint(x: real("ctrlx2") / width, y: real("ctrly2") / height),
                    CGPoint(x: real("x2") / width, y: real("y2") / height),
                ]
                if let bar = measures.first(where: { $0.left <= p[0].x && $0.right > p[3].x }) {
                    samples[bar.bar, default: .init()].bows.append(p)
                }
            }
        case "rest":
            inRest = insideSystem && attrs["shape"] != nil
            headStaff = attrs["staff"]
            halfRest =
                insideSystem && nStaves == 2 && attrs["staff"] == stavesByPart.first?.first
                && attrs["shape"] == "HALF_REST" && real("pitch") < -3.9 && real("grade") < 0.61
            highRest =
                insideSystem && attrs["shape"] == "EIGHTH_REST" && real("pitch") < -12 && nStaves == 2
                && attrs["staff"] == stavesByPart.first?.first
        case "bounds":
            if let touch, width > 0, height > 0, step > 0, touches.count < 50000 {
                let rect = CGRect(
                    x: real("x") / width, y: real("y") / height,
                    width: real("w") / width, height: real("h") / height)
                if rect.width > 0, rect.height > 0,
                    let m = measures.first(where: { $0.left <= rect.midX && rect.midX < $0.right })
                {
                    touches.append(
                        .init(
                            page: page, bar: m.bar, sign: touch, rect: rect,
                            step: CGSize(width: step / width, height: step / height)))
                }
            }
            if inRest || (inHead && pitchKnown), width > 0, height > 0, let id = headStaff {
                let mark = SourceAnchor(
                    page: page, x: (real("x") + real("w") / 2) / width,
                    y: (real("y") + real("h") / 2) / height, span: max(real("w"), step) / width)
                if mark.valid, let measure = measures.first(where: { $0.left <= mark.x && mark.x < $0.right }) {
                    targets[measure.bar, default: []]
                        .append(.init(level: inRest ? nil : -pitch, staff: id, anchor: mark))
                }
            }
            if halfRest, width > 0, height > 0 {
                let x = (real("x") + real("w") / 2) / width
                if let bar = measures.first(where: { $0.left <= x && x < $0.right }) {
                    let y = (real("y") + real("h") / 2) / height
                    samples[bar.bar, default: .init()].upperRests.append(.init(x: x, y: y))
                }
            }
            if highRest && width > 0 && height > 0 {
                offsets.append(
                    .init(
                        row: output.count, x: (real("x") + real("w") / 2) / width,
                        y: (real("y") + real("h") / 2) / height, dx: step / width, dy: step / height))
            }
            if inHead && width > 0 {
                let x = (real("x") + real("w") / 2) / width
                heads.append((x, headStaff))
                if black, nStaves == 2, height > 0, let id = headStaff,
                    let at = stavesByPart.flatMap({ $0 }).firstIndex(of: id),
                    let measure = measures.first(where: { $0.left <= x && x < $0.right })
                {
                    let y = (real("y") + real("h") / 2) / height
                    samples[measure.bar, default: .init()].heads
                        .append(
                            .init(
                                x: x, y: y, dx: step / width, dy: step / height,
                                hand: at == 0 ? .right : .left, level: -pitch, weak: grade < 0.56))
                }
            }
        case "lines": insideLines = insideStaff
        case "line": hasLine = insideLines
        case "point":
            if hasLine && real("y") > 0 {
                staff.append(real("y"))
                hasLine = false
            }
        default: break
        }
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch name {
        case "stack": inStack = false
        case "slur": slur = false
        case "articulation": touch = nil
        case "rest":
            inRest = false
            highRest = false
            halfRest = false
        case "staff": insideStaff = false
        case "head", "grace-chord": inHead = false
        case "lines": insideLines = false
        case "line": hasLine = false
        case "system":
            insideSystem = false
            guard let a = staff.min(), let b = staff.max(), let f = measures.first, let l = measures.last,
                width > 0, height > 0, b > a, b <= height, step > 0
            else { return }
            // Select exactly the piano pair used by the XML importer. A
            // singer or separate melody line must not inflate piano counts.
            let pair = stavesByPart.first { $0.count == 2 }
            if let piano = pair ?? (nStaves == 2 ? stavesByPart.flatMap({ $0 }) : nil), piano.count == 2 {
                for m in measures { staffPairs[m.bar] = piano }
            }
            if !heads.isEmpty && (nStaves == 2 || pair != nil) {
                var counts = [Int](repeating: 0, count: measures.count)
                for (x, id) in heads {
                    if let pair, nStaves > 2, !pair.contains(id ?? "") { continue }
                    if let i = measures.firstIndex(where: { x >= $0.left && x < $0.right }) { counts[i] += 1 }
                }
                for i in measures.indices { measures[i].opticalHeads = counts[i] }
            }
            var row = SourceLine(
                page: page, top: max(0, (a - step * 5) / height), bottom: min(1, (b + step * 5) / height),
                staffTop: a / height, staffBottom: b / height, left: max(0, f.left - 2.5 * step / width),
                right: min(1, l.right + 0.9 * step / width), aspect: height / width, measures: measures,
                opticalStaves: nStaves > 0 ? nStaves : nil)
            if let before = output.last, before.page == page {
                let edge = (before.staffBottom + row.staffTop) / 2
                output[output.count - 1].bottom = min(before.bottom, edge)
                row.top = max(row.top, edge)
            }
            output.append(row)
        default: break
        }
    }
    /// A bitmap head must agree in measure, piano staff, written level and
    /// horizontal time slot. A tie in the geometric evidence is left unlinked.
    /// Never manufacture a coordinate from a guessed pitch or a blank gap.
    func attachLocations(_ lesson: inout Lesson) {
        var notes = lesson.parts
        var rests = lesson.restMarks
        let unit = lesson.meter
        let byBar = Dictionary(grouping: notes.indices, by: { Int(notes[$0].beat) / unit + 1 })
        let restsByBar = Dictionary(grouping: rests.indices, by: { Int(rests[$0].beat) / unit + 1 })
        for m in output.flatMap(\.measures) {
            guard let pair = staffPairs[m.bar], let ink = targets[m.bar], ink.count <= 512 else { continue }
            let base = Double((m.bar - 1) * unit)
            var taken = Set<Int>()
            func anchor(_ time: Double, _ hand: Hand, _ level: Int?, whole: Bool = false) -> SourceAnchor? {
                let staff = pair[hand == .right ? 0 : 1]
                let slots = m.slots.filter { abs($0.beat - (time - base)) < 0.004 }
                guard whole || !slots.isEmpty else { return nil }
                var candidates = [(Int, Double)]()
                for j in ink.indices where !taken.contains(j) && ink[j].staff == staff && ink[j].level == level {
                    let a = ink[j].anchor
                    let d = slots.map { abs($0.x - a.x) }.min() ?? Double.infinity
                    if whole || d <= a.span * 1.35 { candidates.append((j, d)) }
                }
                candidates.sort { $0.1 < $1.1 }
                guard let best = candidates.first else { return nil }
                if candidates.count > 1 && (whole || candidates[1].1 - best.1 < ink[best.0].anchor.span * 0.24) {
                    return nil
                }
                taken.insert(best.0)
                return ink[best.0].anchor
            }
            for j in byBar[m.bar] ?? [] {
                let n = notes[j]
                notes[j].anchor = anchor(n.beat, n.hand, n.position - lesson.clef(for: n.hand, at: n.beat).middle)
            }
            for j in restsByBar[m.bar] ?? [] where rests[j].hidden != true {
                let r = rests[j]
                rests[j].anchor = anchor(r.beat, r.hand, nil, whole: r.fullBar == true || r.length == Double(unit))
            }
        }
        lesson.engraved = notes
        lesson.restMarks = rests
    }
    static func load(_ url: URL, lesson: Lesson, options: ScanOptions) throws -> SheetIndex? {
        let omr = try MXLReader(Data(contentsOf: url, options: .mappedIfSafe))
        let index = SheetIndex()
        index.length = Double(lesson.denominator)
        for short in lesson.shortBars ?? [] where short.pickup {
            index.pickups[short.bar] = Double(lesson.meter) - short.beats
        }
        for offset in 0...(options.last - options.first) {
            let i = offset + 1
            guard let entry = omr.files.first(where: { $0.name == "sheet#\(i)/sheet#\(i).xml" }) else { return nil }
            let parser = XMLParser(data: try omr.load(entry))
            parser.shouldResolveExternalEntities = false
            parser.externalEntityResolvingPolicy = .never
            index.page = options.first + offset
            parser.delegate = index
            guard parser.parse() else { return nil }
        }
        guard index.output.flatMap(\.measures).map(\.bar) == Array(1...lesson.bars) else { return nil }
        return index
    }
}

extension Recognition {
    static func index(_ package: URL, lesson: inout Lesson, options: ScanOptions, source: URL) -> [Int: ScanInk
        .Measure]
    {
        guard let index = try? SheetIndex.load(package, lesson: lesson, options: options) else { return [:] }
        lesson.systems = index.output
        var extra = [NavigationMark]()
        for measure in index.output.flatMap(\.measures) {
            if measure.startsRepeat == true { extra.append(.init(bar: measure.bar, kind: .forward)) }
            if measure.endsRepeat == true { extra.append(.init(bar: measure.bar, kind: .backward)) }
        }
        lesson.addNavigation(extra)
        index.attachLocations(&lesson)
        if !index.touches.isEmpty, source.pathExtension.lowercased() == "pdf",
            let pdf = PDFDocument(url: source)
        {
            OpticalTouch.filter(index.touches, from: &lesson) { number in
                let local = number - options.first
                guard local >= 0, local < pdf.pageCount else { return nil }
                return pdf.page(at: local)
            }
        }
        for rest in index.offsets { rest.align(&lesson) }
        return index.samples.filter { !$0.value.upperRests.isEmpty || $0.value.heads.contains(where: { $0.weak }) }
    }
    /// Keep bitmap fallback bounded. A 2976 × 4209 point PDF otherwise
    /// rasterizes to more than 210 million pixels at 300 dpi per page.
    static func resizedPDF(_ pdf: CGPDFDocument, _ params: ScanOptions, to url: URL) throws {
        let failure = ScoreFailure("无法准备 PDF 页面，请换用解锁的原始文件。")
        guard let context = CGContext(url as CFURL, mediaBox: nil, nil) else { throw failure }
        defer { context.closePDF() }
        for number in params.first...params.last {
            try Task.checkCancellation()
            guard let page = pdf.page(at: number) else { throw failure }
            let media = page.getBoxRect(.cropBox)
            guard media.width > 0, media.height > 0 else { throw failure }
            let flip = ((Int(page.rotationAngle) / 90 + params.turn) % 2) != 0
            let edge = max(media.width, media.height)
            let scale = (params.pass == .reduced ? 752.0 : 792.0) / edge
            let area = CGRect(
                x: 0, y: 0, width: (flip ? media.height : media.width) * scale,
                height: (flip ? media.width : media.height) * scale)
            var box = area
            let boxData = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
            context.beginPDFPage([kCGPDFContextMediaBox as String: boxData] as CFDictionary)
            context.saveGState()
            context.scaleBy(x: scale, y: scale)
            let natural = CGRect(x: 0, y: 0, width: area.width / scale, height: area.height / scale)
            context.concatenate(
                page.getDrawingTransform(
                    .cropBox, rect: natural, rotate: Int32(90 * params.turn), preserveAspectRatio: true))
            context.drawPDFPage(page)
            context.restoreGState()
            context.endPDFPage()
        }
    }
}

/// A rest from the lower ledger lines can be grouped with the next
/// system by the optical engine. Require a matching x slot, a complete
/// sounding voice, and a single short voice leaving precisely that gap.
struct DisplacedRest {
    let row: Int
    let x, y, dx, dy: Double
    func align(_ l: inout Lesson) {
        guard let rows = l.systems, row > 0, row < rows.count, dx > 0, dy > 0 else { return }
        let prev = rows[row - 1]
        let now = rows[row]
        guard prev.page == now.page, prev.opticalStaves == 2, now.opticalStaves == 2,
            (2.4...7.4).contains((y - prev.staffBottom) / dy), (now.staffTop - y) / dy > 3.6,
            let origin = now.measures.first(where: { $0.left <= x && x < $0.right }),
            let target = prev.measures.first(where: { $0.left <= x && x < $0.right }),
            let at = origin.slots.min(by: { abs($0.x - x) < abs($1.x - x) }), abs(at.x - x) < dx,
            let slot = target.slots.min(by: { abs($0.x - x) < abs($1.x - x) }), abs(slot.x - x) < dx * 0.45
        else { return }
        let duration = Double(l.denominator) / 8
        let initial = Double((origin.bar - 1) * l.meter) + at.beat
        let start = Double((target.bar - 1) * l.meter)
        guard abs(slot.beat + duration - Double(l.meter)) < 0.001,
            let r = l.restMarks.firstIndex(where: {
                $0.hand == .right && abs($0.beat - initial) < 0.001 && abs($0.length - duration) < 0.001
                    && $0.hidden != true
            }), let v = l.restMarks[r].voice
        else { return }
        let bars = ScoreAudit.bars(l)
        guard let from = bars[origin.bar], let to = bars[target.bar],
            from.notes.contains(where: { $0.hand == .right && $0.voice != v && abs($0.beat - initial) < 0.001 }),
            !from.notes.contains(where: { $0.hand == .right && $0.voice == v }),
            let voice = to.unfinished(.left, from: start, until: start + slot.beat, barEnd: start + Double(l.meter))
        else { return }
        l.restMarks[r].hand = .left
        l.restMarks[r].voice = voice
        l.restMarks[r].beat = start + slot.beat
        l.restMarks.sort { $0.beat < $1.beat }
        l.warnings.append("已按原图位置把一处八分休止符归回第 \(target.bar) 小节左手。")
    }
}

extension ScoreAudit.Bar {
    /// Exactly two simultaneously active voices. One must cover the
    /// entire bar, the other must be complete up to the given column.
    func unfinished(_ hand: Hand, from start: Double, until t: Double, barEnd: Double) -> Int? {
        guard start < t && t < barEnd else { return nil }
        let voices = Set(notes.filter { $0.hand == hand }.map(\.voice))
        guard voices.count == 2 else { return nil }
        var short: [Int] = []
        var complete = 0
        for v in voices {
            let voice = ScoreAudit.Bar(notes: notes.filter { $0.voice == v }, rests: rests.filter { $0.voice == v })
            if voice.issue(hand, from: start, to: t) == nil { short.append(v) }
            if voice.issue(hand, from: start, to: barEnd) == nil { complete += 1 }
        }
        return complete == 1 && short.count == 1 ? short[0] : nil
    }
}

/// Audiveris may attach part of a lyric to the piano staff as an accent.
/// Require agreement between the actual shape's bounding box, selectable
/// letters and a single anchored owner. Never infer lyrics from a pitch.
struct OpticalTouch {
    let page: Int
    let bar: Int
    let sign: ScoreSign
    let rect: CGRect
    let step: CGSize

    func covered(by pdf: PDFPage) -> Bool {
        // The index uses top-left fractions of the *prepared* PDF page.
        // With no reliable text coordinates keep the recognition intact.
        guard pdf.rotation == 0, pdf.numberOfCharacters > 1, pdf.numberOfCharacters <= 50000,
            rect.width >= 0.65 * step.width, rect.height >= 0.45 * step.height
        else { return false }
        let b = pdf.bounds(for: .cropBox)
        let ink = CGRect(
            x: b.minX + rect.minX * b.width, y: b.maxY - rect.maxY * b.height,
            width: rect.width * b.width, height: rect.height * b.height)
        guard !ink.isEmpty, b.contains(ink),
            let letters = pdf.selection(for: ink)?.string?.filter(\.isLetter), letters.count >= 2,
            let word = pdf.selectionForWord(at: .init(x: ink.midX, y: ink.midY)),
            let value = word.string, (2...64).contains(value.count),
            value.filter(\.isLetter).count >= 2
        else { return false }
        let overlap = word.bounds(for: pdf).intersection(ink)
        return !overlap.isNull && overlap.width * overlap.height >= 0.82 * ink.width * ink.height
    }

    static func filter(_ ink: [OpticalTouch], from lesson: inout Lesson, page: (Int) -> PDFPage?) {
        guard !ink.isEmpty else { return }
        var notes = lesson.parts
        let relevant = notes.indices.filter {
            !notes[$0].signs.isDisjoint(with: ScoreSign.emphasis.union(ScoreSign.release))
        }
        guard !relevant.isEmpty else { return }
        let marks = Dictionary(grouping: ink, by: \.bar)
        let owners = Dictionary(grouping: relevant, by: { Int(notes[$0].beat) / lesson.meter + 1 })
        var excluded = 0
        var reasons = lesson.reviewReasons ?? [:]
        for (bar, indices) in owners {
            guard let items = marks[bar], items.count <= 256, indices.count <= 256 else { continue }
            func agrees(_ n: StaffNote, _ v: OpticalTouch) -> Bool {
                guard n.signs.contains(v.sign), let a = n.anchor, a.valid, a.page == v.page else { return false }
                return abs(a.x - v.rect.midX) <= 1.6 * v.step.width && abs(a.y - v.rect.midY) <= 12 * v.step.height
            }
            for candidate in items {
                let possible = indices.filter { agrees(notes[$0], candidate) }
                guard let i = possible.first, let sheet = page(candidate.page), candidate.covered(by: sheet) else {
                    continue
                }
                guard possible.count == 1,
                    items.filter({ $0.sign == candidate.sign && agrees(notes[i], $0) }).count == 1
                else {
                    ScoreAudit.add("文字与奏法记号重叠，请核对\(candidate.sign.label)的位置", at: bar, to: &reasons)
                    continue
                }
                notes[i].changeSymbols { $0.signs.remove(candidate.sign) }
                excluded += 1
            }
        }
        lesson.reviewReasons = reasons.isEmpty ? nil : reasons
        lesson.checkBars = Set(lesson.checkBars).union(reasons.keys).sorted()
        guard excluded > 0 else { return }
        lesson.engraved = notes
        let info = "已按 PDF 文字位置排除 \(excluded) 处误识别的奏法记号。"
        if !lesson.warnings.contains(info) { lesson.warnings.append(info) }
    }
}
