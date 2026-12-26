import CoreGraphics
import Foundation

/// Generated coordinate exercises. No recordings, fonts or library scores
/// are required. Each case uses a different, arbitrary local glyph table.
struct ExercisePage {
    var text = ""
    var codes: [Int] = []
    var scale: Double
    var pad: Int
    init(_ variant: Int, missing: Bool = false, incomplete: Bool = false, sweep: (Int, Int)? = nil) {
        scale = [2.75, 5, 7.5, 16.2, 25, 40.3][variant % 6]
        pad = 7 + variant % 9
        codes = Array(repeating: 0xe000, count: variant * 3)
        text = "q \(scale) 0 0 \(-scale) \(pad) \(Double(pad)+scale*46) cm\n"
        for y in [14.0, 30.0] {
            for k in -2...2 { line(3, y + Double(k), 105, y + Double(k)) }
        }
        for x in [3.0, 53, 105] { line(x, 12, x, 32, 0.24) }
        put(0xe050, 5, 15)
        if !incomplete { put(0xe062, 5, 29) }
        put(0xe08a, 9, 14)
        put(0xe08a, 9, 30)
        if let (high, low) = sweep {
            // Two arbitrary vertical positions, independent of the reader.
            // The sharp carries within its bar, then resets. The second
            // flat is cancelled explicitly by a written natural.
            for (center, level) in [(14.0, high), (30.0, low)] {
                let row = center - Double(level) / 2
                for x in [14.0, 24, 34, 44, 59, 69, 80, 92] {
                    if x == 24 { put(0xe262, x - 1.4, row) }
                    if x == 69 { put(0xe260, x - 1.4, row) }
                    if x == 92 { put(0xe261, x - 1.4, row) }
                    head(x, row)
                }
            }
            text += "Q\n"
            return
        }
        // F6, F7 and F-sharp in two octaves. The last accidental
        // persists for the remainder of this bar only.
        head(14, 8.5)
        head(24, 5)
        put(0xe262, 32.5, 12)
        head(34, 12)
        if !missing { head(44, 12) }
        put(0xe4a2, 14.4, 7.3)
        put(0xe4c0, 23.5, 3.5)
        // A phrase arc and a separate tie crossing the barline.
        arc(14.9, 9.3, 24.25, 5.8)
        put(0xe4e5, 14, 30)
        head(24, 31)
        head(34, 29)
        head(44, 30)
        head(59, 30)
        arc(45.1, 29.35, 59.1, 29.35)
        put(0xe4e5, 69, 30)
        head(79, 31)
        head(89, 30)
        // A grace note with its own accidental, then a rest and a
        // beamed pair of eighth notes. The last note has an octave rule.
        put(0xe260, 55.2, 14.5, 2.65)
        put(0xe0a4, 56.5, 14.5, 2.65)
        put(0xe563, 57.3, 12, 2.65)
        head(59, 12)
        arc(57, 13.68, 58.9, 11.45)
        put(0xe566, 59.1, 9)
        put(0xe4e5, 69, 14)
        head(79, 13)
        head(84, 13.5)
        text += "79 16.3 m 84.13 16.3 l 84.13 16.8 l 79 16.8 l f\n"
        head(89, 12)
        put(0xe510, 88.95, 10)
        line(90.5, 8.5, 92.5, 8.5)
        line(93.2, 8.5, 95.8, 8.5)
        line(95.8, 8.5, 95.8, 10)
        text += "Q\n"
    }
    mutating func put(_ glyph: Int, _ x: Double, _ y: Double, _ size: Double = 4) {
        if !codes.contains(glyph) { codes.append(glyph) }
        let code = String(format: "%02X", codes.firstIndex(of: glyph)! + 32)
        text += "BT /M \(size) Tf 1 0 0 -1 \(x) \(y) Tm <\(code)> Tj ET\n"
    }
    mutating func head(_ x: Double, _ y: Double) {
        put(0xe0a4, x, y)
        line(x + 0.06, y + 0.16, x + 0.06, (x == 79 || x == 84) && y < 20 ? 16.55 : y + 3.1)
    }
    mutating func arc(_ x: Double, _ y: Double, _ t: Double, _ z: Double) {
        text += "\(x) \(y) m \(x+1) \(y-1) \(t-1) \(z-1) \(t) \(z) c \(t-1) \(z-0.9) \(x+1) \(y-0.9) \(x) \(y) c f\n"
    }
    mutating func line(_ x: Double, _ y: Double, _ a: Double, _ b: Double, _ w: Double = 0.1) {
        text += "\(w) w \(x) \(y) m \(a) \(b) l S\n"
    }
    var pdf: Data { pdf(pages: 1) }
    func pdf(pages: Int) -> Data {
        precondition(pages > 0)
        let names = codes.map { String(format: "/uni%04X", $0) }.joined(separator: " ")
        let charmap = Set(codes).sorted().map { String(format: "/uni%04X %d 0 R", $0, $0 == 0xe0a4 ? 6 : 7) }
            .joined(separator: " ")
        let widths = Array(repeating: "300", count: codes.count).joined(separator: " ")
        let shape = "300 0 d0 0 0 m 0 164 300 164 300 0 c 300 -164 0 -164 0 0 c f\n"
        let mark = "300 0 d0 0 -110 150 220 re f\n"
        // Repeat the page dictionary, retaining the same unmodified Type 3
        // glyph table and content stream for cross-page navigation tests.
        let kids = ([3] + Array(8..<(7 + pages))).map { "\($0) 0 R" }.joined(separator: " ")
        var objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Count \(pages) /Kids [\(kids)] >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(scale*109+Double(2*pad)) \(scale*46+Double(2*pad))] /Resources << /Font << /M 4 0 R >> >> /Contents 5 0 R >>",
            "<< /Type /Font /Subtype /Type3 /Name /M /FontBBox [0 -180 300 180] /FontMatrix [0.001 0 0 0.001 0 0] /CharProcs << \(charmap) >> /Resources << >> /FirstChar 32 /LastChar \(codes.count+31) /Widths [\(widths)] /Encoding << /Type /Encoding /Differences [32 \(names)] >> >>",
            "<< /Length \(text.utf8.count) >>\nstream\n\(text)endstream",
            "<< /Length \(shape.utf8.count) >>\nstream\n\(shape)endstream",
            "<< /Length \(mark.utf8.count) >>\nstream\n\(mark)endstream",
        ]
        objects += Array(repeating: objects[2], count: pages - 1)
        var bytes = "%PDF-1.4\n"
        var xref = "xref\n0 \(objects.count+1)\n0000000000 65535 f \n"
        for (i, object) in objects.enumerated() {
            xref += String(format: "%010d 00000 n \n", bytes.utf8.count)
            bytes += "\(i+1) 0 obj\n\(object)\nendobj\n"
        }
        return Data(
            (bytes + xref
                + "trailer\n<< /Size \(objects.count+1) /Root 1 0 R >>\nstartxref\n\(bytes.utf8.count)\n%%EOF\n")
                .utf8)
    }
}

