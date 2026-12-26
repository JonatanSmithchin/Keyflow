import CoreGraphics
import Foundation

@main struct PrintedTests {
    static func check(_ lesson: Lesson) throws {
        let rh = lesson.parts.filter { $0.hand == .right }
        let lh = lesson.parts.filter { $0.hand == .left }
        func expect(_ condition: Bool, _ detail: String) throws {
            if !condition { throw ScoreFailure("Mismatch in \(detail)") }
        }
        try expect(lesson.checkBars.isEmpty && lesson.bars == 2, "bar checks \(lesson.checkBars)")
        try expect(rh.map(\.pitch) == [89, 101, 78, 78, 77, 74, 72, 89], "RH pitches \(rh.map(\.pitch))")
        try expect(lh.map(\.pitch) == [47, 53, 50, 50, 47, 50], "LH pitches \(lh.map(\.pitch))")
        try expect(rh.map(\.beat) == [0, 1, 2, 3, 4, 6, 6.5, 7], "RH positions \(rh.map(\.beat))")
        try expect(lh.map(\.beat) == [1, 2, 3, 4, 6, 7], "LH positions")
        try expect(rh.map(\.length) == [1, 1, 1, 1, 1, 0.5, 0.5, 1], "beam lengths")
        try expect(lesson.restMarks.map(\.beat).sorted() == [0, 5, 5], "rest positions")
        try expect(lh[2].tieOut && lh[3].tieIn && lesson.playable(.left)[2].length == 2, "tie grouping")
        try expect(
            rh[0].signs.contains(.staccato) && rh[1].signs.contains(.fermata),
            "articulation \(rh[0].signs),\(rh[1].signs)")
        try expect(rh[4].signs.contains(.trill) && rh[4].graces.map(\.pitch) == [68], "ornaments")
        try expect(rh[4].graces.first?.slurs?.first?.kind == .start && rh[4].slurs.first?.kind == .stop, "grace link")
        try expect(lesson.curves().filter { $0.kind == .slur }.count == 1 && !rh[1].tieIn, "slurs")
        for height in [86.0, 113, 175, 242] {
            let map = LineMap(
                lesson: lesson, notes: lesson.parts, rests: lesson.restMarks, first: 0, count: 2, width: 682,
                height: height, staff: true, labels: true)
            try expect(abs(map.ordinate(rh[0]) - map.ordinate(rh[1]) - 3.5 * map.spacing) < 0.001, "F6/F7 spacing")
            try expect(
                lesson.parts.allSatisfy { map.ordinate($0) > 0 && map.ordinate($0) < height }, "clipped ledger notes")
        }
    }
    static func main() async {
        for (name, value) in [("M4", -2), ("M2", -1), ("0", 0), ("2", 1), ("4", 2)] {
            guard let code = MusicFont.glyph("accidentals." + name),
                PrintGlyph(code: code, x: 2, y: 4, size: 3).alteration == value
            else { fatalError("legacy quarter-tone spelling \(name)") }
        }
        precondition(MusicFont.glyph("accidentals.1") == nil)
        print("PASS alternate accidental glyphs, including double sharps and flats")
        do { try await run() } catch {
            print("FAIL", error)
            exit(1)
        }
    }
    static func run() async throws {
        try RasterTests.run()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try testVoices(root)
        for split in [false, true] {
            for numbers in [[6], [3, 3], [Int](), [5], [7]] {
                if split && numbers == [5] { continue }
                let total = numbers.first == 5 ? 5 : numbers.first == 7 ? 7 : 6
                let ordinary = numbers.isEmpty
                let page = ExercisePage(groups: numbers, split: split, count: total, capacity: ordinary ? 3 : 2)
                let url = root.appendingPathComponent("rhythm.pdf")
                try page.pdf.write(to: url)
                guard let l = try VectorDecoder.read(url, first: 1, last: 1) else { throw ScoreFailure("rhythm PDF") }
                let groups = l.parts.compactMap { $0.rhythm?.groups.first }.filter(\.start)
                guard l.parts.count == total, groups.map({ $0.ratio.actual }) == numbers,
                    l.parts.allSatisfy({ $0.rhythm?.unit == .eighth }),
                    abs(l.parts.map(\.length).reduce(0, +) - (ordinary ? 3 : 2)) < 0.00001,
                    l.parts.filter({ $0.rhythm?.beam(1) == .begin }).count == (split ? 2 : 1)
                else { throw ScoreFailure("printed groups \\(numbers) vs \\(groups) split \\(split)") }
            }
        }
        let longBeam = ExercisePage(groups: [], split: false, count: 7, capacity: 3)
        guard let doc = CGPDFDocument(CGDataProvider(data: longBeam.pdf as CFData)!),
            let page = doc.page(at: 1), let paper = PrintedPage.read(page), var pg = PrintedGeometry(paper),
            let row = pg.systems.first
        else { throw ScoreFailure("long beam setup") }
        // Twelve equal attacks, one uninterrupted primary beam, one 6
        // centred under the run. It spans two metrical groups.
        pg.marks = [.init(code: 0xe886, x: 41.4, y: 19, size: 4)]
        pg.beams = [
            InkBeam([CGPoint(x: 20, y: 17), CGPoint(x: 20, y: 17.4), CGPoint(x: 64, y: 17.4), CGPoint(x: 64, y: 17)])!
        ]
        let line = InkStaff(pg, row, .right)
        var items = (0..<12)
            .map { n -> PrintedEvent in
                let x = 20.0 + Double(n * 4)
                let stem = PrintLine(a: .init(x: x, y: 14.2), b: .init(x: x, y: 17.2), width: 0.1)
                return .init(
                    x: x, y: 14, glyphs: [], duration: 0.5, stem: stem, stemUp: false, flags: 1, small: false,
                    rest: false, hand: .right)
            }
        let decoder = VectorDecoder(title: "common beam")
        let finish = decoder.time(&items, capacity: 4, staff: line, left: 10, right: 76)
        guard abs(finish - 4) < 0.0001,
            items.compactMap({ $0.rhythm?.groups.first }).filter(\.start).map({ $0.ratio.actual }) == [6, 6]
        else { throw ScoreFailure("single numeral covering repeating beam") }
        print("PASS distinct 6, 3+3, 5, 7 and unnumbered ordinary eighths regardless of broken or shared beam")
        for i in 0..<18 {
            let url = root.appendingPathComponent("\(UUID().uuidString).pdf")
            try ExercisePage(i).pdf.write(to: url)
            let lesson = try await Recognition.read(
                url, options: .init(), using: root.appendingPathComponent("disabled"))
            try check(lesson)
            try check(JSONDecoder().decode(Lesson.self, from: JSONEncoder().encode(lesson)))
            try check(ScoreCodec.musicXML(ScoreCodec.write(lesson), title: "reimport"))
        }
        for explicit in [false, true] {
            let url = root.appendingPathComponent("cut-\(explicit).pdf")
            try ExercisePage(cancellation: explicit).pdf.write(to: url)
            let l = try await Recognition.read(url, options: .init(), using: root.appendingPathComponent("disabled"))
            for lesson in [l, try ScoreCodec.musicXML(ScoreCodec.write(l), title: "cut")] {
                let tails = lesson.parts.filter { $0.tieIn }.map(\.pitch)
                let expected = explicit ? [50, 77] : [50, 73, 77]
                let next = lesson.parts.first { $0.beat == 5 && $0.hand == .right }
                guard tails == expected, next?.pitch == 72,
                    !lesson.parts.contains(where: { $0.signs.contains(.fermata) }),
                    lesson.restMarks.filter({ $0.fermata == true }).count == 1,
                    lesson.playable(.both).count == lesson.parts.count - expected.count,
                    lesson.curves().filter({ $0.kind == .tie }).count == expected.count
                else {
                    throw ScoreFailure(
                        "Cross-system chord, accidental or rest hold: \(tails) vs \(expected), \(lesson.restMarks), \(lesson.checkBars)"
                    )
                }
            }
        }
        print("PASS cross-system chord ties, tied accidentals, explicit naturals and rest fermata")
        // MIDI anchors for A3...F7 on treble and D1...E4 on bass.
        // Do not use the same spelling or step conversion as production.
        let upper = [
            57, 59, 60, 62, 64, 65, 67, 69, 71, 72, 74, 76, 77, 79, 81, 83, 84, 86, 88, 89, 91, 93, 95, 96, 98, 100,
            101,
        ]
        let lower = [26, 28, 29, 31, 33, 35, 36, 38, 40, 41, 43, 45, 47, 48, 50, 52, 53, 55, 57, 59, 60, 62, 64]
        var checked = 0
        for k in upper.indices {
            let j = (k * 7 + 3) % lower.count
            let url = root.appendingPathComponent("\(UUID().uuidString).pdf")
            try ExercisePage(k % 17, sweep: (k - 8, j - 14)).pdf.write(to: url)
            guard
                let l = try? await Recognition.read(
                    url, options: .init(), using: root.appendingPathComponent("disabled"))
            else {
                throw ScoreFailure("Unrecognised pitch page at variant \(k)")
            }
            for (hand, base) in [(Hand.left, lower[j]), (.right, upper[k])] {
                let expected = [0, 1, 1, 1, 0, -1, -1, 0].map { base + $0 }
                let notes = l.parts.filter { $0.hand == hand }
                guard notes.map(\.pitch) == expected, notes.map(\.beat) == (0..<8).map(Double.init),
                    l.checkBars.isEmpty
                else {
                    throw ScoreFailure(
                        "Pitch sweep \(k), \(hand), \(expected) vs \(notes.map(\.pitch)), \(l.checkBars)")
                }
                checked += notes.count
            }
        }
        print("PASS \(checked) independently specified two-hand pitches with sharp, flat and natural scope")
        let broken = root.appendingPathComponent("incomplete.pdf")
        try ExercisePage(2, missing: true).pdf.write(to: broken)
        let partial = try VectorDecoder.read(broken, first: 1, last: 1)
        precondition(partial?.checkBars == [1])
        try ExercisePage(2, incomplete: true).pdf.write(to: broken)
        let invalid = try VectorDecoder.read(broken, first: 1, last: 1)
        precondition(invalid == nil)
        print(
            "PASS 18 generated PDF coordinate/encoding variants with expected notes, hands, rhythm, rests, ties, grace and octave signs. Incomplete cases flagged or rejected."
        )
    }
    static func testVoices(_ root: URL) throws {
        let url = root.appendingPathComponent("voices.pdf")
        var template = ExercisePage(2)
        template.text = String(template.text.dropLast(2))
        template.arc(65, 14, 72, 14)
        template.text += "Q\n"
        try template.pdf.write(to: url)
        guard let doc = CGPDFDocument(url as CFURL), let page = doc.page(at: 1),
            let ink = PrintedPage.read(page), let geometry = PrintedGeometry(ink),
            let row = geometry.systems.first, let partial = try VectorDecoder.read(url, first: 1, last: 1)
        else { throw ScoreFailure("Synthetic voice geometry") }
        guard partial.checkBars == [2], partial.reviewReasons?[2]?.contains("弧线") == true else {
            throw ScoreFailure("Lost arc located on incorrect measure \(partial.checkBars)")
        }
        let decoder = VectorDecoder(title: "Voices")
        let line = InkStaff(geometry, row, .right)
        func event(_ x: Double, _ d: Double, up: Bool = false, rest: Bool = false) -> PrintedEvent {
            PrintedEvent(
                x: x, y: line.mid + (up ? -1 : 1), glyphs: [], duration: d, stemUp: up, flags: 0, small: false,
                rest: rest, hand: .right)
        }
        var list = [
            event(14, 1.5, up: true), event(14, 0.5), event(17, 0.25, rest: true), event(19, 0.5),
            event(23, 0.5, up: true), event(23, 0.25, rest: true), event(25, 0.25), event(28, 2, up: true),
            event(28, 2),
        ]
        let length = decoder.time(&list, capacity: 4, staff: line, left: 12, right: 42)
        guard length == 4, list.map(\.beat) == [0, 0, 0.5, 0.75, 1.5, 1.5, 1.75, 2, 2],
            list.map(\.voice) == [1, 2, 2, 2, 1, 2, 2, 1, 2]
        else { throw ScoreFailure("Voice timing \(list.map(\.beat))") }
        var l = decoder.lesson
        l.barCount = 1
        l.engraved = [
            .init(beat: 0, key: Target(50, 0, 0.5), hand: .left, tieOut: true, voice: 5),
            .init(beat: 0.5, key: Target(47, 0, 0.5), hand: .left, tieOut: true, voice: 5),
            .init(beat: 1, key: Target(47, 0, 1), hand: .left, tieIn: true, voice: 5),
            .init(beat: 1, key: Target(50, 0, 1), hand: .left, tieIn: true, voice: 5),
        ]
        for lesson in [l, try ScoreCodec.musicXML(ScoreCodec.write(l), title: "Two ties")] {
            guard lesson.curves().filter({ $0.kind == .tie }).count == 2,
                lesson.playable(.both).map(\.length) == [2, 1.5]
            else {
                throw ScoreFailure("Held overlapping bass tones")
            }
        }
        for mode in 0...3 {
            var broken = l
            if mode == 0 { broken.engraved![1].tieOut = false }
            if mode == 1 { broken.engraved![2].tieIn = false }
            if mode == 2 { broken.restMarks = [.init(beat: 0.5, length: 0.5, hand: .left, voice: 5)] }
            if mode == 3 { broken.engraved![1].key = Target(50, 0, 0.5) }
            guard !broken.tieSpan(l.parts[0], l.parts[3]) else { throw ScoreFailure("False tie \(mode)") }
        }
        print("PASS simultaneous voices, dropped bow location, overlapping chord ties and four unsupported links")
    }
}
