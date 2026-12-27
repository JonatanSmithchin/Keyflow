import SwiftUI

struct HarmonyButton: View {
    @ObservedObject var m: Studio
    let range: ClosedRange<Int>
    let analysis: Tonality

    var body: some View {
        Action("试试和弦", "pianokeys", 3, small: true) {
            m.openHarmony(HarmonyContext(range: range, analysis: analysis))
        }
        .disabled(!m.canStudyHarmony)
        .help("用大调三和弦比较共同音、和弦进行与转位")
    }
}

struct HarmonyPanel: View {
    @ObservedObject var m: Studio
    let context: HarmonyContext
    @State private var useC = false

    var body: some View {
        if let key = context.suggestedKey ?? (useC ? HarmonyExercise.cMajor : nil) {
            HarmonyStudy(m: m, key: key, context: context)
        } else {
            VStack(spacing: 14) {
                Image(systemName: "pianokeys").font(.system(size: 30)).foregroundStyle(Ink.brand)
                Text(context.explanation).font(.system(size: 16, weight: .semibold))
                Text("只切换练习示例，保留当前曲谱、选段和发声设置。").foregroundStyle(Ink.muted)
                Action("用 C 大调试一试", "arrow.right", 1) { useC = true }
            }
            .padding(.vertical, 24).frame(maxWidth: .infinity)
            .background(Ink.bg, in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

struct HarmonyStudy: View {
    @ObservedObject var m: Studio
    @ObservedObject var player: HarmonyPlayer
    let context: HarmonyContext?
    var returnToCourse: (() -> Void)?
    @State private var exercise: HarmonyExercise
    @State private var selected = 1
    @State private var hint = false

    init(m: Studio, key: TonalKey, context: HarmonyContext? = nil, returnToCourse: (() -> Void)? = nil) {
        self.m = m
        self.returnToCourse = returnToCourse
        self.player = m.harmonyPlayer
        self.context = context
        // The first comparison in the direct lesson is F → Dm.
        _exercise = State(initialValue: HarmonyExercise(key: key, alternative: context == nil))
    }

    private var standalone: Bool { context == nil }

    private var index: Int { player.index ?? selected }
    private var key: TonalKey { exercise.key }
    private var steps: [HarmonyChord] { exercise.chords }
    private var focused: HarmonyChord { player.current?.chord ?? steps[index] }
    private var displayedAlternative: Bool {
        index == 1 ? focused == exercise.second(true) : exercise.alternative
    }
    private var moving: Bool {
        hint && (player.index == nil || player.atPairTarget) && !exercise.reference(for: index).isEmpty
    }
    private func barLabel(_ bars: ClosedRange<Int>) -> String {
        return bars.count == 1 ? "第 \(bars.lowerBound) 小节" : "第 \(bars.lowerBound)–\(bars.upperBound) 小节"
    }

    var body: some View {
        if standalone {
            GeometryReader { geo in
                let compact = geo.size.height < 650
                VStack(spacing: compact ? 10 : 15) {
                    topics
                    VStack(alignment: .leading, spacing: compact ? 12 : 16) {
                        introduction
                        sequence
                        options
                        FineLine()
                        chordLegend
                        keyboard
                        playback
                    }
                    .padding(.horizontal, compact ? 20 : 26).padding(.vertical, compact ? 16 : 22)
                    .whitePanel(radius: 18)
                }
                .font(.system(size: 14))
                .frame(maxWidth: 1240, maxHeight: 810)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                topics
                sequence
                options
                chordLegend
                keyboard.frame(height: 146)
                guidance
                playback
            }
            .font(.system(size: 13))
        }
    }

    private var keyboard: some View {
        HarmonyKeyboard(
            key: key, from: exercise.reference(for: index), to: focused.pitches(rightOnly: exercise.rightOnly),
            showMotion: moving, m: m, expanded: standalone,
            reserveGuide: hint && selected == 1 && exercise.topic != .progression
        )
    }

    private var chordLegend: some View {
        HStack(spacing: 10) {
            Text(focused.quality).fontWeight(.semibold)
            Text(focused.tones.joined(separator: " · ")).font(numeral(standalone ? 16 : 14, .medium))
            if !exercise.rightOnly {
                FineLine(vertical: true).frame(height: 14)
                Text("左手 " + key.harmonyName(focused.bass)).foregroundStyle(Ink.blue)
            }
            Spacer()
            if moving {
                Text("○ 松开    ● 新按    ＝ 保留").foregroundStyle(Ink.muted)
            } else {
                Text("右手 " + focused.right.map(key.harmonyName).joined(separator: "  "))
                    .foregroundStyle(Ink.brand)
            }
        }
        .font(.system(size: standalone ? 14 : 13)).frame(height: standalone ? 24 : 20)
    }

    private var introduction: some View {
        let pair = exercise.pair(for: selected)
        return HStack(spacing: 16) {
            HStack(spacing: 12) {
                Text(pair[0].chord?.symbol ?? "")
                Image(systemName: "arrow.right").font(.system(size: 20, weight: .medium)).foregroundStyle(Ink.muted)
                Text(pair[1].chord?.symbol ?? "").foregroundStyle(Ink.brand)
            }
            .font(numeral(32)).fixedSize()
            FineLine(vertical: true).frame(height: 32)
            Text(prompt).font(.system(size: 16, weight: .medium)).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            hintButton
        }
        .frame(height: 50)
    }

    private var topics: some View {
        let topics = HarmonyExercise.Topic.allCases
        return HStack(spacing: 12) {
            Segment(titles: topics.map(\.rawValue), current: topics.firstIndex(of: exercise.topic) ?? 0) { i in
                let next = topics[i]
                guard next != exercise.topic else { return }
                m.clearHarmonyInput()
                selected = 1
                exercise.choose(next)
                hint = false
                if standalone && next == .inversion { exercise.alternative = true }
            }
            .fixedSize()
            Spacer(minLength: 0)
            if let context {
                Text(barLabel(context.range)).foregroundStyle(Ink.muted)
                Tag(text: key == context.suggestedKey ? "同调练习示例" : "独立练习示例")
            } else {
                Text("示例调性").foregroundStyle(Ink.muted)
            }
            Menu {
                ForEach(HarmonyExercise.keys, id: \.fifths) { other in
                    Button {
                        m.clearHarmonyInput()
                        exercise.key = other
                    } label: {
                        if other == key {
                            Label(other.name, systemImage: "checkmark")
                        } else {
                            Text(other.name)
                        }
                    }
                }
            } label: {
                Text(key.name).font(.system(size: 14, weight: .semibold))
            }
            .menuStyle(.borderlessButton).fixedSize().help("仅改变练习示例的调性，保留原谱和 Mac 发声移调")
            if standalone {
                FineLine(vertical: true).frame(height: 19)
                if let returnToCourse {
                    Action("跟书学", "book", 3, small: true, action: returnToCourse)
                }
                Action("返回" + m.page.rawValue, "arrow.uturn.backward", 4, small: true) { m.leaveHarmony() }
                    .help("返回刚才的页面 · Esc")
            }
        }
    }

    private var sequence: some View {
        let chords = steps
        return HStack(spacing: 10) {
            ForEach(chords.indices, id: \.self) { i in
                if i > 0 {
                    Image(systemName: "arrow.right").foregroundStyle(Ink.muted)
                }
                let current = index == i
                let chord = current ? focused : chords[i]
                Button {
                    player.stop()
                    selected = i
                    if standalone { play(i...i) }
                } label: {
                    VStack(spacing: 4) {
                        HStack(spacing: 8) {
                            if player.index == i {
                                Image(systemName: player.paused ? "pause.fill" : "speaker.wave.2.fill")
                            }
                            Text(chord.symbol).font(numeral(standalone ? 25 : 22))
                            Text(chord.numeral).font(numeral(15, .semibold))
                        }
                        .foregroundStyle(current ? (standalone ? Color.white : Ink.brand) : Ink.text)
                        Text(
                            hint && exercise.topic == .progression
                                ? chord.degree.function : ["起点", "准备", "属和弦", "回到主和弦"][i]
                        )
                        .font(.system(size: standalone ? 13 : 12))
                        .foregroundStyle(standalone && current ? .white.opacity(0.9) : Ink.muted)
                    }
                    .frame(maxWidth: .infinity).frame(height: standalone ? 76 : 65)
                    .background(
                        current ? (standalone ? Ink.brand : Ink.soft) : Ink.bg, in: RoundedRectangle(cornerRadius: 12)
                    )
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(current ? Ink.brand : .clear))
                }
                .buttonStyle(Pressed()).accessibilityAddTraits(current ? .isSelected : [])
                .help(standalone ? "听这个和弦" : "选择和弦")
                .accessibilityLabel("第 \(i + 1) 个和弦，\(chord.symbol)，\(chord.numeral)")
            }
        }
    }

    private var options: some View {
        HStack(spacing: 10) {
            Text(exercise.topic == .inversion ? "第二个和弦的低音" : "第二个和弦").fontWeight(.medium)
            Segment(titles: exercise.choices, current: displayedAlternative ? 1 : 0) { slot in
                player.stop()
                selected = 1
                exercise.alternative = slot == 1
            }
            if exercise.topic == .voicing {
                Action("为什么还是 \(steps[1].symbol)？", "questionmark.circle", 4, small: true) {
                    player.stop()
                    selected = 1
                    let wasClose = !exercise.alternative
                    exercise.choose(.inversion)
                    // Never demonstrate an inversion by changing both hands at once.
                    exercise.alternative = wasClose
                    hint = true
                }
            }
            Spacer()
            if exercise.topic == .inversion {
                Text(selected == 1 ? "合手 · 只换左手低音" : "合手").foregroundStyle(Ink.muted)
            } else {
                Segment(titles: ["只听右手", "合手"], current: exercise.rightOnly ? 0 : 1) { side in
                    player.stop()
                    exercise.rightOnly = side == 0
                }
            }
        }
    }

    private var guidance: some View {
        HStack(spacing: 10) {
            Image(systemName: hint ? "lightbulb.fill" : "questionmark.circle").foregroundStyle(Ink.ochre)
            Text(prompt).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            hintButton
        }
        .padding(.horizontal, 12).frame(height: 47)
        .background(Ink.bg, in: RoundedRectangle(cornerRadius: 10))
    }

    private var hintButton: some View {
        Action(hint ? "收起提示" : "看提示", hint ? "eye.slash" : "lightbulb", standalone ? 3 : 4, small: true) {
            hint.toggle()
        }
        .fixedSize()
    }

    private var prompt: String { exercise.prompt(for: selected, hint: hint) }

    private var keyboardHint: String {
        let general = "点琴键，或用电脑键盘试弹"
        guard hint, selected == 1, exercise.topic != .progression else { return general }
        let hands = exercise.pair(for: selected).map { $0.chord?.right.map(keyName) ?? [] }
        guard hands.allSatisfy({ !$0.contains("") }) else { return general }
        let first = hands[0].joined(separator: " ")
        if exercise.topic == .inversion { return "按住 \(first)，点左侧低音" }
        return "电脑键盘  \(first)  →  " + hands[1].joined(separator: " ")
    }

    private var playback: some View {
        let pair = exercise.pair(for: selected)
        let pairName = pair.map { $0.chord?.symbol ?? "" }.joined(separator: " → ")
        let compare = standalone && exercise.topic != .progression
        let listen = Action("听 " + pairName, "play.fill", compare ? 1 : 0, small: !standalone) {
            player.play(pair, on: m)
        }
        let complete = Action("听完整进行", "play.fill", compare ? 0 : 1, small: !standalone) { play(0...3) }
        return HStack(spacing: standalone ? 10 : 8) {
            if compare {
                listen
                complete
            } else {
                complete
                listen
            }
            Action("听 " + steps[selected].symbol, "speaker.wave.2", 0, small: !standalone) {
                play(selected...selected)
            }
            Spacer(minLength: 0)
            if player.index != nil {
                Action(player.paused ? "继续" : "暂停", player.paused ? "play.fill" : "pause.fill", 3, small: !standalone)
                {
                    player.togglePause()
                }
                Action("停止", "stop.fill", 0, small: !standalone) { player.stop() }
            } else if let error = player.error {
                Text(error).foregroundStyle(Ink.coral)
            } else if !m.testKeys.isEmpty {
                Text("试弹  " + m.testKeys.sorted().map(key.harmonyName).joined(separator: "  "))
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(Ink.muted)
            } else if standalone {
                Label(keyboardHint, systemImage: "keyboard")
                    .font(.system(size: 13)).foregroundStyle(Ink.muted)
            } else {
                Text(pair[0].index == pair[1].index ? "试听第二个位置的两种弹法" : "点选和弦，试听相邻两步").foregroundStyle(Ink.muted)
            }
        }
        .frame(height: standalone ? 40 : 34)
    }

    private func play(_ range: ClosedRange<Int>) {
        player.play(exercise.frames(range), on: m)
    }
}
