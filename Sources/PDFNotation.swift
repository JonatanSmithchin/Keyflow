import CoreGraphics
import Foundation

// Read the music code points embedded by engravers, independent of the PDF's
// private glyph IDs. The same page can use a custom encoding and a CID font.
struct MusicFont {
    var glyphs = [Int: Int]()
    var advances = [Int: Double]()
    var digits = false
    var counts = false
    var cid = false
    var name = ""

    static func glyph(_ name: String) -> Int? {
        if name.hasPrefix("uni") { return Int(name.dropFirst(3).prefix(4), radix: 16) }
        let special: [String: Int] = [
            "noteheads.s2": 0xe0a4, "noteheads.s1": 0xe0a3, "noteheads.s0": 0xe0a2,
            "clefs.G": 0xe050, "clefs.G_change": 0xe050, "clefs.F": 0xe062, "clefs.F_change": 0xe062,
            "dots.dot": 0xe1e7, "scripts.staccato": 0xe4a2, "scripts.sforzato": 0xe4a0, "scripts.tenuto": 0xe4a4,
            "accidentals.natural": 0xe261, "accidentals.sharp": 0xe262, "accidentals.flat": 0xe260,
            "accidentals.doublesharp": 0xe263, "accidentals.flatflat": 0xe264,
            // Older Feta/Emmentaler encodings use signed quarter-tone steps.
            "accidentals.M4": 0xe264, "accidentals.M2": 0xe260, "accidentals.0": 0xe261,
            "accidentals.2": 0xe262, "accidentals.4": 0xe263,
            "scripts.ustaccatissimo": 0xe4a6, "scripts.dstaccatissimo": 0xe4a7,
            "scripts.arpeggio": 0xeaa9, "pedal.Ped": 0xe650, "pedal.*": 0xe655,
            "scripts.segno": 0xe047, "scripts.coda": 0xe048, "scripts.varcoda": 0xe049,
            "scripts.trill": 0xe566, "scripts.trill_element": 0xeaa4,
            "scripts.ufermata": 0xe4c0, "scripts.dfermata": 0xe4c1,
            "timesig.C44": 0xe08a, "timesig.C22": 0xe08b,
            "flags.d3": 0xe241, "flags.u3": 0xe240, "flags.d4": 0xe243, "flags.u4": 0xe242,
            "flags.ugrace": 0xe563, "flags.dgrace": 0xe564,
        ]
        if name.hasPrefix("rests."), let power = Int(name.dropFirst(6)), (0...8).contains(power) {
            return 0xe4e3 + power
        }
        return special[name]
    }
    init(_ dict: CGPDFDictionaryRef) {
        var raw: UnsafePointer<CChar>?
        if CGPDFDictionaryGetName(dict, "BaseFont", &raw), let raw {
            name = String(cString: raw)
            counts =
                name.contains("Edwin") || name.contains("Serif") || name.contains("CenturySchL")
                || name.contains("Times") || name.contains("Schoolbook")
            digits = name.contains("Emmentaler") && !name.contains("Brace")
        }
        if CGPDFDictionaryGetName(dict, "Subtype", &raw), let raw { cid = String(cString: raw) == "Type0" }
        var first: CGPDFInteger = 0
        var widths: CGPDFArrayRef?
        if CGPDFDictionaryGetInteger(dict, "FirstChar", &first), (0...65535).contains(first),
            CGPDFDictionaryGetArray(dict, "Widths", &widths), let widths
        {
            for i in 0..<min(CGPDFArrayGetCount(widths), 65536) {
                var width: CGPDFReal = 0
                if CGPDFArrayGetNumber(widths, i, &width) { advances[first + i] = width * 0.001 }
            }
        }
        var encoding: CGPDFDictionaryRef?
        var diff: CGPDFArrayRef?
        if CGPDFDictionaryGetDictionary(dict, "Encoding", &encoding), let encoding,
            CGPDFDictionaryGetArray(encoding, "Differences", &diff), let diff
        {
            var offset = 0
            for i in 0..<min(2048, CGPDFArrayGetCount(diff)) {
                var start: CGPDFInteger = 0
                if CGPDFArrayGetInteger(diff, i, &start) {
                    offset = cap(start, 0, 65536)
                } else if CGPDFArrayGetName(diff, i, &raw), let raw {
                    if let value = Self.glyph(String(cString: raw)) { glyphs[offset] = value }
                    offset += 1
                }
            }
        }
        var stream: CGPDFStreamRef?
        var format = CGPDFDataFormat.raw
        if CGPDFDictionaryGetStream(dict, "ToUnicode", &stream), let stream,
            let data = CGPDFStreamCopyData(stream, &format) as Data?, data.count <= 2_000_000
        {
            mapUnicode(String(decoding: data, as: UTF8.self))
        }
    }
    mutating func mapUnicode(_ text: String) {
        let re = try! NSRegularExpression(
            pattern: "<([0-9a-fA-F]{1,8})>|\\[|\\]|beginbfchar|endbfchar|beginbfrange|endbfrange")
        let src = text as NSString
        let tokens = re.matches(in: text, range: NSRange(location: 0, length: src.length))
            .map { src.substring(with: $0.range) }
        var i = 0
        var mode = 0
        var budget = 65536
        func number(_ token: String) -> Int? {
            token.first == "<" ? Int(token.dropFirst().dropLast(), radix: 16) : nil
        }
        while i < tokens.count && budget > 0 {
            let t = tokens[i]
            i += 1
            if t == "beginbfchar" {
                mode = 1
                continue
            }
            if t == "beginbfrange" {
                mode = 2
                continue
            }
            if t.hasPrefix("end") {
                mode = 0
                continue
            }
            guard mode > 0, let a = number(t), a <= 65535, i < tokens.count else { continue }
            var b = a
            if mode == 2 {
                guard let stop = number(tokens[i]), stop >= a, stop <= 65535 else { continue }
                b = stop
                i += 1
            }
            guard i < tokens.count else { break }
            if tokens[i] == "[" {
                i += 1
                for k in a...b {
                    guard i < tokens.count, let value = number(tokens[i]), budget > 0 else { break }
                    glyphs[k] = value
                    i += 1
                    budget -= 1
                }
            } else if let value = number(tokens[i]) {
                i += 1
                for k in a...b {
                    if budget <= 0 { break }
                    glyphs[k] = value + (k - a)
                    budget -= 1
                }
            }
        }
    }
}

