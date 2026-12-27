import Foundation

/// The score contributes a key estimate only. All pitches below belong to the
/// teaching example, independent of score edits, play order and transposition.
struct HarmonyContext: Identifiable {
    let id = UUID()
    let range: ClosedRange<Int>
    let analysis: Tonality

    var suggestedKey: TonalKey? {
        guard analysis.strength == .clear, let key = analysis.key, !key.minor else { return nil }
        return key
    }

    var explanation: String {
        switch analysis.strength {
        case .clear:
            return "这里倾向于 \(analysis.key?.name ?? "小调")。这个练习只介绍大调里的三和弦。"
        case .tentative: return "这里的调性估计仅供参考，暂时无法确定用哪个大调。"
        case .insufficient: return "这段的音符素材不足，还无法判断调性。"
        case .unclear: return "这段的调性不明确，可以先从没有升降号的 C 大调开始。"
        }
    }
}

extension TonalKey {
    func harmonyName(_ midi: Int) -> String {
        let name = labels[midi % 12]
        // B♯3 sounds like C4 and C♭4 like B3. Octaves follow the written letter.
        let adjust = name == "B♯" ? -1 : name == "C♭" ? 1 : 0
        return name + String(midi / 12 - 1 + adjust)
    }
}

struct HarmonyChord: Equatable {
    enum Degree: Int {
        case tonic = 0
        case supertonic = 1
        case subdominant = 3
        case dominant = 4

        var numeral: String {
            switch self {
            case .tonic: return "I"
            case .supertonic: return "ii"
            case .subdominant: return "IV"
            case .dominant: return "V"
            }
        }

        var function: String {
            switch self {
            case .tonic: return "主功能 (tonic)"
            case .supertonic, .subdominant: return "属前功能 (predominant)"
            case .dominant: return "属功能 (dominant)"
            }
        }
    }

    let degree: Degree
    let tones: [String]  // root, third, fifth, independent of voicing
    let bass: Int
    let right: [Int]
    let bassName: String
    var inverted: Bool { bassName != tones[0] }
    var symbol: String { tones[0] + (degree == .supertonic ? "m" : "") + (inverted ? "/" + bassName : "") }
    var numeral: String { degree.numeral + (inverted ? "⁶" : "") }
    var quality: String { tones[0] + (degree == .supertonic ? " 小三和弦" : " 大三和弦") }
    func pitches(rightOnly: Bool) -> [Int] { rightOnly ? right : [bass] + right }
}

/// A comparison can sound two different chords in the very same slot.
/// Keep its keyboard, symbol and sampler attached to the same chord.
struct HarmonyFrame: Equatable {
    let index: Int
    let chord: HarmonyChord?
    let pitches: [Int]
    let runOffset: Int?

    init(index: Int, chord: HarmonyChord, rightOnly: Bool) {
        self.index = index
        self.chord = chord
        runOffset = nil
        pitches = chord.pitches(rightOnly: rightOnly)
    }

    // A course frame can be an interval, a single key or a more complex sonority.
    init(index: Int, pitches: [Int], runOffset: Int? = nil) {
        self.index = index
        self.runOffset = runOffset
        chord = nil
        self.pitches = pitches
    }
}

struct HarmonyExercise: Equatable {
    enum Topic: String, CaseIterable {
        case common = "共同音"
        case progression = "和弦进行"
        case voicing = "右手排列"
        case inversion = "转位"
    }

    static let cMajor = TonalKey(tonic: 0, minor: false)
    static let keys = (-7...7).map { TonalKey(tonic: (60 + $0 * 7) % 12, minor: false, signature: $0) }

    var key: TonalKey
    var topic: Topic = .common
    var alternative = false
    var rightOnly = true

    mutating func choose(_ next: Topic) {
        guard topic != next else { return }
        // Carry IV/ii between the first two comparisons, but always start
        // the voicing and bass comparisons from the same close-position IV.
        if !([.common, .progression].contains(topic) && [.common, .progression].contains(next)) {
            alternative = false
        }
        topic = next
        rightOnly = next == .common
    }

    private func chord(_ degree: HarmonyChord.Degree, bass: Int, right: [Int]) -> HarmonyChord {
        let offset = (key.tonic + 5) % 12 - 5
        let names = key.scale
        let tones = [0, 2, 4].map { names[(degree.rawValue + $0) % 7] }
        return HarmonyChord(
            degree: degree, tones: tones, bass: bass + offset, right: right.map { $0 + offset },
            bassName: key.labels[(bass + offset) % 12])
    }

