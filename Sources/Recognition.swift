import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// The helper is an independent batch process. It sees a copy of the selected
/// pages, and receives an isolated working directory for each recognition.
struct ScanOptions: Sendable {
    var first = 1
    var last = 1
    var enhance = false
    var turn = 0
    var deskew = false
    enum Pass: Sendable { case standard, contrast, reduced }
    var pass: Pass = .standard
}
struct ScanProgress: Sendable {
    var phase: String
    var fraction: Double
    init(_ text: String, _ part: Double) {
        phase = text
        fraction = part
    }
}
enum Recognition {
    static let imageTypes: Set<String> = ["jpg", "jpeg", "png", "tif", "tiff", "heic", "heif", "webp"]
    static let digital: Set<String> = ["mid", "midi", "xml", "mxl", "musicxml"]
    static let helperPath = "Contents/Helpers/Audiveris.app/Contents/MacOS/Audiveris"
    static var helper: URL { Bundle.main.bundleURL.appendingPathComponent(helperPath) }
    static var bundled: Bool { FileManager.default.isExecutableFile(atPath: helper.path) }
    static var example: URL? { Bundle.main.url(forResource: "五指阶梯", withExtension: "pdf") }
    static func inspect(_ url: URL) throws -> Int {
        let file = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard file.isRegularFile == true, (file.fileSize ?? 0) > 0 else { throw ScoreFailure("请选取已经下载到 Mac 的乐谱文件。") }
        guard (file.fileSize ?? 0) < 256 * 1024 * 1024 else { throw ScoreFailure("乐谱超过 256 MB，请先选取需要练习的几页。") }
        let ext = url.pathExtension.lowercased()
        if digital.contains(ext) { return 0 }
        if ext == "pdf" {
            guard let pdf = PDFDocument(url: url), !pdf.isLocked, pdf.pageCount > 0 else {
                throw ScoreFailure("无法打开 PDF。请先解锁或另存为有效的 PDF。")
            }
            return pdf.pageCount
        }
        guard imageTypes.contains(ext), let src = CGImageSourceCreateWithURL(url as CFURL, nil),
            CGImageSourceGetCount(src) > 0
        else {
            throw ScoreFailure("请选 PDF、五线谱图片、MusicXML、MXL 或 MIDI。")
        }
        return 1
    }
    static func thumbnail(_ url: URL, page: Int, turn: Int = 0, size: Int = 1800) -> NSImage? {
        if url.pathExtension.lowercased() == "pdf" {
            guard let pdf = PDFDocument(url: url), page > 0, page <= pdf.pageCount, let sheet = pdf.page(at: page - 1)
            else { return nil }
            sheet.rotation = (sheet.rotation + 90 * turn) % 360
            return sheet.thumbnail(of: CGSize(width: size, height: size), for: .cropBox)
        }
        guard let image = try? bitmap(url, longEdge: size, turn: turn, enhance: false, deskew: false) else {
            return nil
        }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
    static func bitmap(_ url: URL, longEdge: Int, turn: Int, enhance: Bool, deskew: Bool, color: Bool = false) throws
        -> CGImage
    {
        let failure = ScoreFailure("无法读取照片。请导出为 PNG 或 JPEG 再试。")
        let settings: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: longEdge,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let src = CGImageSourceCreateThumbnailAtIndex(source, 0, settings as CFDictionary)
        else { throw failure }
        if !color && turn == 0 && !enhance && !deskew
            && [.none, .noneSkipFirst, .noneSkipLast].contains(src.alphaInfo)
        {
            return src
        }
        let correction = deskew ? DocumentLines.angle(src) : 0
        let angle = correction - Double(turn % 4) * Double.pi / 2
        let w = Double(src.width)
        let h = Double(src.height)
        let width = Int(ceil(abs(cos(angle) * w) + abs(sin(angle) * h) - 1e-8))
        let height = Int(ceil(abs(cos(angle) * h) + abs(sin(angle) * w) - 1e-8))
        guard
            let canvas = ScanInk.canvas(width, height, color: color)
        else { throw failure }
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: width, height: height))
        canvas.translateBy(x: Double(width) / 2, y: Double(height) / 2)
        canvas.rotate(by: angle)
        canvas.interpolationQuality = .high
        canvas.draw(src, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        if !color, enhance, let data = canvas.data?.assumingMemoryBound(to: UInt8.self) {
            let curve = (0...255).map { UInt8(cap(Int((Double($0) - 124) * 1.30 + 135), 0, 255)) }
            for i in 0..<(width * height) { data[i] = curve[Int(data[i])] }
        }
        guard let result = canvas.makeImage() else { throw failure }
        return result
    }
    static func prepare(_ url: URL, _ options: ScanOptions, at root: URL, total: Int, image: CGImage? = nil) throws
        -> URL
    {
        if url.pathExtension.lowercased() == "pdf" {
            if options.pass == .contrast {
                let dst = root.appendingPathComponent("score.tiff")
                try renderPages(url, options: options, to: dst)
                return dst
            }
            let dst = root.appendingPathComponent("score.pdf")
            if let cg = CGPDFDocument(url as CFURL),
                options.pass == .reduced
                    || (options.first...options.last)
                        .contains(where: { i in
                            guard let box = cg.page(at: i)?.getBoxRect(.cropBox) else { return true }
                            return !(655...1010).contains(max(box.width, box.height))
                        })
            {
                try resizedPDF(cg, options, to: dst)
            } else if options.first == 1 && options.last == total && options.turn == 0 {
                try FileManager.default.copyItem(at: url, to: dst)
            } else {
                guard let pdf = PDFDocument(url: url), !pdf.isLocked else { throw ScoreFailure("无法打开 PDF。") }
                let doc = PDFDocument()
                for i in options.first...options.last {
                    guard let sheet = pdf.page(at: i - 1) else { throw ScoreFailure("无法读取第 \(i) 页。") }
                    sheet.rotation = (sheet.rotation + 90 * options.turn) % 360
                    doc.insert(sheet, at: doc.pageCount)
                }
                guard doc.write(to: dst) else { throw ScoreFailure("无法提取选中的 PDF 页面。") }
            }
            return dst
        }
        let dst = root.appendingPathComponent("score.png")
        let bitmap =
            try image
            ?? bitmap(
                url, longEdge: 3980, turn: options.turn, enhance: options.enhance, deskew: options.deskew)
        guard let writer = CGImageDestinationCreateWithURL(dst as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw ScoreFailure("无法创建临时图像。") }
        CGImageDestinationAddImage(writer, bitmap, nil)
        guard CGImageDestinationFinalize(writer) else { throw ScoreFailure("图像转存失败，请检查磁盘空间。") }
        return dst
    }
    /// Keep one full-resolution page in memory at a time. A single lossless
    /// multi-page image lets the recognizer carry meter, clefs and slurs
    /// across page breaks, including pages without a printed time signature.
    static func renderPages(_ url: URL, options: ScanOptions, to dst: URL) throws {
        let error = ScoreFailure("无法生成临时谱页。请检查源文件和剩余空间。")
        let range = options.first...options.last
        guard let doc = CGPDFDocument(url as CFURL),
            let writer = CGImageDestinationCreateWithURL(
                dst as CFURL, UTType.tiff.identifier as CFString, range.count, nil)
        else { throw error }
        let settings: [CFString: Any] = [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 5]]
        for i in range {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = doc.page(at: i),
                    let image = RasterScale.render(page, turn: options.turn, longEdge: 3670, enhance: true)
                else { throw error }
                CGImageDestinationAddImage(writer, image, settings as CFDictionary)
            }
        }
        guard CGImageDestinationFinalize(writer) else { throw error }
    }
    static func read(
        _ url: URL, options: ScanOptions, using executable: URL? = nil,
        progress: @escaping @Sendable (ScanProgress) -> Void = { _ in }
    ) async throws -> Lesson {
        try Task.checkCancellation()
        let total = try inspect(url)
        if total == 0 {
            progress(ScanProgress("读取双手声部与拍号", 0.3))
            return try ScoreCodec.readFile(url)
        }
        let helper = executable ?? self.helper

        guard options.first >= 1, options.last >= options.first, options.last <= total else {
            throw ScoreFailure("所选页码超出文件范围。")
        }
        let pages = options.last - options.first + 1
        guard pages <= 40 else { throw ScoreFailure("请一次选取至多 40 页，以便本地识谱和逐段校对。") }
        progress(ScanProgress("准备 \(pages) 页乐谱", 0.02))
        if url.pathExtension.lowercased() == "pdf" && options.turn == 0 {
            progress(ScanProgress("读取 PDF 内嵌乐谱符号", 0.034))
            if var v = try VectorDecoder.read(url, first: options.first, last: options.last) {
                try Task.checkCancellation()
                v.sourceLast = options.last
                ScoreAudit.run(&v)
                progress(ScanProgress("已核对符头数量和双手时值", 1))
                return v
            }
        }
        guard FileManager.default.isExecutableFile(atPath: helper.path) else {
            throw ScoreFailure("此副本未附带识谱引擎。请打开完整版键间，或直接导入电子谱。")
        }
        if imageTypes.contains(url.pathExtension.lowercased()) {
            let source = try bitmap(
                url, longEdge: 3980, turn: options.turn, enhance: options.enhance, deskew: options.deskew)
            try Task.checkCancellation()
            let grid = RasterScale(source)
            let check = OpticalAudit(pages: grid.map { [1: $0] } ?? [:], range: 1...1)
            let curves = grid == nil ? nil : RasterCurves(source)
            func inspectCurves(_ l: Lesson) -> Lesson {
                guard let grid, let curves else { return l }
                var score = l
                curves.recover(&score, grid: grid)
                CrossStaff.recover(&score, audit: check) { _ in curves.image }
                HollowHeads.recover(&score, audit: check) { _ in curves.image }
                return score
            }
            if let scale = grid, scale.space < 13.5 {
                var first: Lesson?
                do {
                    first = try await recognize(
                        url, options: options, helper: helper, total: total,
                        image: scale.resized(source, alternate: false), proof: curves, grid: grid
                    ) { v in
                        progress(ScanProgress("精读谱线 · " + v.phase, 0.48 * v.fraction))
                    }
                    first = first.map(inspectCurves)
                } catch is CancellationError { throw CancellationError() } catch { try Task.checkCancellation() }
                try Task.checkCancellation()
                do {
                    let other = try await recognize(
                        url, options: options, helper: helper, total: total,
                        image: scale.resized(source, alternate: true), proof: curves, grid: grid
                    ) { v in
                        progress(ScanProgress("比对小节 · " + v.phase, 0.48 + 0.5 * v.fraction))
                    }
                    let second = inspectCurves(other)
                    let result: Lesson
                    if let first, check.test(first).conflict != check.test(second).conflict {
                        result = check.test(first).conflict ? second : first
                    } else {
                        result = first.map { ScoreAudit.compare($0, second, expectedStaves: scale.staves) } ?? second
                    }
                    progress(ScanProgress("可以试听校对", 1))
                    return check.checked(result)
                } catch is CancellationError { throw CancellationError() } catch {
                    try Task.checkCancellation()
                    guard var first else { throw error }
                    first.warnings.append("第二次读取没有成功，已保留第一次的结果。")
                    return check.checked(first)
                }
            }
            let lesson = try await recognize(
                url, options: options, helper: helper, total: total, image: source, proof: curves, grid: grid,
                progress: progress)
            return check.checked(inspectCurves(lesson))
        }
        let range = options.first...options.last
        var grids = [Int: RasterScale]()
        if let file = CGPDFDocument(url as CFURL) {
            for i in range {
                try Task.checkCancellation()
                guard let page = file.page(at: i) else { continue }
                let grid = RasterScale(page, turn: options.turn)
                if grid?.rows.isEmpty != false {
                    grids[i] = RasterScale(page, turn: options.turn, longEdge: 3100) ?? grid
                } else {
                    grids[i] = grid
                }
            }
        }
        let audit = OpticalAudit(pages: grids, range: range)
        // Bounded retries only when XML is missing or the two independent
        // measurements of the printed page disagree. Keep whole renditions.
        let passes: [ScanOptions.Pass] = [.standard, .contrast, .reduced]
        var best: Lesson?
        var failure: Error?
        var attempts = 0
        for (i, pass) in passes.enumerated() {
            try Task.checkCancellation()
            var scan = options
            scan.pass = pass
            attempts += 1
            do {
                let result = try await recognize(url, options: scan, helper: helper, total: total, image: nil) { v in
                    let offset = [0.04, 0.65, 0.83][i]
                    let label = i == 0 ? v.phase : "重读谱线 · " + v.phase
                    progress(ScanProgress(label, offset + (i == 0 ? 0.60 : 0.16) * v.fraction))
                }
                let score = audit.test(result)
                if best.map({ score.order(result).lexicographicallyPrecedes(audit.test($0).order($0)) }) ?? true {
                    best = result
                }
                let retryRhythm = i == 0 && !grids.isEmpty && result.checkBars.count >= max(2, result.bars / 14)
                if !score.conflict && !retryRhythm { break }
                if i > 0, let best, !audit.test(best).conflict { break }
            } catch is CancellationError { throw CancellationError() } catch {
                try Task.checkCancellation()
                if failure == nil { failure = error }
                if grids.isEmpty { break }
            }
        }
        guard let best else { throw failure ?? ScoreFailure("未能识别谱行。") }
        try Task.checkCancellation()
        var final = audit.checked(best, retried: attempts > 1)
        if !final.checkBars.isEmpty, let pdf = CGPDFDocument(url as CFURL) {
            func page(_ i: Int) -> CGImage? {
                guard !Task.isCancelled, let p = pdf.page(at: i) else { return nil }
                return RasterScale.render(p, turn: options.turn, longEdge: 3670, enhance: false)
            }
            CrossStaff.recover(&final, audit: audit, page: page)
            HollowHeads.recover(&final, audit: audit, page: page)
        }
        try Task.checkCancellation()
        progress(ScanProgress("可以试听校对", 1))
        return final
    }
    /// Each file restarts its printed measure and tuplet IDs at one.
    /// Offset review reasons together with the events they address.
    static func joinOpticalParts(_ results: [Lesson]) throws -> Lesson {
        guard var l = results.first else { throw ScoreFailure("没有可拼接的识谱结果。") }
        var reasons = l.reviewReasons ?? [:]
        var marks = l.restMarks
        var notes = l.parts
        var maxGroup =
            (notes.compactMap(\.rhythm) + marks.compactMap(\.rhythm)).flatMap(\.groups).map(\.id).max() ?? 0
        for piece in results.dropFirst() {
            guard piece.meter == l.meter, piece.denominator == l.denominator else {
                throw ScoreFailure("识别到多个不同拍号的乐段，请按乐段选页导入。")
            }
            let first = l.bars
            let base = Double(first * l.meter)
            guard first + piece.bars <= 1400, notes.count + piece.parts.count <= 50000 else {
                throw ScoreFailure("请分成较短乐段识别。")
            }
            // Separate files restart MusicXML tuplet numbers. Chords,
            // rests and voices of the new movement share one ID namespace.
            let groupOffset = maxGroup
            func shifted(_ rhythm: Rhythm?) -> Rhythm? {
                guard var r = rhythm else { return nil }
                for i in r.groups.indices {
                    r.groups[i].id += groupOffset
                    maxGroup = max(maxGroup, r.groups[i].id)
                }
                return r
            }
            notes += piece.parts.map {
                var n = $0
                n.beat += base
                n.rhythm = shifted(n.rhythm)
                return n
            }
            marks += piece.restMarks.map {
                var r = $0
                r.beat += base
                r.rhythm = shifted(r.rhythm)
                return r
            }
            l.clefs =
                (l.clefs ?? [])
                + (piece.clefs ?? [])
                .map {
                    var v = $0
                    v.beat += base
                    return v
                }
            l.pedalSigns =
                (l.pedalSigns ?? [])
                + (piece.pedalSigns ?? [])
                .map {
                    var v = $0
                    v.beat += base
                    return v
                }
            if l.fifths(at: first, offset: Double(l.meter)) != piece.keySignature {
                l.keyChanges = (l.keyChanges ?? []) + [KeyChange(bar: first + 1, fifths: piece.keySignature)]
            }
            l.keyChanges =
                (l.keyChanges ?? [])
                + (piece.keyChanges ?? [])
                .map {
                    var k = $0
                    k.bar += first
                    return k
                }
            l.shortBars =
                (l.shortBars ?? [])
                + (piece.shortBars ?? [])
                .map {
                    var k = $0
                    k.bar += first
                    return k
                }
            l.sourcePages += piece.sourcePages.map { first + $0 }
            l.checkBars += piece.checkBars.map { first + $0 }
            for (bar, reason) in piece.reviewReasons ?? [:] where (1...piece.bars).contains(bar) {
                ScoreAudit.add(reason, at: first + bar, to: &reasons)
            }
            l.barCount = first + piece.bars
            l.addNavigation(
                (piece.navigation ?? [])
                    .map {
                        var mark = $0
                        mark.bar += first
                        return mark
                    })
            for w in piece.warnings where !l.warnings.contains(w) { l.warnings.append(w) }
        }
        l.engraved = notes
        l.restMarks = marks
        l.reviewReasons = reasons.isEmpty ? nil : reasons
        l.checkBars = Set(l.checkBars).union(reasons.keys).sorted()
        return l
    }
    private static func recognize(
        _ url: URL, options: ScanOptions, helper: URL, total: Int, image: CGImage?,
        proof: RasterCurves? = nil, grid: RasterScale? = nil,
        progress: @escaping @Sendable (ScanProgress) -> Void
    ) async throws -> Lesson {
        let fm = FileManager.default
        let pages = options.last - options.first + 1
        let root = fm.temporaryDirectory.appendingPathComponent("KeyflowOMR-" + UUID().uuidString, isDirectory: true)
        let out = root.appendingPathComponent("output")
        let home = root.appendingPathComponent("home")
        let tmp = root.appendingPathComponent("tmp")
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        for u in [home, out, tmp] { try fm.createDirectory(at: u, withIntermediateDirectories: true) }
        let src = try prepare(url, options, at: root, total: total, image: image)
        try Task.checkCancellation()
        let log = root.appendingPathComponent("recognition.log")
        try Data().write(to: log)
        let channel = try FileHandle(forWritingTo: log)
        defer { try? channel.close() }
        let worker = Process()
        worker.executableURL = helper
        worker.currentDirectoryURL = root
        worker.standardInput = FileHandle.nullDevice
        worker.standardOutput = channel
        worker.standardError = channel
        worker.arguments = ["-batch", "-transcribe", "-export", "-output", out.path, "--", src.path]
        worker.environment = [
            "HOME": home.path, "TMPDIR": tmp.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8",
            "JAVA_TOOL_OPTIONS":
                "-Duser.home=\"\(home.path)\" -Djava.awt.headless=true -Djava.io.tmpdir=\"\(tmp.path)\" -Djava.util.prefs.userRoot=\"\(home.path)\"",
            "_JAVA_OPTIONS": "-Xmx2048m -XX:ActiveProcessorCount=4",
        ]
        progress(ScanProgress("启动本机识谱引擎", 0.06))
        do { try worker.run() } catch { throw ScoreFailure("识谱工具无法启动。请检查应用是否完整。") }
        let deadline = ProcessInfo.processInfo.systemUptime + Double(120 + 150 * pages)
        var previous = ""
        do {
            while worker.isRunning {
                try await Task.sleep(nanoseconds: 240_000_000)
                try Task.checkCancellation()
                if ProcessInfo.processInfo.systemUptime > deadline { throw ScoreFailure("识别耗时过长，请减少页数或换用更清晰的原稿。") }
                let text = logTail(log)
                if let state = stage(text, pages), state.phase != previous {
                    progress(state)
                    previous = state.phase
                }
            }
        } catch {
            if worker.isRunning { worker.terminate() }
            for _ in 0..<30 where worker.isRunning {
                try? await Task.detached { try await Task.sleep(nanoseconds: 50_000_000) }.value
            }
            if worker.isRunning { kill(worker.processIdentifier, SIGKILL) }
            worker.waitUntilExit()
            throw error
        }
        try Task.checkCancellation()
        progress(ScanProgress("核对拍号、休止与左右手", 0.95))
        let files = (try fm.contentsOfDirectory(at: out, includingPropertiesForKeys: nil))
            .filter { ["mxl", "xml", "musicxml"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard !files.isEmpty else {
            let log = logTail(log)
            if log.contains("interline") || log.contains("staff") {
                throw ScoreFailure("谱线不够清晰。请让五线谱正对镜头，拍全谱号，或试试增强对比。")
            }
            throw ScoreFailure("没有识别出完整的五线谱。请保留两行谱表、谱号和小节线。手写谱与简谱照片暂不支持。")
        }
        let name = String(url.deletingPathExtension().lastPathComponent.prefix(140))
        let results = try files.map { try ScoreCodec.readFile($0, title: name, optical: true) }
        var l = try joinOpticalParts(results)
        l.title = name
        l.caption = "五线谱识别 · \(l.bars) 小节 · \(l.parts.count) 个音"
        if worker.terminationStatus != 0 || l.sourcePages.count < pages {
            l.warnings.insert("可能有页面未完整识别。请逐页检查，必要时按页重新导入。", at: 0)
        }
        if results.count > 1 { l.warnings.insert("按顺序拼接了 \(results.count) 段，请检查段落衔接。", at: 0) }
        l.sourceFirst = options.first
        l.sourceLast = options.last
        l.sourceTurn = options.turn
        l.sourceDeskew = options.deskew
        let weak = index(out.appendingPathComponent("score.omr"), lesson: &l, options: options, source: src)
        if let systems = l.systems {
            l.sourcePages = (options.first...options.last)
                .compactMap { p in systems.first(where: { $0.page == p })?.measures.first?.bar }
        }
        if let proof, let grid { proof.confirmDurations(&l, grid: grid, samples: weak) }
        ScoreAudit.limitOpticalSpill(&l)
        ScoreAudit.run(&l)
        ScanInk.check(&l, samples: weak) { i in
            guard !Task.isCancelled else { return nil }
            if url.pathExtension.lowercased() == "pdf" {
                guard let doc = CGPDFDocument(url as CFURL), let page = doc.page(at: i) else { return nil }
                return RasterScale.render(page, turn: options.turn, longEdge: 3000, enhance: false, color: true)
            }
            return try? bitmap(
                url, longEdge: 3980, turn: options.turn, enhance: false, deskew: options.deskew, color: true)
        }
        progress(ScanProgress("可以试听校对", 1))
        return l
    }
    private static func logTail(_ url: URL) -> String {
        guard let h = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? h.close() }
        let count = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: count > 500_000 ? count - 500_000 : 0)
        return String(decoding: (try? h.read(upToCount: 500_000)) ?? Data(), as: UTF8.self)
    }
    private static func stage(_ text: String, _ pages: Int) -> ScanProgress? {
        let stages = [
            "LOAD", "BINARY", "SCALE", "GRID", "HEADERS", "STEM_SEEDS", "BEAMS", "LEDGERS", "HEADS", "STEMS",
            "REDUCTION", "CUE_BEAMS", "TEXTS", "MEASURES", "CHORDS", "CURVES", "SYMBOLS", "LINKS", "RHYTHMS", "PAGE",
        ]
        let records = text.split(separator: "\n").filter { $0.contains("StepMonitoring") }
        guard let s = records.last?.split(separator: " ").last, let index = stages.firstIndex(of: String(s)) else {
            return nil
        }
        let page = cap(records.filter { $0.hasSuffix(" LOAD") }.count, 1, pages)
        let caption: String
        switch index {
        case 0...4: caption = "寻找谱线与谱号"
        case 5...12: caption = "读取音符与符干"
        case 13...17: caption = "对齐小节与和弦"
        default: caption = "整理时值与声部"
        }
        return ScanProgress(
            (pages > 1 ? "第 \(page) / \(pages) 页 · " : "") + caption,
            0.1 + 0.82 * (Double(page - 1) + Double(index) / 20) / Double(pages))
    }
}

