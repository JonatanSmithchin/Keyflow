import CoreGraphics
import CoreText
import Foundation
import PDFKit

/// Synthetic ink, generated independently of the PDF/music-font parser.
enum RasterTests {
    enum Ink { case empty, rest, filled, whole, half, accidental, wide }
    enum Connector {
        case bows, phrase, solid
        case upper, lower, beam, empty, chord, incomplete, halfRest, wholeRest, block, ledger, diagonal, reversed,
            brokenDiagonal, highTie, splitBows, exitOnly, wrongSide, oneFlag, twoFlags, stem
    }
    static func sheet(_ shape: Ink, spacing: Int, vocalist: Bool = false, mark: Connector = .empty) -> CGImage {
        let s = Double(spacing)
        let w = Int(s * 65)
        let h = Int(s * 51)
        let c = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        c.setFillColor(gray: 1, alpha: 1)
        c.fill(.init(x: 0, y: 0, width: w, height: h))
        c.translateBy(x: 0, y: Double(h))
        c.scaleBy(x: s, y: -s)
        c.setStrokeColor(gray: 0, alpha: 1)
        c.setLineWidth(0.12)
        for mid in [10, 34] {
            for offset in vocalist ? [-6, 0, 9] : [0, 9] {
                for k in -2...2 {
                    let y = Double(mid + k + offset)
                    c.move(to: .init(x: 2, y: y))
                    c.addLine(to: .init(x: 63, y: y))
                    c.strokePath()
                }
            }
            for x in [2.0, 22, 43, 63] {
                c.move(to: .init(x: x, y: Double(mid - 2)))
                c.addLine(to: .init(x: x, y: Double(mid + 11)))
                c.strokePath()
            }
        }
        c.setFillColor(gray: 0, alpha: 1)
        if shape == .rest {
            c.fill(.init(x: 8.3, y: 9, width: 1.4, height: 0.55))
        } else if shape != .empty {
            for y in shape == .wide ? [10.0, 11.0, 12.5] : [9.5, 10.5, 12.0] {
                let a = shape == .half ? 0.59 : shape == .wide ? 0.925 : 0.765
                c.addEllipse(in: .init(x: 9 - a, y: y - 0.52, width: a * 2, height: 1.04))
                if shape != .filled { c.addEllipse(in: .init(x: 8.695, y: y - 0.4, width: 0.61, height: 0.8)) }
                c.drawPath(using: .eoFill)
            }
            if shape == .half { c.fill(.init(x: 9.5, y: 6.25, width: 0.13, height: 5.75)) }
            if shape == .accidental { c.fill(.init(x: 7.68, y: 7.95, width: 0.15, height: 2.4)) }
        }
        if [.bows, .phrase, .solid].contains(mark) {
            c.setLineWidth(0.17)
            for (x, y) in [(9.0, 9.0), (17.0, 8.5)] {
                c.move(to: .init(x: x, y: y - 0.68))
                c.addQuadCurve(to: .init(x: x + 3, y: y - 0.68), control: .init(x: x + 1.5, y: y - 1.86))
                c.strokePath()
            }
            if mark == .phrase {
                c.move(to: .init(x: 9, y: 7.6))
                c.addQuadCurve(to: .init(x: 20, y: 7), control: .init(x: 14.5, y: 4.7))
                c.strokePath()
            }
            if mark == .solid { c.fill(.init(x: 9.8, y: 7.51, width: 1.4, height: 0.5)) }
        } else if [.oneFlag, .twoFlags, .stem].contains(mark) {
            c.setLineWidth(0.15)
            c.move(to: .init(x: 9.56, y: 8.5))
            c.addLine(to: .init(x: 9.56, y: 12))
            c.strokePath()
            if mark != .stem {
                c.setLineWidth(0.22)
                c.move(to: .init(x: 9.56, y: 8.5))
                c.addCurve(
                    to: .init(x: 10.47, y: 11.2), control1: .init(x: 9.63, y: 9.6), control2: .init(x: 10.7, y: 9.6))
                c.strokePath()
            }
            if mark == .twoFlags {
                c.move(to: .init(x: 9.56, y: 9.48))
                c.addCurve(
                    to: .init(x: 10.39, y: 11.4), control1: .init(x: 9.6, y: 10.12),
                    control2: .init(x: 10.39, y: 10.34))
                c.strokePath()
            }
        } else if [.splitBows, .exitOnly, .wrongSide].contains(mark) {
            c.setLineWidth(0.18)
            c.move(to: .init(x: 61, y: 9.32))
            c.addQuadCurve(to: .init(x: 63, y: 9.32), control: .init(x: 62, y: 8.14))
            c.strokePath()
            if mark != .exitOnly {
                let t = mark == .wrongSide ? 1.0 : -1.0
                c.move(to: .init(x: 7, y: 34 + t * 0.68))
                c.addQuadCurve(to: .init(x: 9, y: 34 + t * 0.68), control: .init(x: 8, y: 34 + t * 1.86))
                c.strokePath()
            }
        } else if [.diagonal, .reversed, .brokenDiagonal].contains(mark) {
            c.move(to: .init(x: mark == .reversed ? 16 : 9, y: 19))
            c.addLine(
                to: .init(
                    x: mark == .reversed ? 9 : mark == .brokenDiagonal ? 12 : 16, y: mark == .brokenDiagonal ? 16 : 12
                ))
            c.strokePath()
        } else if mark == .highTie {
            c.setLineWidth(0.19)
            c.move(to: .init(x: 9.5, y: 9.65))
            c.addQuadCurve(to: .init(x: 12.7, y: 9.65), control: .init(x: 11.1, y: 8.65))
            c.strokePath()
        } else if [Connector.halfRest, .wholeRest, .block, .ledger].contains(mark) {
            if mark != .ledger {
                c.fill(.init(x: 8.38, y: mark == .wholeRest ? 24 : 23.54, width: 1.24, height: 0.46))
            }
            if mark != .block { c.fill(.init(x: 8, y: 23.91, width: 2, height: 0.18)) }
        } else if mark == .chord || mark == .incomplete {
            for y in [10.0, 11.0, 12.5] {
                if mark == .incomplete && y == 11 { continue }
                let sign = y == 10 ? -1.0 : 1
                c.setLineWidth(0.17)
                c.move(to: .init(x: 9.25, y: y + 0.4 * sign))
                c.addQuadCurve(to: .init(x: 17.84, y: y + 0.4 * sign), control: .init(x: 13.55, y: y + 2.1 * sign))
                c.strokePath()
            }
        } else if mark != .empty {
            let direction = mark == .upper ? -1.0 : 1.0
            let base = 10.0 + direction * 0.68
            c.setLineWidth(0.17)
            c.move(to: .init(x: 9, y: base))
            c.addQuadCurve(
                to: .init(x: 12, y: base),
                control: .init(x: 10.5, y: base + (mark == .beam ? 0 : 1.18 * direction)))
            c.strokePath()
        }
        return c.makeImage()!
    }
    static func run() throws {
        try testTextOverlap()
        try testAnnotations()
        for s in [14, 20, 26] {
            for ink in [Ink.whole, .empty, .rest, .filled, .half, .accidental, .wide] {
                let image = sheet(ink, spacing: s)
                let d = Double(s)
                let found = HollowHeads.levels(image, x: 9 * d, mid: 10 * d, space: d, limits: -7...12)
                let expected = ink == .whole ? [-4, -1, 1] : ink == .wide ? [-5, -2, 0] : []
                guard found == expected else { throw ScoreFailure("Ring test \(ink) @ \(s): \(found)") }
            }
        }
        for s in [10, 16, 24] {
            for mark in [Connector.upper, .lower, .beam, .empty] {
                let w = Double(s)
                let image = sheet(.empty, spacing: s, mark: mark)
                guard let tracker = RasterCurves(image),
                    tracker.tie(9 * w, 12 * w, y: 10 * w, space: w) == (mark == .upper || mark == .lower)
                else { throw ScoreFailure("Curve evidence \(s) \(mark)") }
            }
        }
        for mark in [Connector.chord, .incomplete, .empty] {
            guard let ink = RasterCurves(sheet(.empty, spacing: 18, mark: mark)) else {
                throw ScoreFailure("Long ties")
            }
            var sources = [62, 67, 71].map { StaffNote(beat: 2, key: Target($0, 0, 2), hand: .right) }
            sources[1].spelling = "G"
            sources[1].accidental = 0
            var held = [62, 68, 71].map { StaffNote(beat: 4, key: Target($0, 0, 4), hand: .right) }
            held[1].spelling = "G"
            held[1].accidental = 1
            HollowHeads.connect(
                &held, to: &sources, using: ink,
                previous: .init(bar: 1, left: 0, right: 18.0 / 65, slots: [.init(beat: 2, x: 8.0 / 65)]),
                mid: 180, space: 18, x: 342, lesson: Lesson(title: "", caption: "", tempo: 60, targets: []))
            let count = mark == .chord ? 3 : 0
            guard held.filter(\.tieIn).count == count, sources.filter(\.tieOut).count == count,
                held[1].pitch == (mark == .chord ? 67 : 68)
            else { throw ScoreFailure("Complete, partially linked or repeated chord \(mark)") }
        }
        print("PASS whole chord ink continuation and missing-curve negatives")
        let image = sheet(.whole, spacing: 20)
        guard let grid = RasterScale(image), grid.rows.map({ $0.rules?.count }) == [2, 2],
            let triple = RasterScale(sheet(.empty, spacing: 18, vocalist: true)), triple.rows.map(\.count) == [3, 3]
        else { throw ScoreFailure("Independent staff/barline detection") }
        let audit = OpticalAudit(pages: [1: grid], range: 1...1)
        var l = Lesson(title: "Stack", caption: "", tempo: 80, targets: [])
        l.referenceID = UUID().uuidString
        l.barCount = 6
        l.clefs = [.init(beat: 0, hand: .right, clef: .treble), .init(beat: 0, hand: .left, clef: .bass)]
        l.engraved = (0..<6)
            .flatMap { i -> [StaffNote] in
                let bass = StaffNote(beat: Double(4 * i), key: Target(50, 0, 4), hand: .left)
                let high = StaffNote(beat: Double(4 * i), key: Target(77, 0, 4), hand: .right)
                return i == 0 ? [bass] : [bass, high]
            }
        l.systems = grid.rows.enumerated()
            .map { index, row in
                let points = [2.0 / 65] + row.rules! + [63.0 / 65]
                let bars = (0..<3)
                    .map { n in
                        SourceMeasure(
                            bar: index * 3 + n + 1, left: points[n], right: points[n + 1],
                            slots: [SourceSlot(beat: 0, x: points[n] + 7.0 / 65)],
                            opticalHeads: index + n == 0 ? 1 : 2)
                    }
                return SourceLine(
                    page: 1, top: row.top - 0.03, bottom: row.bottom + 0.03, staffTop: row.top,
                    staffBottom: row.bottom,
                    left: points[0], right: points[3], aspect: 0.8, measures: bars, opticalStaves: 2)
            }
        try testOverlap(l, grid: grid)
        try testMovement(l, grid: grid)
        try testRests(l, grid: grid)
        try testHands(l, audit: audit)
        ScoreAudit.run(&l)
        guard !audit.test(l).conflict, l.checkBars == [1] else {
            throw ScoreFailure("Unexpected structural baseline")
        }
        guard let tracker = RasterCurves(sheet(.empty, spacing: 20, mark: .upper)) else {
            throw ScoreFailure("Curve ink")
        }
        for mode in 0...5 {
            var small = l
            var first = StaffNote(beat: 0, key: Target(71, 0, mode == 4 ? 0.5 : 1), hand: .right)
            if mode == 5 { first.changeSymbols { $0.signs.insert(.staccato) } }
            var second = StaffNote(beat: 1, key: Target(mode == 2 ? 72 : 71, 0, 1), hand: .right)
            second.voice = mode == 0 ? 1 : 2
            small.systems![0].measures[0].slots = [.init(beat: 0, x: 9.0 / 65), .init(beat: 1, x: 12.0 / 65)]
            var notes = l.parts + [first, second]
            if mode == 3 { notes.append(.init(beat: 0, key: Target(77, 0, 1), hand: .right)) }
            small.engraved = notes.sorted(by: StaffNote.order)
            tracker.recover(&small, grid: grid)
            guard small.curves().count == (mode < 2 ? 1 : 0) else {
                throw ScoreFailure("Tie across a voice change, wrong pitch, chord, staccato or gap \(mode)")
            }
        }
        print("PASS 12 arc/beam pixel cases and 6 short tie linkage cases")
        var broken = l
        broken.systems![1].measures.removeLast(2)
        broken.systems![1].opticalStaves = 1
        let bad = audit.test(broken)
        guard bad.staff == 1, bad.suspect == [4], audit.checked(broken).checkBars == [1, 4],
            audit.test(l).order(l).lexicographicallyPrecedes(bad.order(broken))
        else { throw ScoreFailure("Lost one staff and two bars without detection") }
        broken = l
        broken.systems![0].measures[1].right += 0.07
        guard audit.test(broken).rules == 1 else { throw ScoreFailure("Misplaced rule") }
        broken = l
        broken.systems![1].measures[2].opticalHeads = 3
        ScoreAudit.run(&broken)
        guard broken.checkBars == [1, 6] else { throw ScoreFailure("Missing chord tone despite full duration") }
        broken = l
        broken.restMarks.append(.init(beat: 0, length: 4, hand: .right))
        HollowHeads.recover(&broken, audit: audit) { _ in image }
        guard broken.parts.count == l.parts.count else { throw ScoreFailure("Scored rest overwritten") }
        HollowHeads.recover(&l, audit: audit) { _ in image }
        guard l.parts.filter({ $0.beat == 0 && $0.hand == .right }).map(\.pitch) == [64, 69, 72],
            l.reviewReasons?[1]?.contains("空心") == true
        else { throw ScoreFailure("Chord recovery") }
        print(
            "PASS raster geometry, missing staff, shifted bars, simultaneous chord loss, 21 whole-note/negative tests"
        )
    }

