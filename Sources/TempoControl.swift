import SwiftUI

struct TempoControl: View {
    @ObservedObject var m: Studio
    let lesson: Lesson
    @Binding var value: Int
    var editor = false
    @State private var open = false
    private var caption: String {
        guard let mark = lesson.sourceTempo, value == lesson.referenceTempo,
            abs(mark.bpm(denominator: lesson.denominator) - Double(value)) <= 0.51
        else { return "练习速度" }
        return mark.source == .midi || mark.source == .sound ? "文件速度" : "谱面速度"
    }
    var body: some View {
        HStack(spacing: 4) {
            let step = editor ? 2 : 4
            Action("", "minus", editor ? 0 : 4, small: true) { value = max(25, value - step) }
                .disabled(value <= 25).help("减慢示范").accessibilityLabel("减慢示范")
            Button {
                open = true
            } label: {
                VStack(spacing: 0) {
                    HStack(spacing: 3) {
                        Text(caption)
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                    }
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(Ink.muted)
                    Text("\(value) BPM").font(numeral(13, .semibold)).foregroundStyle(Ink.text).monospacedDigit()
                }
                .lineLimit(1).frame(width: 67, height: 32).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("设置示范速度 · 查看速度来源、点按测速、使用上次演奏速度")
            .accessibilityLabel("\(caption) \(value) BPM，设置示范速度")
            .popover(isPresented: $open) {
                TempoForm(lesson: lesson, recent: lesson.recentTempo(m.saved), value: $value, close: { open = false })
            }
            Action("", "plus", editor ? 0 : 4, small: true) { value = min(240, value + step) }
                .disabled(value >= 240).help("加快示范").accessibilityLabel("加快示范")
        }
    }
}

struct TempoForm: View {
    let lesson: Lesson
    let recent: Int?
    @Binding var value: Int
    let close: () -> Void
    @State private var taps = TapTempo()
    @State private var big = false
    @State private var proposed = 76
    private var unit: String { lesson.clockUnit.chinese() }
    private var estimate: Int? { taps.estimate(scale: big ? 3 : 1) }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("示范速度").font(.system(size: 18, weight: .bold))
                Spacer()
                Tag(text: "\(lesson.meter)/\(lesson.denominator) 拍")
            }
            VStack(alignment: .leading, spacing: 5) {
                if let mark = lesson.sourceTempo {
                    Text("\(mark.origin) · \(mark.display)").fontWeight(.semibold)
                    let rate = mark.bpm(denominator: lesson.denominator)
                    if rate > 240 || rate < 25 {
                        Text("折合每分钟 \(Int(rate.rounded())) 个\(unit)，示范可设为 25–240。")
                            .foregroundStyle(Ink.ochre)
                    }
                } else if let suggested = lesson.suggestedTempo {
                    Text("建议练习速度 · \(suggested) BPM").fontWeight(.semibold)
                } else if lesson.isImport {
                    Text("未读到明确 BPM").fontWeight(.semibold)
                    Text("先用 76 练习，也可以按你想弹的速度点几下。").foregroundStyle(Ink.muted)
                } else {
                    Text("内置练习 · 建议 \(lesson.tempo) BPM").fontWeight(.semibold)
                }
                if let word = lesson.tempoWord { Text("速度术语 · \(word)").foregroundStyle(Ink.muted) }
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Text("\(unit) / 分钟").foregroundStyle(Ink.muted).fixedSize()
                Spacer()
                TextField("速度", value: $proposed, format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder).font(numeral(16, .semibold)).frame(width: 65)
                    .multilineTextAlignment(.center)
                Stepper("", value: $proposed, in: 25...240).labelsHidden()
            }
            Slider(
                value: Binding(get: { Double(cap(proposed, 25, 240)) }, set: { proposed = Int($0.rounded()) }),
                in: 25...240, step: 1
            )
            .tint(Ink.brand).accessibilityLabel("示范速度")
            HStack {
                Button(lesson.noTempo ? "恢复 \(lesson.referenceTempo)" : "参考速度 \(lesson.referenceTempo)") {
                    proposed = lesson.referenceTempo
                }
                .buttonStyle(.link)
                Spacer()
                if let recent {
                    Button("用上次演奏速度 \(recent)") { proposed = recent }.buttonStyle(.link)
                }
            }
            FineLine()
            if lesson.compoundPulses {
                Picker("点按单位", selection: $big) {
                    Text("八分音符").tag(false)
                    Text("附点四分音符").tag(true)
                }
                .labelsHidden().pickerStyle(.segmented)
                .onChange(of: big) { _, _ in taps = TapTempo() }
            }
            Button {
                taps.tap(ProcessInfo.processInfo.systemUptime)
                if let estimate, (25...240).contains(estimate) { proposed = estimate }
            } label: {
                HStack {
                    Image(systemName: "hand.tap.fill").font(.system(size: 17))
                    Text("点按测速").fontWeight(.semibold)
                    Spacer()
                    if let estimate {
                        Text((25...240).contains(estimate) ? "\(estimate) BPM" : "超出 25–240")
                            .font(numeral(14, .bold))
                    } else if taps.times.count < 4 {
                        Text("再点 \(4-taps.times.count) 下")
                    } else {
                        Text("请保持均匀")
                    }
                }
                .padding(13).foregroundStyle(Ink.brand).background(Ink.soft, in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(Pressed())
            Text(big ? "每下算 3 个八分音符。跟练从你弹下的第一个音开始。" : "每下算 1 个\(unit)。跟练仍会按你的演奏估速。")
                .font(.system(size: 12)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("取消", action: close).buttonStyle(.plain)
                Spacer()
                Action("应用速度", "checkmark", 1, small: true) {
                    value = proposed
                    close()
                }
                .disabled(!(25...240).contains(proposed))
            }
        }
        .padding(20).frame(width: 342).font(.system(size: 13)).foregroundStyle(Ink.text)
        .onAppear {
            proposed = value
            big = lesson.compoundPulses && lesson.sourceTempo?.dots == 1 && lesson.sourceTempo?.unit == .quarter
        }
    }
}
