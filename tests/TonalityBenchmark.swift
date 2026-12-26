import Foundation

/// Optional off-line comparison. Decode the original files as the app does.
/// No score, note events, user preferences or library data enter the report.
@main enum TonalityBenchmark {
    private static func code(_ key: TonalKey?) -> Int {
        key.map { $0.tonic + ($0.minor ? 12 : 0) } ?? -1
    }

    /// Reproduce the old four-bar display from 87d7964, including its
    /// shortened windows at written changes. It did not claim modulations.
    private static func baseline(_ index: ScoreTonality) -> [Int] {
        let splits = Set(index.changes.map(\.bar))
        var result = [Int]()
        var start = 1
        for next in 2...(index.bars.upperBound + 1)
        where next - start == 4 || splits.contains(next) || next > index.bars.upperBound {
            result += Array(repeating: code(index.analyze(start...(next - 1)).key), count: next - start)
            start = next
        }
        return result
    }

    /// Evaluate ranges a reader can open. An integrated checkout
    /// also verifies the real harmony lesson's choice against this contract.
    private static func suggestion(_ analysis: Tonality, _ range: ClosedRange<Int>) -> Int {
        let expected = analysis.strength == .clear && analysis.key?.minor == false ? code(analysis.key) : -1
        #if HAS_HARMONY
            let context = HarmonyContext(range: range, analysis: analysis)
            precondition(code(context.suggestedKey) == expected)
        #endif
        return expected
    }

    /// In the first preview these mixed ranges supplied a misleading major
    /// key to the example. Recheck as manual selections even when a former
    /// inferred boundary is no longer available in the practice tab.
    private static func checkMixedRanges(_ name: String, _ index: ScoreTonality, _ display: TonalMap) {
        let examples = ["19-1": 1...50, "op54n03": 71...123]
        guard let range = examples[name] else { return }
        let reading = index.presentation(in: range).overview
        precondition(reading.key == index.analyze(range).key && reading.strength == .tentative, name)
        precondition(suggestion(reading, range) == -1, name)
        if name == "op54n03" {
            let written = display.regions.first { $0.bars == range }
            precondition(written?.key == reading.key && written?.analysis.strength == .tentative, name)
        }
    }

    static func main() async throws {
        for path in CommandLine.arguments.dropFirst() {
            let url = URL(fileURLWithPath: path)
            let pages = try Recognition.inspect(url)
            let lesson = try await Recognition.read(url, options: .init(first: 1, last: pages))
            let index = ScoreTonality(lesson)
            let map = index.map(in: index.bars)
            precondition(map.regions.flatMap(\.bars) == Array(index.bars))
            let display = index.presentation(in: index.bars)
            let name = url.deletingPathExtension().lastPathComponent
            checkMixedRanges(name, index, display)
            let cues = display.regions.compactMap { segment -> [Int]? in
                guard let previous = segment.previous, let key = segment.key else { return nil }
                precondition(segment.analysis.strength == .clear)
                return [segment.id, code(previous), code(key)]
            }
            precondition(display.modulations == cues.count)
            let automatic = display.regions.compactMap { segment -> [Int]? in
                let key = suggestion(segment.analysis, segment.bars)
                guard key >= 0 else { return nil }
                return [segment.id, segment.bars.upperBound, key]
            }
            let report: [String: Any] = [
                "shown": cues, "lesson_home": suggestion(display.overview, display.bars),
                "lesson_regions": automatic,
                "id": name,
                "baseline_global": code(index.analyze(index.bars).key), "baseline": baseline(index),
                "regions_global": code(map.overview.key),
                "regions": map.regions.flatMap { Array(repeating: code($0.key), count: $0.bars.count) },
                "modulations": map.modulations, "flagged": lesson.checkBars.count,
                "clear": map.regions.filter { $0.previous != nil && $0.analysis.strength == .clear }.map(\.id),
            ]
            print(String(decoding: try JSONSerialization.data(withJSONObject: report), as: UTF8.self))
        }
    }
}