struct PrintGlyph {
    var code: Int
    var x: Double
    var y: Double
    var size: Double
    var staff: Int? = nil
    var isHead: Bool { (0xe0a2...0xe0a4).contains(code) }
    var isRest: Bool { (0xe4e3...0xe4e9).contains(code) }
    var clef: StaffClef? { code == 0xe050 ? .treble : code == 0xe062 ? .bass : nil }
    var alteration: Int? { [0xe260: -1, 0xe261: 0, 0xe262: 1, 0xe263: 2, 0xe264: -2][code] }
    var center: Double { x + size * (code == 0xe0a2 ? 0.218 : 0.15) }
}
struct PrintLine {
    var a: CGPoint
    var b: CGPoint
    var width: Double
    var dx: Double { abs(a.x - b.x) }
    var dy: Double { abs(a.y - b.y) }
    var x: Double { (a.x + b.x) * 0.5 }
    var y: Double { (a.y + b.y) * 0.5 }
    var top: Double { min(a.y, b.y) }
    var bottom: Double { max(a.y, b.y) }
}
struct PrintedPage {
    var width: Double
    var height: Double
    var glyphs = [PrintGlyph]()
    var lines = [PrintLine]()
    var bars = [[CGPoint]]()
    var arcs = [[CGPoint]]()
}
private final class PDFMusicReader {
    struct State {
        var matrix = CGAffineTransform.identity
        var font = ""
        var size = 0.0
        var width = 1.0
        var leading = 0.0
    }
    var state = State()
    var stack = [State]()
    var tm = CGAffineTransform.identity
    var fonts = [String: MusicFont]()
    var page: PrintedPage
    var box: CGRect
    var path = [CGPoint]()
    var curve = false
    var overflow = false
    var budget = 300000

