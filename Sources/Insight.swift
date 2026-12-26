import Foundation

/// Give priority to patterns that recur across different measures. One conspicuous
/// attack should not dominate a take of several minutes.
struct Insight {
    let beat: Double?
    let message: String
    var hand: Hand?
    static func timing(_ summary: Summary, _ grid: Grid) -> Insight? {
        let groups = Dictionary(grouping: summary.judged.filter { !$0.pitchMiss }) {
            Int(($0.beat * 10080).rounded()) % (grid.beats * 10080)
        }
        var strongest: Insight?
        var strength = 0.0
        for key in groups.keys.sorted() {
            guard let attempts = groups[key], attempts.count >= 3 else { continue }
            let bars = Set(attempts.map { Int($0.beat) / grid.beats })
            guard bars.count >= 3 else { continue }
            for sign in [-1, 1] {
                let same = attempts.filter { $0.kind == sign }
                guard same.count >= 2, same.count * 3 >= attempts.count * 2,
                    let worst = same.max(by: { abs($0.error ?? 0) < abs($1.error ?? 0) })
                else { continue }
                let ms = Int(median(same.map { Double(abs($0.error ?? 0)) }).rounded())
                let weight = Double(same.count * ms) * Double(same.count) / Double(attempts.count)
                if weight <= strength { continue }
                strength = weight
                let position = Double(key) / 10080 + 1
                let label = String(format: "%.2f", position)
                    .replacingOccurrences(of: "\\.?0+$", with: "", options: .regularExpression)
                let direction = sign < 0 ? "提前" : "滞后"
                let action = sign < 0 ? "把前一个音的时值留足，别急着落键。" : "在前一拍把手移到位，再落键。"
                strongest = Insight(
                    beat: worst.beat,
                    message:
                        "第 \(label) 拍有 \(same.count)/\(attempts.count) 次\(direction)，中位数为 \(ms) ms。先看第 \(Int(worst.beat) / grid.beats + 1) 小节。"
                        + action)
            }
        }
        return strongest
    }
    static func hands(_ pairs: [HandPair], _ grid: Grid) -> Insight? {
        guard let worst = pairs.max(by: { abs($0.milliseconds) < abs($1.milliseconds) }), abs(worst.milliseconds) > 70
        else { return nil }
        if pairs.count >= 4 {
            for direction in [-1, 1] {
                let late = pairs.filter { $0.milliseconds * direction > 55 }
                if late.count * 3 >= pairs.count * 2,
                    let spot = late.max(by: { abs($0.milliseconds) < abs($1.milliseconds) })
                {
                    let ms = Int(median(late.map { Double(abs($0.milliseconds)) }).rounded())
                    return Insight(
                        beat: spot.beat,
                        message:
                            "\(pairs.count) 组合奏中，\(spot.lagging)有 \(late.count) 组比另一手晚，中位数 \(ms) ms。先看\(grid.label(spot.beat))，两手贴键再一起按下。"
                    )
                }
            }
        }
        return Insight(
            beat: worst.beat,
            message: "\(grid.label(worst.beat))，\(worst.lagging)比另一手晚了 \(abs(worst.milliseconds)) ms。两手先贴键，再一起按下。")
    }
}
