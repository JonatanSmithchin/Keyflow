import CoreGraphics
import Foundation

extension TestHarness {
    @MainActor static func checkScoreReading(_ folder: URL) throws {
        func openStudio() -> Studio {
            let model = Studio()
            model.audio.disabled = true
            model.startSession(dataAt: folder, hardware: false)
            return model
        }
        let model = openStudio()
        model.navigate(.score)
        model.style = .staff
        model.focus = true
        check(model.readingRows == 4, "reading starts with four systems")
        model.selectReadingRows(1)
        check(model.readingRows == 3, "minimum reading rows")
        model.selectReadingRows(99)
        model.enlargeCurrentRow = true
        model.originalRows = 5
        model.measuresPerRow = 3
        model.shutdown()

        let saved = openStudio()
        check(saved.readingScore && saved.readingRows == 5 && saved.enlargeCurrentRow, "reopen in five-row reading")
        saved.focus = false
        check(saved.originalRows == 5 && saved.measuresPerRow == 3, "regular layout survives reopening")
        saved.shutdown()
        let prefs = folder.appendingPathComponent("settings.json")
        var json = try JSONSerialization.jsonObject(with: Data(contentsOf: prefs)) as! [String: Any]
        json["readingRows"] = nil
        json["enlargeCurrentRow"] = nil
        json["threeRows"] = true
        try JSONSerialization.data(withJSONObject: json).write(to: prefs, options: .atomic)
        let m = openStudio()
        defer { m.shutdown() }
        check(m.readingScore && m.readingRows == 4 && !m.enlargeCurrentRow, "older focus preference is retained")
        let ascending = Array(36..<100)
        var sample = Lesson(title: "Scroll", caption: "", tempo: 80, targets: ascending.map { Target($0, 0) })
        var lines = [SourceLine]()
        for i in 0..<8 {
            let measures = [i * 2 + 1, i * 2 + 2]
                .map {
                    SourceMeasure(bar: $0, left: 0.1, right: 0.9, slots: [])
                }
            lines.append(
                SourceLine(
                    page: i / 3 + 1, top: 0.12, bottom: 0.42, staffTop: 0.2, staffBottom: 0.29,
                    left: 0.1, right: 0.9, aspect: 1.4, measures: measures))
        }
        sample.systems = lines
        m.imported = [sample]
        m.choose(Lesson.library.count)
        m.changeHands(.right)
        m.measuresPerRow = 2
        m.originalRows = 2
        var t = m.now
        func play(_ i: Int) {
            m.keyDown(ascending[i], at: t)
            m.keyUp(ascending[i], at: t + 0.11)
            t += 0.35
        }
        func top() -> Int { m.viewportTop(line: (m.nowBar - 1) / 2, rows: 8, visible: m.visibleRows) }
        for style in [ScoreStyle.staff, .original, .number] {
            m.style = style
            for count in 3...5 {
                m.reset()
                m.focus = true
                m.selectReadingRows(count)
                m.setViewport(m.rowsOnScreen(total: 8, automatic: 1))
                check(
                    m.visibleRows == count && m.rowsOnScreen(total: 2, automatic: 1) == 2, "short scores stay short")
                var prior = 0
                for i in ascending.indices {
                    play(i)
                    let first = top()
                    check((prior...prior + 1).contains(first), "ordinary forward playing moves by at most one row")
                    check(
                        (first..<(first + count)).contains(i / 8), "current music remains visible in all three styles"
                    )
                    prior = first
                }
                check(top() == 8 - count, "no empty ending rows")
                m.turnRows(-1)
                check(top() == 7 - count, "move up one row from the final window")
                m.turnRows(-100)
                check(top() == 0, "clamp at score start")
                m.turnRows(200)
                m.selectReadingRows(5)
                m.setViewport(5)
                check(m.manualTop == 3 && top() == 3, "expanding close to the end clamps the manual reading window")
                for i in 24...27 { play(i) }
                check(m.freeStepIndex == 27 && top() == 3, "search includes new first row after expanding near end")
                for i in 28...36 { play(i) }
                check(top() == 3, "linear playing after a manual jump never scrolls back to earlier systems")
                m.selectReadingRows(4)
                m.setViewport(4)
                check(m.freeStepIndex == 36 && m.nowBar == 10, "changing size keeps the musical position")
                m.reset()
                m.selectReadingRows(5)
                m.setViewport(5)
                m.turnRows(1)
                for i in 44...47 { play(i) }
                check(top() == 1 && m.freeStepIndex == 47, "start on the last row of a manually chosen page")
                play(48)
                check(top() == 2 && m.freeStepIndex == 48, "turn just one row when leaving a manually chosen page")
                m.focus = false
                check(m.rowsOnScreen(total: 8, automatic: 1) == (style == .original ? 2 : 1), "restore ordinary rows")
            }
        }
        m.focus = true
        m.style = .roll
        check(!m.readingScore && m.rowsOnScreen(total: 8, automatic: 2) == 2, "do not affect non-row styles")
        check(m.saved.isEmpty && !m.practiceArmed, "layout changes do not record or arm practice")
        checkReadingGeometry(lines[0])
        try checkRowDemos(lines[0])
        print("PASS 3–5 row reading, original/staff/numbers, following, bounds, magnification and migration")
    }