extension ExercisePage {
    /// Three simultaneous ties cut at a system boundary. Draw fragments
    /// out of order and include a written cancellation as a negative case.
    init(cancellation: Bool) {
        self.init(2)
        text = "q \(scale) 0 0 \(-scale) \(pad) \(Double(pad)+scale*46) cm\n"
        for (j, base) in [8.0, 29.0].enumerated() {
            for mid in [base, base + 9] {
                for k in -2...2 { line(3, mid + Double(k), 105, mid + Double(k)) }
            }
            for x in [3.0, 105] { line(x, base - 2, x, base + 11, 0.24) }
            put(0xe050, 5, base + 1)
            put(0xe062, 5, base + 8)
            put(0xe08a, 9, base)
            put(0xe08a, 9, base + 9)
            for x in [14.0, 44, 74, 94] {
                let chord = j == 0 ? x == 94 : x == 14
                if chord {
                    if j == 0 { put(0xe262, x - 1.4, base - 0.5) }
                    if j == 1 && cancellation { put(0xe261, x - 1.4, base - 0.5) }
                    put(0xe0a4, x, base - 2)
                    put(0xe0a4, x, base - 0.5)
                    line(x + 0.06, base - 2 + 0.16, x + 0.06, base + 2.6)
                } else {
                    head(x, base - 0.5)
                }
                if x == 44 && j == 0 {
                    put(0xe4e5, x, base + 9)
                    put(0xe4c0, x - 0.45, base + 5.9)
                } else {
                    head(x, base + 9)
                }
            }
            for offset in j == 0 ? [-2.0, 9, -0.5] : [9, -0.5, -2.0] {
                let y = base + offset - 0.18
                if j == 0 { arc(95.5, y, 104.84, y) } else { arc(10.6, y, 13.82, y) }
            }
        }
        text += "Q\n"
    }
}

extension ExercisePage {
    /// Same x positions, same number of onsets and same total time, but
    /// the number, not the beam break, tells 6:4 apart from two 3:2s.
    init(groups: [Int], split: Bool, count: Int, capacity: Int = 2) {
        scale = 5
        pad = 11
        text = "q 5 0 0 -5 11 241 cm\n"
        for y in [14.0, 30] {
            for i in -2...2 { line(3, y + Double(i), 105, y + Double(i)) }
        }
        for x in [3.0, 105] { line(x, 12, x, 32, 0.24) }
        put(0xe050, 5, 15)
        put(0xe062, 5, 29)
        put(0xe080 + capacity, 9, 13)
        put(0xe084, 9, 15)
        put(0xe4e3, 45, 29)
        for i in 0..<count {
            let x = 16.0 + 12 * Double(i)
            let y = 13.0 + Double(i % 3) * 0.5
            put(0xe0a4, x, y)
            line(x + 0.06, y + 0.2, x + 0.06, 17.52)
        }
        func beam(_ lo: Int, _ hi: Int) -> String {
            let a = 16 + lo * 12
            let b = 16 + hi * 12
            return "\(a) 17.3 m \(b).13 17.3 l \(b).13 17.8 l \(a) 17.8 l f\n"
        }
        text += split ? beam(0, 2) + beam(3, count - 1) : beam(0, count - 1)
        var start = 0
        for n in groups {
            put(0xe880 + n, Double(16 + 12 * start + 6 * (n - 1)), 19.2)
            start += n
        }
        text += "Q\n"
    }
}