    func second(_ alternate: Bool) -> HarmonyChord {
        let close = [60, 65, 69]
        guard alternate else { return chord(.subdominant, bass: 41, right: close) }
        switch topic {
        case .common, .progression: return chord(.supertonic, bass: 50, right: [62, 65, 69])
        case .voicing: return chord(.subdominant, bass: 41, right: [65, 69, 72])
        case .inversion: return chord(.subdominant, bass: 45, right: close)
        }
    }

    var chords: [HarmonyChord] {
        let tonic = chord(.tonic, bass: 48, right: [60, 64, 67])
        return [tonic, second(alternative), chord(.dominant, bass: 43, right: [59, 62, 67]), tonic]
    }

    var choices: [String] {
        switch topic {
        case .voicing: return ["就近排列", "整体上移"]
        default: return [second(false).symbol, second(true).symbol]
        }
    }

    // Describe the same pair the listener can play, in the current key.
    func prompt(for index: Int, hint: Bool) -> String {
        let s = key.scale
        switch index {
        case 0:
            return hint
                ? "主和弦的右手是 \(s[0])、\(s[2])、\(s[4])。听听接到 \(second(alternative).symbol) 时哪些音变了。"
                : "从主和弦出发，试着在右手找到 \(s[0])、\(s[2]) 和 \(s[4])。"
        case 2:
            return hint
                ? "这里停在属和弦 \(s[4])。再点最后一格，听它怎样回到主和弦 \(s[0])。"
                : "从 \(second(alternative).symbol) 走到属和弦 \(s[4])，听起来已经结束了吗？"
        case 3:
            return hint
                ? "右手的 \(s[6]) 上行半音到 \(s[0])，\(s[4]) 留在原位。"
                : "从 \(s[4]) 回到 \(s[0])，听听右手 \(s[6]) 到 \(s[0]) 的半音移动。"
        default: break
        }
        let iv = s[3]
        let ii = s[1] + "m"
        switch topic {
        case .common:
            if !hint { return "从 \(alternative ? iv : ii) 换到 \(alternative ? ii : iv)，右手哪两个音可以不动？" }
            let move = alternative ? "\(s[0]) 移到 \(s[1])" : "\(s[1]) 移到 \(s[0])"
            return "右手保留 \(s[3]) 和 \(s[5])，只把 \(move)。"
        case .progression:
            if !hint { return "停在 \(s[4]) 和回到 \(s[0])，哪一种听起来更像结束？" }
            return "在这两种进行里，\(iv) 和 \(ii) 都为 \(s[4]) 作准备，再由 \(s[4]) 回到 \(s[0])。"
        case .voicing:
            if !hint { return "从 \(s[0]) 接到 \(iv)，哪种右手排列跳得更少？先只听右手，再听合手。" }
            let move = alternative ? "右手三个音都向右移了五个半音" : "右手保留 \(s[0])，把 \(s[2]) 移到 \(s[3])，\(s[4]) 移到 \(s[5])"
            return "\(move)。两种排列（voicing）合手时的最低音都是 \(iv)。"
        case .inversion:
            let change = "左手从 \(second(!alternative).bassName) 换成 \(second(alternative).bassName)"
            if !hint { return "右手不动，\(change)。现在最低的是根音还是三音？" }
            let position = alternative ? "三音 \(s[5]) 在下是第一转位" : "根音 \(iv) 在下是原位"
            return "转位（inversion）看合手最低音。\(position)，五音在下是第二转位。"
        }
    }

    func reference(for index: Int) -> [Int] {
        guard index == 1, topic != .progression else { return [] }
        return pair(for: index)[0].pitches
    }

    func pair(for index: Int) -> [HarmonyFrame] {
        if index == 1 && (topic == .common || topic == .inversion) {
            return [!alternative, alternative]
                .map {
                    HarmonyFrame(index: 1, chord: second($0), rightOnly: rightOnly)
                }
        }
        let end = max(1, index)
        return frames((end - 1)...end)
    }

    func frames(_ range: ClosedRange<Int>) -> [HarmonyFrame] {
        let steps = chords
        return range.map { HarmonyFrame(index: $0, chord: steps[$0], rightOnly: rightOnly) }
    }
}