    static func testRests(_ l: Lesson, grid: RasterScale) throws {
        func twoVoices(until stop: Double) -> Lesson {
            var d = l
            var n = d.parts
            n[0].voice = 6
            var other = StaffNote(beat: 0, key: Target(55, 0, stop), hand: .left)
            other.voice = 5
            n.append(other)
            for i in n.indices where n[i].beat == 12 && n[i].hand == .right { n[i].voice = 2 }
            d.engraved = n.sorted(by: StaffNote.order)
            d.systems![0].measures[0].slots[0].x = 4.5 / 65
            d.systems![0].measures[0].slots.append(.init(beat: stop, x: 9.0 / 65))
            return d
        }
        for s in [10, 18, 23] {
            for mark in [Connector.halfRest, .wholeRest, .block, .ledger, .empty] {
                let page = sheet(.empty, spacing: s, mark: mark)
                guard let detector = RasterCurves(page) else { throw ScoreFailure("Rest image") }
                var two = twoVoices(until: 2)
                let expected = RestMark(beat: 2, length: 2, hand: .left, voice: 5)
                detector.recover(&two, grid: grid)
                guard two.restMarks == (mark == .halfRest ? [expected] : []) else {
                    throw ScoreFailure("Ledger line rest \(s) \(mark) \(two.restMarks)")
                }
                var single = l
                detector.recover(&single, grid: grid)
                guard single.restMarks.isEmpty else { throw ScoreFailure("No independent voice for a rest") }
            }
        }
        let misplaced = RestMark(beat: 12, length: 0.5, hand: .right, voice: 1)
        let symbol = DisplacedRest(row: 1, x: 9.0 / 65, y: 26.0 / 51, dx: 1.0 / 65, dy: 1.0 / 51)
        for gap in [3.5, 3.0] {
            var twin = twoVoices(until: gap)
            twin.restMarks = [misplaced]
            symbol.align(&twin)
            let expected = RestMark(beat: 3.5, length: 0.5, hand: .left, voice: 5)
            guard twin.restMarks == (gap == 3.5 ? [expected] : [misplaced]) else {
                throw ScoreFailure("Wrong system \(gap) \(twin.restMarks)")
            }
        }
        let rests = [
            RestMark(beat: 2, length: 2, hand: .left, voice: 6),
            RestMark(beat: 2, length: 0.5, hand: .left, voice: 5),
        ]
        let layout = LineMap(
            lesson: l, notes: [], rests: rests, first: 0, count: 1, width: 600, height: 165, staff: true, labels: true
        )
        guard layout.rests.count == 2, layout.restLevel(rests[0]) > 0, layout.restLevel(rests[1]) < 0 else {
            throw ScoreFailure("Scanned gaps or two rests on one staff")
        }
        print("PASS displaced rest, multiple voices, and 15 independent ledger/blank shape cases")
    }