    @MainActor private static func checkRowDemos(_ template: SourceLine) throws {
        let m = Studio()
        m.audio.disabled = true
        m.navigate(.score)
        var score = Lesson(title: "Row demo", caption: "", tempo: 60, targets: (40..<80).map { Target($0, 0) })
        score.referenceID = UUID().uuidString
        score.playOrder = try PlayOrder([BarRun(1, 3), BarRun(1, 10)], bars: 10)
        score.systems = [1...3, 4...4, 5...7, 8...9, 10...10]
            .map { bars in
                var line = template
                line.page = bars.lowerBound < 5 ? 1 : 2
                line.measures = bars.map { SourceMeasure(bar: $0, left: 0.1, right: 0.9, slots: []) }
                return line
            }
        m.imported = [score]
        m.choose(Lesson.library.count)
        m.changeHands(.right)
        m.style = .original
        m.measuresPerRow = 3
        m.focus = true
        m.setViewport(4)
        m.selectRange(2, 3)
        m.manualTop = 1
        m.repeatDemo = true
        let cursor = m.cursor
        check(m.barsForRow(-1) == nil && m.barsForRow(5) == nil, "ignore nonexistent score rows")
        m.toggleRowDemo(4)
        check(m.rowDemo?.bars == BarRun(10, 10) && m.nowBar == 10 && m.until == 4, "original one-bar final row")
        check(m.lit == [76] && m.stepNow?.beat == 36 && m.events.count == 4, "row outside practice range is audible")
        m.togglePause()
        m.seek(to: 2.2)
        check(m.lit == [78] && m.cursor == 38 && m.paused, "seek stays inside a single row")
        m.toggleRowDemo(2)
        check(
            m.nowBar == 5 && m.until == 12 && m.motion == .running && m.lit == [56],
            "immediate switch discards old notes")
        check(
            m.demoRoute?.visits.map(\.bar) == [5, 6, 7] && m.highlightedBars == BarRun(5, 7),
            "variable printed system")
        check(m.viewportTop(line: 2, rows: 5, visible: 4) == 1, "switch without moving the viewport")
        m.advancePlayback(to: m.until)
        check(
            m.freePlay && m.rowDemo == nil && m.lit.isEmpty && m.manualTop == 1 && m.cursor == cursor,
            "return to practice position")
        check(
            m.repeatDemo && m.startBar == 2 && m.endBar == 3 && m.saved.isEmpty,
            "one pass preserves practice and repeat preferences")
        m.selectRange(nil)
        for style in [ScoreStyle.staff, .number] {
            m.style = style
            m.toggleRowDemo(2)
            check(m.demoRoute?.visits.map(\.bar) == [7, 8, 9], "use actual reflowed measures per row")
            m.toggleRowDemo(2)
            check(!m.playing && m.nowBar == 1 && m.manualTop == nil, "click again to stop")
            m.toggleRowDemo(3)
            check(m.events.count == 4 && m.nowBar == 10, "no extra measures in short final row")
            m.stopReplay()
        }
        m.armPractice()
        m.toggleRowDemo(0)
        check(!m.playing && m.practiceArmed, "row buttons do not interrupt practice")
        m.cancelPractice()
        m.replay(demo: true)
        check(m.demoRoute?.visits.count == 13 && m.rowDemo == nil, "normal demonstration retains score repeats")
        m.stopReplay()
        print("PASS single-row demo, printed and reflowed boundaries, switching, seeking and restoring position")
    }