/// Search for the rotation that best concentrates dark strokes into parallel
/// horizontal lines. Keep the original image when the evidence is weak.
enum DocumentLines {
    static func angle(_ image: CGImage) -> Double {
        let factor = min(1, 1152 / Double(max(image.width, image.height)))
        let w = Int(Double(image.width) * factor)
        let h = Int(Double(image.height) * factor)
        guard w > 180, h > 180 else { return 0 }
        var pixels = [UInt8](repeating: 255, count: w * h)
        let ready = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let canvas = CGContext(
                    data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            canvas.interpolationQuality = .high
            canvas.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ready else { return 0 }
        var ink = [(Double, Double)]()
        for j in 2..<(h - 2) {
            for i in stride(from: w / 32, to: w - w / 32, by: 2) {
                let index = j * w + i
                if Int(pixels[index]) + 30 < min(Int(pixels[index - 2 * w]), Int(pixels[index + 2 * w]))
                    && pixels[index] < 205
                {
                    ink.append((Double(i - w / 2), Double(j)))
                }
            }
        }
        guard ink.count > 600 else { return 0 }
        func energy(_ degrees: Double) -> Double {
            var bins = [Int](repeating: 0, count: h + 320)
            let slope = tan(degrees * Double.pi / 180)
            for (x, y) in ink {
                let k = Int((y - x * slope).rounded()) + 160
                if k >= 0 && k < bins.count { bins[k] += 1 }
            }
            return bins.reduce(0) { $0 + Double($1 * $1) }
        }
        var best = 0.0
        let initial = energy(best)
        var value = initial
        for i in -40...40 {
            let a = Double(i) * 0.2
            let e = energy(a)
            if e > value {
                best = a
                value = e
            }
        }
        let around = best
        for i in -10...10 {
            let a = around + Double(i) * 0.02
            let e = energy(a)
            if e > value {
                best = a
                value = e
            }
        }
        return value > initial * 1.12 ? best * Double.pi / 180 : 0
    }
}