    static func testHands(_ lesson: Lesson, audit: OpticalAudit) throws {
        for space in [14, 19, 25] {
            let s = Double(space)
            for mark in [Connector.highTie, .empty, .beam] {
                let page = sheet(.empty, spacing: space, mark: mark)
                guard let ink = RasterCurves(page),
                    ink.displacedTie(9 * s, 14 * s, y: 10 * s, space: s) == (mark == .highTie)
                else { throw ScoreFailure("Tie between seconds \(mark) at \(space)") }
            }
            for mode in 0...6 {
                var test = lesson
                let connector: Connector =
                    mode == 1 ? .reversed : mode == 2 ? .brokenDiagonal : mode == 3 ? .empty : .diagonal
                let page = sheet(.empty, spacing: space, mark: connector)
                var all = test.parts.filter { $0.beat >= 8 }
                all += [
                    StaffNote(beat: 0, key: Target(50, 0, 3), hand: .left, voice: 5),
                    StaffNote(beat: 0, key: Target(79, 0, 4), hand: .right, voice: 1),
                    StaffNote(beat: 3, key: Target(64, 0, 1), hand: .right, voice: mode == 4 ? 2 : 5),
                    StaffNote(beat: 4, key: Target(mode == 6 ? 72 : 84, 0, 4), hand: .right, voice: 1),
                ]
                for i in 0..<4 {
                    all.append(StaffNote(beat: 4 + Double(i), key: Target(64 + i, 0, 1), hand: .right, voice: 2))
                }
                test.engraved = all.sorted(by: StaffNote.order)
                if mode == 5 { test.restMarks = [.init(beat: 4, length: 4, hand: .left)] }
                test.systems![0].measures[0].slots.append(.init(beat: 3, x: 16.0 / 65))
                test.systems![0].measures[0].opticalHeads = 3
                test.systems![0].measures[1].opticalHeads = 5
                ScoreAudit.run(&test)
                CrossStaff.recover(&test, audit: audit) { _ in page }
                let left = test.playable(.left).filter { $0.beat < 8 }.map(\.pitch)
                let expected = mode == 0 ? [50, 64, 64, 65, 66, 67] : mode == 5 || mode == 6 ? [50, 64] : [50]
                guard left == expected, test.parts.count == all.count,
                    test.parts.map(\.pitch) == all.sorted(by: StaffNote.order).map(\.pitch)
                else { throw ScoreFailure("Cross-staff assignment \(space) case \(mode): \(left)") }
                let copy = try ScoreCodec.musicXML(ScoreCodec.write(test), title: "Cross-staff")
                guard copy.playable(.left).filter({ $0.beat < 8 }).map(\.pitch) == expected
                else { throw ScoreFailure("Lost cross-staff assignment in MusicXML") }
            }
        }
        print("PASS 21 cross-staff voice/diagonal cases and 9 offset tie shapes")
    }
    static func testAnnotations() throws {
        for s in [12, 18, 25] {
            let size = 40 * s
            for mode in 0...7 {
                guard let c = ScanInk.canvas(size, size, color: true) else { throw ScoreFailure("Color canvas") }
                c.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
                c.fill(.init(x: 0, y: 0, width: size, height: size))
                c.translateBy(x: 0, y: Double(size))
                c.scaleBy(x: Double(s), y: Double(-s))
                var m = ScanInk.Measure()
                var notes = [StaffNote]()
                var slots = [SourceSlot]()
                func put(
                    _ x: Double, _ pitch: Int, _ level: Int, _ beat: Double, _ length: Double, _ hand: Hand,
                    _ weak: Bool = false
                ) {
                    let y = (hand == .left ? 23.0 : 10.0) - Double(level) / 2
                    m.heads.append(
                        .init(x: x / 40, y: y / 40, dx: 0.025, dy: 0.025, hand: hand, level: level, weak: weak))
                    var n = StaffNote(beat: beat, key: Target(pitch, 0, length), hand: hand, voice: weak ? 1 : 2)
                    if weak { n.changeSymbols { $0.slurs.append(.init(kind: .start, number: 1, above: true)) } }
                    if beat == 1.5 && hand == .right {
                        n.changeSymbols { $0.slurs.append(.init(kind: .stop, number: 1, above: nil)) }
                    }
                    notes.append(n)
                    if weak && mode != 2 {
                        c.setFillColor(red: mode == 1 ? 0 : 1, green: 0, blue: mode == 1 ? 1 : 0, alpha: 1)
                        if mode != 3 { c.fill(.init(x: x - 1.8, y: y - 0.2, width: 3.6, height: 0.4)) }
                    } else {
                        c.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
                    }
                    c.fillEllipse(in: .init(x: x - 0.6, y: y - 0.5, width: 1.2, height: 1))
                }
                for (index, t) in [0.0, 1.0, 1.5].enumerated() {
                    let x = Double(9 + index * 9) + (index == 2 && mode == 5 ? 3 : 0)
                    slots.append(.init(beat: t, x: (t == 1 ? x - 0.5 : x) / 40))
                    put(x, 50, 0, t, 1, .left)
                    put(x, 71, 0, t, t == 1 ? 0.5 : 1, .right)
                    if t == 1 {
                        put(x, 74, 2, t, 0.5, .right)
                        put(x - 2, 81, 6, t, 1, .right, true)
                    }
                }
                m.bows = [(0..<4).map { CGPoint(x: Double(19 + $0) / 40, y: 7.0 / 40) }]
                c.setFillColor(red: mode == 4 ? 0 : 1, green: 0, blue: 0, alpha: 1)
                c.fill(.init(x: 19, y: 6.7, width: 3, height: 0.6))
                var l = Lesson(title: "", caption: "", tempo: 80, targets: [])
                l.meter = 3
                l.barCount = 1
                l.engraved = notes.sorted(by: StaffNote.order)
                l.systems = [
                    .init(
                        page: 1, top: 0, bottom: 1, staffTop: 0.2, staffBottom: 0.63, left: 0, right: 1, aspect: 1,
                        measures: [.init(bar: 1, left: 0, right: 1, slots: slots, opticalHeads: notes.count)],
                        opticalStaves: 2)
                ]
                if mode == 6 { l.shortBars = [.init(bar: 1, beats: 2.5, pickup: false)] }
                if mode == 7 { m.heads.removeLast() }
                ScoreAudit.run(&l)
                let before = l.parts
                ScanInk.check(&l, samples: [1: m]) { _ in c.makeImage() }
                if mode <= 1 {
                    guard l.parts.count == 7, !l.parts.contains(where: { $0.pitch == 81 }),
                        l.parts.allSatisfy({ $0.slurs.isEmpty && $0.length == 1 }),
                        l.steps(.left).map(\.beat) == [0, 1, 2], l.steps(.right).map(\.beat) == [0, 1, 2],
                        l.systems?[0].measures[0].slots.map(\.beat) == [0, 1, 2],
                        l.reviewReasons?[1]?.contains("批注") == true
                    else { throw ScoreFailure("Ink and column spacing \(mode) \(s)") }
                } else if l.parts != before {
                    throw ScoreFailure("Rejected a real head \(mode) \(s)")
                }
            }
        }
        print("PASS 24 pen, coloured note, black slur, irregular spacing and incomplete-evidence cases")
    }
    static func testMovement(_ l: Lesson, grid: RasterScale) throws {
        for spacing in [10, 16, 23] {
            for mark in [Connector.exitOnly, .splitBows, .wrongSide, .empty] {
                let page = sheet(.empty, spacing: spacing, mark: mark)
                let detector = RasterCurves(page)!
                var v = l
                var n = v.parts
                n.removeAll { $0.hand == .right && ($0.beat == 8 || $0.beat == 12) }
                n.append(.init(beat: 11.5, key: Target(71, 0, 0.5), hand: .right))
                n.append(.init(beat: 12, key: Target(71, 0, 4), hand: .right))
                v.systems![0].measures[2].slots = [.init(beat: 3.5, x: 61.0 / 65)]
                v.engraved = n.sorted(by: StaffNote.order)
                var notes = v.parts
                let count = detector.joinRows(v, notes: &notes, grid: grid)
                guard count == (mark == .splitBows ? 1 : 0) else {
                    throw ScoreFailure("Split ties \(mark) \(spacing)")
                }
                if mark == .splitBows {
                    v.engraved = notes
                    guard detector.joinRows(v, notes: &notes, grid: grid) == 0,
                        v.playable(.right).filter({ $0.pitch == 71 }).map(\.length) == [4.5]
                    else { throw ScoreFailure("Repeated detection") }
                    notes = n.sorted(by: StaffNote.order)
                    let j = notes.firstIndex(where: { $0.pitch == 71 })!
                    notes[j].key = Target(72, 0, 0.5)
                    guard detector.joinRows(v, notes: &notes, grid: grid) == 0 else {
                        throw ScoreFailure("Joined different pitches")
                    }
                }
            }
            for duration in [0.5, 1.0] {
                for mark in [Connector.oneFlag, .twoFlags, .stem, .empty, .beam] {
                    let page = sheet(.empty, spacing: spacing, mark: mark)
                    let detector = RasterCurves(page)!
                    var v = l
                    v.engraved =
                        (l.parts + [
                            StaffNote(beat: 0, key: Target(76, 0, 3), hand: .right),
                            StaffNote(beat: 3.75, key: Target(64, 0, duration), hand: .right),
                        ])
                        .sorted(by: StaffNote.order)
                    v.restMarks = [.init(beat: 3, length: 0.75, hand: .right)]
                    v.systems![0].measures[0].opticalHeads = 3
                    v.systems![0].measures[0].slots = [.init(beat: 0, x: 3.0 / 65), .init(beat: 3.75, x: 9.0 / 65)]
                    v.checkBars = [1]
                    detector.confirmDurations(&v, grid: grid, samples: [:])
                    let value = v.parts.first { $0.beat == 3.75 }?.length
                    guard value == (mark == .twoFlags ? 0.25 : duration), v.checkBars.isEmpty == (mark == .twoFlags)
                    else {
                        throw ScoreFailure("Double flag \(mark) \(spacing): \(value ?? 0)")
                    }
                }
            }
        }
        print("PASS 12 split-arc directions and 30 flag, stem and beam samples")
    }
    static func testOverlap(_ l: Lesson, grid: RasterScale) throws {
        for spacing in [10, 16, 23] {
            let s = Double(spacing)
            for mark in [Connector.bows, .phrase, .empty] {
                let detector = RasterCurves(sheet(.empty, spacing: spacing, mark: mark))!
                for count in [0, 1, 2] {
                    let pitches = [74, 74] + Array(repeating: 72, count: count) + [76, 76]
                    var notes = pitches.indices.map { i in
                        StaffNote(beat: Double(i) * 0.5, key: Target(pitches[i], 0, 0.5), hand: .right)
                    }
                    let j = 2 + count
                    notes[0].tieOut = true
                    notes[1].tieIn = true
                    notes[j].tieOut = true
                    notes[j + 1].tieIn = true
                    notes[0].changeSymbols { $0.slurs = [.init(kind: .start, number: 1, above: true)] }
                    notes[j].changeSymbols { $0.slurs = [.init(kind: .stop, number: 1, above: nil)] }
                    let mid = Double(j) * 0.5
                    let removed = detector.separateBows(
                        l, Array(notes.indices), notes: &notes,
                        columns: [0: 9 * s, 0.5: 12 * s, mid: 17 * s, mid + 0.5: 20 * s], mid: 10 * s, space: s)
                    guard removed == (mark == .bows ? 1 : 0), notes.flatMap(\.slurs).count == (mark == .bows ? 0 : 2)
                    else { throw ScoreFailure("True slur across two ties \(mark) \(spacing)") }
                }
            }
            for mark in [Connector.bows, .solid, .empty] {
                let detector = RasterCurves(sheet(.empty, spacing: spacing, mark: mark))!
                var v = l
                v.engraved =
                    (l.parts + [
                        StaffNote(beat: 0, key: Target(74, 0, 3), hand: .right, voice: 2),
                        StaffNote(beat: 3, key: Target(74, 0, 1), hand: .right, voice: 2),
                    ])
                    .sorted(by: StaffNote.order)
                v.restMarks = [.init(beat: 3, length: 2, hand: .right, voice: 1)]
                v.systems![0].measures[0].opticalHeads = 3
                v.systems![0].measures[0].slots = [.init(beat: 0, x: 9.0 / 65), .init(beat: 3, x: 12.0 / 65)]
                v.checkBars = [1]
                var proof = ScanInk.Measure()
                proof.upperRests = [.init(x: 10.5 / 65, y: 7.77 / 51)]
                detector.confirmDurations(&v, grid: grid, samples: [1: proof])
                guard v.restMarks.isEmpty == (mark == .bows), v.checkBars.isEmpty == (mark == .bows)
                else { throw ScoreFailure("Arc confused with half rest \(spacing) \(mark)") }
            }
        }
        print("PASS 27 overlapping tie/phrase and 9 true rest, tie and blank cases")
    }
}