    private static func checkReadingGeometry(_ line: SourceLine) {
        let bitmap = CGContext(
            data: nil, width: 600, height: 1000, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        bitmap.setFillColor(gray: 1, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: 600, height: 1000))
        check(line.trimmedForReading(on: bitmap.makeImage()!) == line, "a blank image keeps its original geometry")
        bitmap.setFillColor(gray: 0, alpha: 1)
        // Image coordinates start at the top. Include a single pixel above the
        // staves and a small mark below. Marks to the left belong to the margin.
        for (x, y) in [(72, 153), (100, 200), (150, 290), (513, 311), (12, 400)] {
            bitmap.fill(CGRect(x: x, y: 999 - y, width: 1, height: 1))
        }
        let fit = line.trimmedForReading(on: bitmap.makeImage()!)
        check((0.14...0.153).contains(fit.top) && (0.312...0.33).contains(fit.bottom), "trim blank bands only")
        check(
            fit.measures == line.measures && fit.staffTop == line.staffTop && fit.staffBottom == line.staffBottom,
            "page, staff and hit-test coordinates are unchanged")
        var lower = line
        lower.top = line.bottom
        lower.bottom = 0.7
        lower.staffTop = 0.49
        lower.staffBottom = 0.62
        for y in [0.118, 0.409, 0.513, 0.692] {
            bitmap.fill(CGRect(x: 130, y: 1000 - y * 1000 - 19, width: 32, height: 19))
        }
        let page = bitmap.makeImage()!
        let first = line.trimmedForReading(on: page, next: lower)
        let second = lower.trimmedForReading(on: page, previous: line)
        check(first.top <= 0.118 && second.bottom >= 0.711, "uncut outer lettering")
        check(first.bottom <= second.top && second.top <= 0.409, "move a shared cut to a blank gap above the sign")
        check(first.bottom >= 0.312 && second.bottom >= lower.staffBottom, "do not remove neighbouring staff marks")
        let rows = [fit, line, fit, fit, line]
        for h in [540.0, 670, 880] {
            let regular = SourceLine.readingHeights(rows, width: 1120, height: h)
            check(regular[0] < regular[1] && abs(regular.reduce(0, +) - h) < 0.001, "allow more height for more ink")
            let focused = SourceLine.readingHeights(rows, width: 1120, height: h, enlarge: 1)
            check(
                focused[1] > regular[1] && abs(focused.reduce(0, +) - h) < 0.001, "larger selected row fits on screen"
            )
            check(zip(regular, focused).allSatisfy { $1 >= $0 * 0.8699 }, "do not hide adjacent rows")
            check(
                SourceLine.readingHeights(rows, width: 1120, height: h, enlarge: -1) == regular, "no zoom off screen")
            let heights = ReadingLayout.enlarging(Array(repeating: h / 5, count: 5), at: 2, limit: 252, minimum: 102)
            check(
                heights.min()! >= 102 && heights[2] > h / 5 && abs(heights.reduce(0, +) - h) < 0.001,
                "all five systems fit")
        }
    }
}
