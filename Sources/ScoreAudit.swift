import CoreGraphics
import Foundation

/// Structural checks run on every scan. A bar that passes these checks may
/// still contain a wrong pitch, so the UI never reports a confidence percent.
enum ScoreAudit {
    /// All independent findings in a bar share one review entry. Keep
    /// their order stable if another pass confirms the same problem.
    static func add(_ text: String, at bar: Int, to reasons: inout [Int: String]) {
        var pieces = (reasons[bar] ?? "").split(separator: "。").map(String.init)
        for next in text.split(separator: "。").map(String.init) where !pieces.contains(next) { pieces.append(next) }
        if !pieces.isEmpty { reasons[bar] = pieces.joined(separator: "。") }
    }

    /// These two checks describe the current score. A human still needs
    /// to sign off when both clear. Other findings are independent evidence.
    struct Findings: Equatable {
        var timing: String?
        var heads: String?
        var comparedHeads = false
        static let aligned = "本节时值已对齐，请对照原谱确认"

        /// Older libraries store sentences, sometimes several obsolete
        /// versions of the same check. Match only complete generated fields.
        private static func oldTiming(_ text: String) -> Bool {
            let number = #"[0-9./ 又]+"#
            let issue = #"(?:左手|右手)(?:第 \#(number) 拍起空了 \#(number) 拍，请核对音符或休止|时值超出小节 \#(number) 拍)"#
            return text.range(of: #"^\#(issue)(?:，\#(issue))?$"#, options: .regularExpression) != nil
        }
        func updating(_ reason: String?, after before: Findings? = nil) -> String {
            var result = [String]()
            func append(_ value: String?) {
                if let value, !result.contains(value) { result.append(value) }
            }
            for text in (reason ?? "").split(separator: "。").map(String.init) {
                if text == Self.aligned { continue }
                if text == before?.timing || text == timing || Self.oldTiming(text) {
                    append(timing)
                } else if comparedHeads
                    && (text == before?.heads || text == heads
                        || text.range(of: #"^图像识别到 \d+ 个符头，电子谱有 \d+ 个，请核对和弦和时值$"#, options: .regularExpression) != nil)
                {
                    append(heads)
                } else {
                    append(text)
                }
            }
            if let before {
                if timing != before.timing { append(timing) }
                if heads != before.heads { append(heads) }
            }
            return result.isEmpty ? Self.aligned : result.joined(separator: "。")
        }
    }

    struct Bar {
        var notes: [StaffNote] = []
        var rests: [RestMark] = []
        func intervals(_ hand: Hand) -> [(Double, Double)] {
            var spans = notes.filter { $0.hand == hand }.map { ($0.beat, $0.beat + $0.length) }
            spans += rests.filter { $0.hand == hand }.map { ($0.beat, $0.beat + $0.length) }
            return spans.sorted { $0.0 < $1.0 }
        }
        func issue(_ hand: Hand, from: Double, to: Double, origin: Double? = nil) -> String? {
            func beats(_ value: Double) -> String {
                let t = Int((value * 10080).rounded())
                if t % 10080 == 0 { return String(t / 10080) }
                if t % 105 == 0 && t % 315 != 0 {
                    for d in [3, 6, 12, 24, 48, 96] where (t * d) % 10080 == 0 {
                        let whole = t / 10080
                        return (whole == 0 ? "" : "\(whole) 又 ") + "\(t % 10080 * d / 10080)/\(d)"
                    }
                }
                return String(format: "%.3f", value)
                    .replacingOccurrences(of: "\\.?0+$", with: "", options: .regularExpression)
            }
            func gap(_ beginning: Double, _ end: Double) -> String {
                "\(hand.rawValue)第 \(beats(beginning - (origin ?? from) + 1)) 拍起空了 \(beats(end-beginning)) 拍，请核对音符或休止"
            }
            var time = from
            for (start, end) in intervals(hand) {
                if start > time + 0.003 { return gap(time, min(start, to)) }
                if end > to + 0.003 { return hand.rawValue + "时值超出小节 \(beats(end-to)) 拍" }
                time = max(end, time)
            }
            if time < to - 0.003 { return gap(time, to) }
            return nil
        }
        func findings(_ hands: [Hand], from start: Double, to end: Double, origin: Double, expected: Int?) -> Findings
        {
            let gaps = hands.compactMap { issue($0, from: start, to: end, origin: origin) }
            var result = Findings(timing: gaps.isEmpty ? nil : gaps.joined(separator: "，"))
            if let expected {
                result.comparedHeads = true
                let actual = notes.reduce(0) { $0 + 1 + $1.graces.count }
                if actual != expected { result.heads = "图像识别到 \(expected) 个符头，电子谱有 \(actual) 个，请核对和弦和时值" }
            }
            return result
        }
        var fingerprint: [String] {
            let attacks = notes.map { n in
                "\(n.hand.rawValue) \(n.pitch) \(n.beat.roundedToTick) \(n.length.roundedToTick) \(n.tieIn) \(n.tieOut) \(n.graces.map(\.pitch))"
            }
            let silent = rests.filter { $0.hidden != true }
                .map { "\($0.hand.rawValue) r \($0.beat.roundedToTick) \($0.length.roundedToTick)" }
            return (attacks + silent).sorted()
        }
    }
    static func bars(_ l: Lesson) -> [Int: Bar] {
        var map = [Int: Bar]()
        for note in l.parts { map[1 + Int(note.beat) / l.meter, default: Bar()].notes.append(note) }
        for rest in l.restMarks { map[1 + Int(rest.beat) / l.meter, default: Bar()].rests.append(rest) }
        return map
    }
    /// A missing beam/flag in an optical export sometimes puts a final
    /// attack past the barline. Never synthesize a tie to the next measure.
    /// Keep the attack, limit just that duration and flag it for review.
    /// Valid, user-supplied digital scores never go through this repair.
    static func limitOpticalSpill(_ l: inout Lesson) {
        let unit = Double(l.meter)
        var reasons = l.reviewReasons ?? [:]
        var notes = l.parts
        func remaining(_ t: Double) -> Double { (floor(t / unit) + 1) * unit - t }
        for i in notes.indices {
            let n = notes[i]
            let available = remaining(n.beat)
            if n.length > available + 0.002 {
                notes[i].key = Target(n.pitch, n.finger, available.roundedToTick)
                add(n.hand.rawValue + "末音已收在小节线内，请核对符尾", at: Int(n.beat) / l.meter + 1, to: &reasons)
            }
        }
        l.engraved = notes
        for i in l.restMarks.indices {
            let r = l.restMarks[i]
            let available = remaining(r.beat)
            if r.length > available + 0.002 {
                let bar = Int(r.beat) / l.meter + 1
                l.restMarks[i].length = available.roundedToTick
                add(r.hand.rawValue + "休止跨过小节线，请核对时值", at: bar, to: &reasons)
                if notes.contains(where: { $0.hand == r.hand && abs($0.beat - r.beat) < 0.001 && $0.voice != r.voice }
                ) {
                    l.restMarks[i].hidden = true
                }
            }
        }
        l.reviewReasons = reasons.isEmpty ? nil : reasons
    }
    /// Recompute only stored fields when opening an existing draft. This
    /// must neither create a new review nor revoke an explicit confirmation.
    static func refresh(_ l: inout Lesson, opening: Bool) {
        if opening && (l.systems == nil || (l.reviewReasons == nil && l.confirmedReviews == nil)) { return }
        let map = bars(l)
        let unit = Double(l.meter)
        let hands = l.validHands.filter { $0 != .both }
        let partial = l.shortBars ?? []
        var heads = [Int: Int]()
        for line in l.systems ?? [] {
            for m in line.measures { heads[m.bar] = m.opticalHeads }
        }
        var reasons = l.reviewReasons ?? [:]
        for i in 1...l.bars {
            if opening && reasons[i] == nil && l.confirmedReviews?[i] == nil { continue }
            let data = map[i] ?? Bar()
            let origin = Double(i - 1) * unit
            var start = origin
            var end = start + unit
            if let short = partial.first(where: { $0.bar == i }) {
                if short.pickup { start = end - short.beats } else { end = start + short.beats }
            }
            let live = data.findings(hands, from: start, to: end, origin: origin, expected: heads[i])
            if let reason = reasons[i] { reasons[i] = live.updating(reason) }
            if opening {
                if let history = l.confirmedReviews?[i] { l.confirmedReviews?[i] = live.updating(history) }
            } else {
                if let timing = live.timing { add(timing, at: i, to: &reasons) }
                if let count = live.heads { add(count, at: i, to: &reasons) }
            }
        }
        l.reviewReasons = reasons.isEmpty ? nil : reasons
    }
    static func run(_ l: inout Lesson) {
        refresh(&l, opening: false)
        var reasons = l.reviewReasons ?? [:]
        for bar in l.checkBars where reasons[bar] == nil { reasons[bar] = "请核对时值、谱号与双手分配" }
        // Both sides of an unpaired tie deserve review. A successful link
        // suppresses one attack, a phrase slur never does.
        let arcs = l.curves().filter { $0.kind == .tie }
        let starts = Set(arcs.map(\.from))
        let ends = Set(arcs.map(\.to))
        for n in l.parts where (n.tieIn && !ends.contains(n)) || (n.tieOut && !starts.contains(n)) {
            add("延音线缺少相邻的同音端点", at: 1 + Int(n.beat) / l.meter, to: &reasons)
        }
        if let lines = l.systems, lines.flatMap(\.measures).map(\.bar) != Array(1...l.bars) {
            l.systems = nil
            l.warnings.append("原谱的小节数与电子谱不一致，已关闭原谱跟随。")
        }
        l.reviewReasons = reasons.isEmpty ? nil : reasons
        l.checkBars = reasons.keys.sorted()
        if l.verifiedBars != nil { l.verifiedBars = (1...l.bars).filter { reasons[$0] == nil } }
    }
    /// Only compare scans whose page/system structure matches. Never merge
    /// halves of different bars, or silently accept the larger note count.
    static func compare(_ first: Lesson, _ second: Lesson, expectedStaves: Int) -> Lesson {
        func cost(_ l: Lesson) -> Int {
            let staves = l.systems?.reduce(0) { $0 + ($1.opticalStaves ?? 2) } ?? 0
            let missing = staves == 0 ? 12 : abs(staves - expectedStaves)
            return 8 * missing + 3 * l.checkBars.count + (l.validHands.contains(.both) ? 0 : 40)
        }
        var winner = cost(first) <= cost(second) ? first : second
        let other = winner.id == first.id ? second : first
        guard winner.bars == other.bars, winner.meter == other.meter, winner.denominator == other.denominator,
            let a = winner.systems, let b = other.systems,
            a.map({ $0.measures.count }) == b.map({ $0.measures.count })
        else {
            winner.warnings.insert("两次识别的谱行或小节划分不一致，请对照原谱确认完整性。", at: 0)
            return winner
        }
        let primary = bars(winner)
        let alternate = bars(other)
        var reasons = winner.reviewReasons ?? [:]
        var count = 0
        for i in 1...winner.bars where primary[i]?.fingerprint != alternate[i]?.fingerprint {
            count += 1
            add("两种清晰度下音高、时值或休止不一致", at: i, to: &reasons)
        }
        winner.reviewReasons = reasons.isEmpty ? nil : reasons
        winner.checkBars = reasons.keys.sorted()
        if count > 0 { winner.warnings.insert("两次识别有 \(count) 个小节存在差异，已标在原谱下方。", at: 0) }
        return winner
    }
}

/// Estimate interline spacing from runs of five parallel lines. Do not
/// upscale full-resolution scans or infer a staff grid from a single edge.
struct RasterScale {
    let space: Double
    let staves: Int
    struct Row {
        var top: Double
        var bottom: Double
        // Normalized x coordinates of interior rules connecting both staves.
        // Nil means the page does not give enough evidence to count bars.
        var rules: [Double]?
        var count: Int
        var spacing: Double
    }
    let rows: [Row]
    init?(_ page: CGPDFPage, turn: Int, longEdge: Double = 2600) {
        guard let image = Self.render(page, turn: turn, longEdge: longEdge, enhance: false) else { return nil }
        self.init(image)
    }
    static func render(_ page: CGPDFPage, turn: Int, longEdge: Double, enhance: Bool, color: Bool = false) -> CGImage?
    {
        let box = page.getBoxRect(.cropBox)
        guard box.width > 0, box.height > 0, box.width.isFinite, box.height.isFinite,
            (160...4300).contains(longEdge)
        else { return nil }
        let sideways = (Int(page.rotationAngle) / 90 + turn) % 2 != 0
        let width = sideways ? box.height : box.width
        let height = sideways ? box.width : box.height
        let factor = longEdge / max(width, height)
        guard factor.isFinite, factor > 0 else { return nil }
        let w = Int((width * factor).rounded())
        let h = Int((height * factor).rounded())
        guard w >= 160, h >= 160, w <= 4300, h <= 4300,
            let context = ScanInk.canvas(w, h, color: color)
        else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.interpolationQuality = .high
        // getDrawingTransform alone can leave a small PDF unscaled inside
        // the larger canvas, invalidating every page coordinate.
        context.scaleBy(x: Double(w) / width, y: Double(h) / height)
        let natural = CGRect(x: 0, y: 0, width: width, height: height)
        context.concatenate(
            page.getDrawingTransform(.cropBox, rect: natural, rotate: Int32(turn * 90), preserveAspectRatio: true))
        context.drawPDFPage(page)
        if !color, enhance, let bytes = context.data?.assumingMemoryBound(to: UInt8.self) {
            let curve = (0...255).map { UInt8(clamping: ($0 - 147) * 3 + 140) }
            for i in 0..<(w * h) { bytes[i] = curve[Int(bytes[i])] }
        }
        return context.makeImage()
    }
    init?(_ image: CGImage) {
        let w = image.width
        let h = image.height
        guard w >= 160, h >= 160, w <= 4300, h <= 4300 else { return nil }
        guard
            let context = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var bands = [Double]()
        var start: Int?
        for y in 0..<h {
            var dark = 0
            for x in stride(from: 0, to: w, by: 2) where bytes[y * w + x] < 168 { dark += 1 }
            if dark * 2 > Int(0.34 * Double(w)) {
                if start == nil { start = y }
            } else if let y0 = start {
                if y - y0 <= 9 { bands.append(Double(y0 + y - 1) * 0.5) }
                start = nil
            }
        }
        var intervals = [Double]()
        var stacks = [[Int]]()
        var i = 0
        while i + 4 < bands.count {
            // A horizontal beam or a patch of noise can split a line
            // into two bands. Keep five equally spaced bands in order.
            var matched = false
            for end in (i + 4)...min(i + 5, bands.count - 1) {
                let gap = (bands[end] - bands[i]) / 4
                guard (3.5...64).contains(gap) else { continue }
                var next = i + 1
                var ys = [Int(bands[i].rounded())]
                for k in 1...4 {
                    let y = bands[i] + Double(k) * gap
                    let margin = max(1.6, gap * 0.11)
                    while next < end && bands[next] < y - margin { next += 1 }
                    guard next <= end, abs(bands[next] - y) < margin else { break }
                    ys.append(Int(bands[next].rounded()))
                    next += 1
                }
                if ys.count == 5 {
                    intervals.append(gap)
                    stacks.append(ys)
                    i = end + 1
                    matched = true
                    break
                }
            }
            if !matched { i += 1 }
        }
        guard intervals.count >= 2 else { return nil }
        space = median(intervals)
        staves = intervals.count
        var lines = [Row]()
        let typical = space
        let n = intervals.count
        if intervals.allSatisfy({ abs($0 - typical) < 0.2 * $0 }) {
            func paired(_ size: Int) -> [Row] {
                guard n.isMultiple(of: size) else { return [] }
                var rows = [Row]()
                for i in stride(from: 0, to: n, by: size) {
                    let linesY = stacks[i + size - 2] + stacks[i + size - 1]
                    guard (6...28).contains(Double(linesY[5] - linesY[0]) / typical) else { return [] }
                    let rules = Self.barLines(bytes, w, linesY, typical)
                    rows.append(
                        Row(
                            top: Double(stacks[i][0]) / Double(h), bottom: Double(linesY[9]) / Double(h),
                            rules: rules, count: size, spacing: typical / Double(h)))
                }
                return rows
            }
            lines = paired(2)
            // In a piano/vocal arrangement the top staff is independent.
            // A chain of rules connecting the lower pair proves its grouping.
            if lines.isEmpty || lines.contains(where: { $0.rules == nil }) {
                let trios = paired(3)
                if !trios.isEmpty && trios.allSatisfy({ $0.rules != nil })
                    && trios.count > lines.filter({ $0.rules != nil }).count
                {
                    lines = trios
                }
            }
            if !lines.contains(where: { $0.rules != nil }) { lines = [] }
        }
        rows = lines
    }
    /// Search between two five-line bands for vertical strokes spanning *both*
    /// staves and the empty space in the middle. Stems rarely cover the gap.
    /// Reject uncertain counts instead of fabricating a barline.
    private static func barLines(_ pixels: UnsafePointer<UInt8>, _ w: Int, _ ys: [Int], _ step: Double) -> [Double]? {
        let start = ys[0]
        let end = ys[9]
        let gap = (ys[4] + 1)..<ys[5]
        guard gap.count > 2 else { return nil }
        var columns = [Int]()
        var spans = [Int]()
        for x in 1..<(w - 1) {
            var lineInk = 0
            for y in ys where pixels[y * w + x] < 196 { lineInk += 1 }
            if lineInk > 5 { spans.append(x) }
            guard lineInk >= 3 else { continue }
            func ink(_ y: Int) -> Bool {
                let offset = y * w + x
                return pixels[offset] < 185 || pixels[offset - 1] < 180 || pixels[offset + 1] < 180
            }
            var middle = 0
            for y in gap where ink(y) { middle += 1 }
            guard Double(middle) >= Double(gap.count) * 0.79 else { continue }
            var hits = middle
            for y in start...ys[4] where ink(y) { hits += 1 }
            for y in ys[5]...end where ink(y) { hits += 1 }
            if Double(hits) >= Double(end - start + 1) * 0.82 { columns.append(x) }
        }
        guard let lo = spans.first, let hi = spans.last, hi - lo > w / 2 else { return nil }
        var rules = [Double]()
        var i = 0
        while i < columns.count {
            let first = columns[i]
            i += 1
            while i < columns.count && Double(columns[i] - columns[i - 1]) < step * 1.25 { i += 1 }
            let x = Double(first + columns[i - 1]) * 0.5
            if x - Double(lo) > step * 2.6 && Double(hi) - x > step * 2.6 { rules.append(x / Double(w)) }
        }
        guard !rules.isEmpty, rules.count < 16 else { return nil }
        return rules
    }
    func resized(_ image: CGImage, alternate: Bool) -> CGImage {
        let scale = min(
            3980.0 / Double(max(image.width, image.height)),
            (alternate ? 20 : 21.5) / max(3.5, (space * 2).rounded() / 2))
        guard scale > 1.06 else { return image }
        let w = Int((Double(image.width) * scale).rounded())
        let h = Int((Double(image.height) * scale).rounded())
        guard
            let canvas = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return image }
        canvas.interpolationQuality = .high
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        if !alternate, let bytes = canvas.data?.assumingMemoryBound(to: UInt8.self) {
            let curve = (0...255).map { UInt8(cap(($0 - 166) * 4 + 140, 0, 255)) }
            for i in 0..<(w * h) { bytes[i] = curve[Int(bytes[i])] }
        }
        return canvas.makeImage() ?? image
    }
}

/// Independent geometric evidence. Matching XML and OMR lengths alone
/// cannot catch a stave that was lost before both files were generated.
struct OpticalAudit {
    let pages: [Int: RasterScale]
    let range: ClosedRange<Int>
    struct Report {
        var missing = 0
        var staff = 0
        var rules = 0
        var suspect = Set<Int>()
        var affected = Set<Int>()
        var conflict: Bool { missing + staff + rules > 0 }
        func order(_ l: Lesson) -> [Int] {
            [missing, staff, rules, l.validHands.contains(.both) ? 0 : 1, l.checkBars.count]
        }
    }
    func test(_ l: Lesson) -> Report {
        var report = Report()
        guard let lines = l.systems, !lines.isEmpty else {
            report.missing = max(1, range.count - l.sourcePages.count)
            report.affected = Set(range)
            return report
        }
        let grouped = Dictionary(grouping: lines, by: \.page)
        let dual = lines.filter { $0.opticalStaves == 2 }.count > lines.count / 2
        for p in range {
            guard let real = grouped[p], !real.isEmpty else {
                report.missing += 1
                report.affected.insert(p)
                continue
            }
            let expected = pages[p]?.rows ?? []
            if expected.isEmpty {
                for row in real where dual && row.opticalStaves == 1 {
                    report.staff += 1
                    report.affected.insert(p)
                    report.suspect.formUnion(row.measures.map(\.bar))
                }
                continue
            }
            // If the image detector missed a faint row, do not penalise a
            // consistent piano system that actually contains more staves.
            if expected.count < real.count && real.allSatisfy({ $0.opticalStaves == 2 }) { continue }
            if real.count != expected.count {
                report.staff += abs(real.count - expected.count)
                report.affected.insert(p)
                report.suspect.formUnion(real.flatMap(\.measures).map(\.bar))
                continue
            }
            for (row, image) in zip(real, expected) {
                let count = row.opticalStaves ?? image.count
                if count != image.count || abs(row.staffTop - image.top) > 0.025
                    || abs(row.staffBottom - image.bottom) > 0.025
                {
                    report.staff += 1
                } else if var marks = image.rules {
                    if let first = row.measures.first, first.startsRepeat == true,
                        let x = first.slots.first?.x, let header = marks.first, header < x && header < first.right
                    {
                        marks.removeFirst()
                    }
                    let found = row.measures.dropLast().map(\.right)
                    if marks.count == found.count && zip(marks, found).allSatisfy({ abs($0 - $1) < 0.022 }) {
                        continue
                    }
                    report.rules += 1
                } else {
                    continue
                }
                report.affected.insert(p)
                report.suspect.formUnion(row.measures.map(\.bar))
            }
        }
        return report
    }
    func checked(_ l: Lesson, retried: Bool = false) -> Lesson {
        var result = l
        let status = test(l)
        if status.conflict {
            let pages = status.affected.sorted().map(String.init).joined(separator: "、")
            result.warnings.insert("第 \(pages) 页的谱行或小节线未完全对齐，可能有漏读，请对照原稿。", at: 0)
            var reasons = l.reviewReasons ?? [:]
            for i in status.suspect { ScoreAudit.add("原图和识别结果的谱行或小节线不一致", at: i, to: &reasons) }
            result.reviewReasons = reasons.isEmpty ? nil : reasons
            result.checkBars = reasons.keys.sorted()
        } else if retried {
            result.warnings.append("已重新调整清晰度，按原图的谱行和小节线选取识别结果。")
        }
        return result
    }
}