extension RasterTests {
    static func testTextOverlap() throws {
        let bytes = NSMutableData()
        var crop = CGRect(x: 0, y: 0, width: 360, height: 200)
        guard let sink = CGDataConsumer(data: bytes), let pdf = CGContext(consumer: sink, mediaBox: &crop, nil) else {
            throw ScoreFailure("text overlay PDF")
        }
        pdf.beginPDFPage(nil)
        let font = CTFontCreateWithName("Helvetica" as CFString, 16, nil)
        let word = NSAttributedString(string: "music", attributes: [.font: font])
        pdf.textPosition = .init(x: 40, y: 110)
        CTLineDraw(CTLineCreateWithAttributedString(word), pdf)
        pdf.endPDFPage()
        pdf.closePDF()
        guard let doc = PDFDocument(data: bytes as Data), let page = doc.page(at: 0),
            page.numberOfCharacters >= 5
        else { throw ScoreFailure("selectable synthetic text") }
        let line = page.characterBounds(at: 1).union(page.characterBounds(at: 2))
        func item(_ ink: CGRect, _ sign: ScoreSign = .marcato) -> OpticalTouch {
            let area = CGRect(
                x: ink.minX / crop.width, y: 1 - ink.maxY / crop.height, width: ink.width / crop.width,
                height: ink.height / crop.height)
            return .init(
                page: 2, bar: 1, sign: sign, rect: area, step: .init(width: 8 / crop.width, height: 8 / crop.height))
        }
        let overlap = item(line)
        let actual = item(line.offsetBy(dx: 0, dy: 40))
        let one = item(page.characterBounds(at: 1).insetBy(dx: 1, dy: 1))
        guard overlap.covered(by: page), !actual.covered(by: page), !one.covered(by: page) else {
            throw ScoreFailure("distinguish multiple letters from one nearby character")
        }
        var lesson = Lesson(title: "ink", caption: "", tempo: 80, targets: [])
        var n = StaffNote(beat: 0, key: Target(60, 0, 1), hand: .right)
        n.anchor = SourceAnchor(page: 2, x: overlap.rect.midX, y: overlap.rect.midY + 0.15, span: 0.025)
        n.changeSymbols { $0.signs = [.marcato, .tenuto] }
        func checked(_ marks: [OpticalTouch], _ notes: [StaffNote], hasText: Bool = true) -> Lesson {
            var l = lesson
            l.engraved = notes
            OpticalTouch.filter(marks, from: &l) { $0 == 2 && hasText ? page : nil }
            return l
        }
        lesson.barCount = 1
        let clean = checked([overlap], [n])
        precondition(clean.parts.first?.signs == [.tenuto] && clean.warnings.count == 1)
        precondition(clean.checkBars.isEmpty && clean.reviewReasons == nil)
        precondition(!clean.warnings[0].contains("第") && !clean.warnings[0].contains("核对"))
        precondition(checked([overlap], [n], hasText: false).parts == [n])
        precondition(checked([actual], [n]).parts == [n])
        precondition(checked([overlap, actual], [n]).parts == [n])
        var sibling = n
        sibling.hand = .left
        precondition(checked([overlap], [n, sibling]).parts.allSatisfy { $0.signs.contains(.marcato) })
        lesson.checkBars = [1]
        lesson.reviewReasons = [1: "原有时值问题"]
        var disputed = checked([overlap], [n, sibling])
        OpticalTouch.filter([overlap], from: &disputed) { _ in page }
        precondition(disputed.checkBars == [1] && disputed.warnings.isEmpty)
        let detail = disputed.reviewReasons?[1] ?? ""
        precondition(detail.hasPrefix("原有时值问题。") && detail.components(separatedBy: "文字与奏法").count == 2)
        precondition(disputed.parts.allSatisfy { $0.signs.contains(.marcato) })
        sibling.anchor = nil
        precondition(checked([overlap], [sibling]).parts == [sibling])
        page.rotation = 90
        precondition(!overlap.covered(by: page))
        print("PASS lyric overlap, isolated marks, same-chord signs, ambiguous anchors, no text and rotation")
    }
}