    init(_ bounds: CGRect) {
        box = bounds
        page = PrintedPage(width: bounds.width, height: bounds.height)
    }
    func point(_ p: CGPoint) -> CGPoint {
        let v = p.applying(state.matrix)
        return .init(x: v.x - box.minX, y: box.maxY - v.y)
    }
    var scale: Double { hypot(state.matrix.a, state.matrix.b) }
    func stamp(_ code: Int) {
        let p = point(.init(x: tm.tx, y: tm.ty))
        let size = abs(state.size) * scale * hypot(tm.a, tm.b)
        guard box.width > 0, (0...box.width).contains(p.x), (0...box.height).contains(p.y),
            size > 0.01, size < box.width, budget > 0
        else { return }
        page.glyphs.append(PrintGlyph(code: code, x: p.x, y: p.y, size: size))
        budget -= 1
    }
    // A text "8va" is different from an isolated bar number or fingering.
    // A corresponding dashed rule and closing hook are still required.
    func octaveText(_ bytes: [UInt8]) -> Bool {
        let word = String(decoding: bytes, as: UTF8.self).lowercased()
        let codes = ["8va": 0xe511, "8vb": 0xe512, "8ba": 0xe512, "15ma": 0xe515, "15mb": 0xe516]
        guard let code = codes[word] else { return false }
        stamp(code)
        return true
    }
    func write(_ string: CGPDFStringRef) {
        if fonts[state.font]?.counts == true, (3...4).contains(CGPDFStringGetLength(string)),
            let p = CGPDFStringGetBytePtr(string),
            octaveText(Array(UnsafeBufferPointer(start: p, count: CGPDFStringGetLength(string))))
        {
            return
        }
        guard let font = fonts[state.font], CGPDFStringGetLength(string) == (font.cid ? 2 : 1),
            let data = CGPDFStringGetBytePtr(string)
        else { return }
        let k = font.cid ? Int(data[0]) * 256 + Int(data[1]) : Int(data[0])
        let base = font.glyphs[k] ?? k
        let digit =
            font.digits && (49...53).contains(k) ? k : font.counts && (48...57).contains(base) ? base + 0x10000 : nil
        guard var code = digit ?? font.glyphs[k] else { return }
        if code == 0xf4be { code = 0xe0a4 }
        if code == 0xf4bd { code = 0xe0a3 }
        guard (0xe000...0xf8ff).contains(code) || digit != nil else { return }
        stamp(code)
    }
    func end(fill: Bool) {
        defer {
            path.removeAll(keepingCapacity: true)
            curve = false
        }
        guard path.count >= 2, path.count <= 12, budget > 0,
            path.allSatisfy({ $0.x.isFinite && $0.y.isFinite && abs($0.x) < 1e7 && abs($0.y) < 1e7 })
        else { return }
        budget -= 1
        if curve {
            if fill && path.count >= 7 { page.arcs.append(path) }
        } else if path.count == 2 {
            page.lines.append(.init(a: path[0], b: path[1], width: state.width * scale))
        } else if fill, path.count == 4 || path.count == 5 {
            page.bars.append(Array(path.prefix(4)))
        } else if !fill {
            for (a, b) in zip(path, path.dropFirst()) {
                page.lines.append(.init(a: a, b: b, width: state.width * scale))
            }
        }
    }
    func push(_ p: CGPoint) { if path.count < 13 { path.append(point(p)) } }
    func setFont(_ s: CGPDFScannerRef) {
        state.size = num(s)
        var key: UnsafePointer<CChar>?
        guard CGPDFScannerPopName(s, &key), let key else { return }
        state.font = String(cString: key)
        if fonts[state.font] != nil || fonts.count >= 256 { return }
        guard let obj = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(s), "Font", key) else { return }
        var dict: CGPDFDictionaryRef?
        guard CGPDFObjectGetValue(obj, .dictionary, &dict), let dict else { return }
        fonts[state.font] = MusicFont(dict)
    }
    func moved(_ x: Double, _ y: Double) { tm = tm.translatedBy(x: x, y: y) }
    func show(_ s: CGPDFScannerRef) {
        var str: CGPDFStringRef?
        if CGPDFScannerPopString(s, &str), let str { write(str) }
    }
    func showArray(_ s: CGPDFScannerRef) {
        var array: CGPDFArrayRef?
        guard let font = fonts[state.font], CGPDFScannerPopArray(s, &array), let array,
            CGPDFArrayGetCount(array) <= 2048
        else { return }
        if font.counts && !font.cid && CGPDFArrayGetCount(array) <= 12 {
            var text = [UInt8]()
            for i in 0..<CGPDFArrayGetCount(array) {
                var str: CGPDFStringRef?
                guard CGPDFArrayGetString(array, i, &str), let str else { continue }
                guard let p = CGPDFStringGetBytePtr(str), text.count + CGPDFStringGetLength(str) <= 4 else {
                    text = []
                    break
                }
                text.append(contentsOf: UnsafeBufferPointer(start: p, count: CGPDFStringGetLength(str)))
            }
            if text.count >= 3 && octaveText(text) { return }
        }
        let line = tm
        defer { tm = line }
        for i in 0..<CGPDFArrayGetCount(array) {
            var delta: CGPDFReal = 0
            if CGPDFArrayGetNumber(array, i, &delta) {
                moved(-delta * 0.001 * state.size, 0)
                continue
            }
            var str: CGPDFStringRef?
            guard CGPDFArrayGetString(array, i, &str), let str, CGPDFStringGetLength(str) == (font.cid ? 2 : 1),
                let bytes = CGPDFStringGetBytePtr(str)
            else { break }
            write(str)
            let k = font.cid ? 256 * Int(bytes[0]) + Int(bytes[1]) : Int(bytes[0])
            guard let advance = font.advances[k] else { break }
            moved(advance * state.size, 0)
        }
    }
    func addRect(_ s: CGPDFScannerRef) {
        let h = num(s)
        let w = num(s)
        let y = num(s)
        let x = num(s)
        end(fill: false)
        for p in [CGPoint(x: x, y: y), .init(x: x + w, y: y), .init(x: x + w, y: y + h), .init(x: x, y: y + h)] {
            push(p)
        }
    }
    static func read(_ p: CGPDFPage) -> PrintedPage? {
        guard p.rotationAngle == 0, let table = CGPDFOperatorTableCreate() else { return nil }
        let stream = CGPDFContentStreamCreateWithPage(p)
        defer {
            CGPDFOperatorTableRelease(table)
            CGPDFContentStreamRelease(stream)
        }
        let r = PDFMusicReader(p.getBoxRect(.cropBox))
        func listen(_ ops: [String], _ action: @escaping CGPDFOperatorCallback) {
            for op in ops { CGPDFOperatorTableSetCallback(table, op, action) }
        }
        listen(["q"]) { _, u in
            let r = reader(u)
            if r.stack.count < 256 { r.stack.append(r.state) } else { r.overflow = true }
        }
        listen(["Q"]) { _, u in
            let r = reader(u)
            if let state = r.stack.popLast() { r.state = state }
        }
        listen(["cm"]) { s, u in
            let r = reader(u)
            r.state.matrix = matrix(s).concatenating(r.state.matrix)
        }
        listen(["w"]) { s, u in reader(u).state.width = num(s) }
        listen(["BT"]) { _, u in reader(u).tm = .identity }
        listen(["Tf"]) { s, u in reader(u).setFont(s) }
        listen(["Tm"]) { s, u in reader(u).tm = matrix(s) }
        listen(["Td"]) { s, u in
            let y = num(s)
            reader(u).moved(num(s), y)
        }
        listen(["TD"]) { s, u in
            let y = num(s)
            reader(u).state.leading = -y
            reader(u).moved(num(s), y)
        }
        listen(["TL"]) { s, u in reader(u).state.leading = num(s) }
        listen(["T*"]) { _, u in
            let r = reader(u)
            r.moved(0, -r.state.leading)
        }
        listen(["'"]) { s, u in
            let r = reader(u)
            r.moved(0, -r.state.leading)
            r.show(s)
        }
        listen(["Tj"]) { s, u in reader(u).show(s) }
        listen(["TJ"]) { s, u in reader(u).showArray(s) }
        listen(["m"]) { s, u in
            let r = reader(u)
            r.end(fill: false)
            r.push(pair(s))
        }
        listen(["l"]) { s, u in reader(u).push(pair(s)) }
        listen(["c"]) { s, u in
            let r = reader(u)
            let d = pair(s)
            let b = pair(s)
            let a = pair(s)
            r.curve = true
            r.push(a)
            r.push(b)
            r.push(d)
        }
        listen(["re"]) { s, u in reader(u).addRect(s) }
        listen(["S", "s"]) { _, u in reader(u).end(fill: false) }
        listen(["f", "f*", "B", "B*", "b", "b*"]) { _, u in reader(u).end(fill: true) }
        listen(["n"]) { _, u in
            let r = reader(u)
            r.path.removeAll(keepingCapacity: true)
            r.curve = false
        }
        let scanner = CGPDFScannerCreate(stream, table, Unmanaged.passUnretained(r).toOpaque())
        defer { CGPDFScannerRelease(scanner) }
        guard CGPDFScannerScan(scanner), !r.overflow, r.budget > 0, r.page.glyphs.count <= 40000 else { return nil }
        return r.page
    }
}
private func reader(_ v: UnsafeMutableRawPointer?) -> PDFMusicReader {
    Unmanaged<PDFMusicReader>.fromOpaque(v!).takeUnretainedValue()
}
private func num(_ scanner: CGPDFScannerRef) -> Double {
    var v: CGPDFReal = 0
    _ = CGPDFScannerPopNumber(scanner, &v)
    return v
}
private func matrix(_ s: CGPDFScannerRef) -> CGAffineTransform {
    let f = num(s)
    let e = num(s)
    let d = num(s)
    let c = num(s)
    let b = num(s)
    let a = num(s)
    return .init(a: a, b: b, c: c, d: d, tx: e, ty: f)
}
private func pair(_ s: CGPDFScannerRef) -> CGPoint {
    let y = num(s)
    return .init(x: num(s), y: y)
}
extension PrintedPage {
    static func read(_ page: CGPDFPage) -> PrintedPage? { PDFMusicReader.read(page) }
}
