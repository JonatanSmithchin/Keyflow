import SwiftUI

struct MicPanel: View {
    @ObservedObject var m: Studio
    private var parts: [ListeningPassage] { m.micChoices }
    private var mic: ListeningState { m.mic }
    private var passageHint: String {
        if parts.isEmpty { return "本段没有可单音练习的声部。可先自由跟拍，或在谱面换一段旋律。" }
        let pending = m.lesson.checkBars.filter { n in parts.contains { $0.bars.contains(n) } }
        if !pending.isEmpty { return "可选单音段落中，第 " + pending.map(String.init).joined(separator: "、") + " 小节仍需对照原谱。" }
        return "「\(m.lesson.title)」中可用麦克风跟练的连续单音段落"
    }
    private var status: String {
        switch mic.phase {
        case .off: return "未开启"
        case .requesting: return "等待麦克风"
        case .measuring: return "正在测环境音"
        case .ready: return "仅试音"
        case .denied, .failed: return "已停用"
        }
    }
    private var hint: String {
        switch mic.phase {
        case .off: return "让琴外放，在 Mac 附近弹奏"
        case .requesting: return "请在系统提示中允许使用麦克风"
        case .measuring: return "请安静片刻"
        case .ready:
            if mic.level > -2 { return "声音过大，请调低琴身音量" }
            if mic.currentKey != nil { return "检测到单音" }
            if mic.threshold >= -35 && mic.count == 0 { return "环境偏响，安静后点「重测环境音」" }
            if mic.level > mic.threshold + 3 { return "请一次弹一个音，松开后再弹" }
            if mic.count > 0 { return "最近一次识别" }
            return "请弹一下中央 C，再松开"
        case .denied: return "请允许键间使用麦克风"
        case .failed: return "麦克风暂不可用"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: mic.enabled ? "mic.fill" : "mic.slash").foregroundStyle(Ink.brand)
                Text(mic.device.isEmpty ? "Mac 默认声音输入" : mic.device).font(.system(size: 14, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Tag(text: status, color: mic.enabled ? Ink.green : Ink.muted)
                if mic.enabled {
                    if mic.phase == .ready {
                        Button("重测环境音") { m.measureRoomAgain() }.buttonStyle(.link)
                    }
                    Button("停止") { m.endListening() }.buttonStyle(.link).foregroundStyle(Ink.coral)
                }
            }
            VStack(spacing: 15) {
                HStack(spacing: 12) {
                    Text(mic.lastKey.map(pitchName) ?? "—")
                        .font(numeral(34, .bold)).foregroundStyle(Ink.brand)
                        .frame(minWidth: 72, alignment: .leading)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(hint).font(.system(size: 14, weight: .semibold))
                        Text(mic.count == 0 ? "单音范围 C2 至 C7" : "听到 \(mic.count) 个音 · 试音不会写入练习")
                            .font(.system(size: 12)).foregroundStyle(Ink.muted)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 3) {
                        ForEach(0..<12, id: \.self) { i in
                            Capsule()
                                .fill(mic.level > Double(i * 6 - 72) ? (i >= 11 ? Ink.ochre : Ink.green) : Ink.edge)
                                .frame(width: 4, height: 7 + Double(i) * 1.65)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("输入电平").accessibilityValue("\(Int(mic.level)) 分贝")
                }
                Canvas { context, size in
                    let map = KeyMap(size, true)
                    for pitch in map.whites + map.blacks {
                        let rect = map.rect(pitch).insetBy(dx: 0, dy: 1)
                        let active = mic.currentKey == pitch
                        let accent = mic.lastKey == pitch && mic.currentKey == nil
                        let black = isBlack(pitch)
                        context.box(rect, active ? Ink.brand : accent ? Ink.green : black ? Ink.surface : .white, 2)
                        if pitch % 12 == 0 {
                            context.label(
                                pitchName(pitch), x: rect.midX, y: rect.maxY - 9, size: 9,
                                color: active || accent ? .white : Ink.muted, weight: .semibold)
                        }
                    }
                }
                .frame(height: 64).background(Ink.edge, in: RoundedRectangle(cornerRadius: 4))
                .accessibilityLabel("61 键试音图").accessibilityValue(mic.lastKey.map(pitchName) ?? "尚未收到单音")
            }
            .padding(16).background(Ink.bg, in: RoundedRectangle(cornerRadius: 14))
            if mic.phase == .denied {
                Explanation(icon: "lock", title: "麦克风权限已关闭", message: "在「系统设置 → 隐私与安全性 → 麦克风」里打开键间的开关，然后重试。")
            } else if case .failed(let text) = mic.phase {
                Explanation(icon: "exclamationmark.triangle", title: "声音输入已停止", message: text)
            } else {
                Explanation(
                    icon: "pianokeys", title: "一次弹一个音，先不用踏板",
                    message: "用琴上的钢琴音色，关掉自动伴奏。Mac 会估算音高和起拍，不回放你的琴声。双手和弦、力度和延音踏板请用 USB-MIDI。")
            }
            if mic.phase == .ready {
                if m.page == .score {
                    Text(passageHint)
                        .font(.system(size: 12)).foregroundStyle(Ink.muted).lineLimit(2)
                }
                HStack {
                    ForEach(parts) { part in
                        let all = part.bars == 1...m.lesson.bars
                        let label = part.hand.rawValue + (all ? " · 全曲" : " · \(part.span) 小节")
                        Action(label, "", 3) { m.practiceWithMicrophone(hand: part.hand) }
                            .help("跟练\(part.hand.rawValue)第 \(part.span) 小节")
                    }
                    Spacer()
                    Action("自由跟拍", "waveform.path.ecg", 1) { m.practiceWithMicrophone() }
                }
            } else {
                HStack {
                    Action("用 USB 连接", "cable.connector") { m.panel = .device }
                    Spacer()
                    Action(mic.phase == .off ? "开启麦克风试音" : mic.enabled ? "准备中" : "重试", "mic", 1) {
                        m.requestListening()
                    }
                    .disabled(mic.enabled)
                }
            }
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "lock.shield")
                Text("仅在本机分析，不保存音频。练习记录只含音符和时间等数据。结束练习或切换到其他窗口时，麦克风会关闭。")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 12)).foregroundStyle(Ink.muted)
        }
    }
}
