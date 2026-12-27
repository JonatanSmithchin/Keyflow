import SwiftUI

struct Devices: View {
    @ObservedObject var m: Studio
    private var received: Bool { m.signal.received > 0 && m.filteredChannel == nil }
    private var portName: String {
        guard let source = m.connected else { return "CT-S300" }
        return source.isCasio ? "CT-S300" : source.name
    }
    private var portStatus: String {
        if m.connected == nil { return m.usbVisible == true ? "已发现 USB" : "等待接线" }
        if m.filteredChannel != nil { return "频道不符" }
        return received ? "已收到按键" : "等你试键"
    }
    private var outputHint: String {
        if let message = m.audioProblem { return message }
        if m.routePaused { return "已暂停。确认输出设备后再恢复声音。" }
        if m.volume == 0 { return "键间音量为零，可在「音色与音量」调整。" }
        if !m.monitoring { return "开启「Mac 发声」后，按下琴键就能从 Mac 听到声音。" }
        if m.output.wireless { return "无线声音可能有延迟。跟练时建议用有线耳机。" }
        return "只听 Mac 时，请把琴身音量旋钮调到最低。USB 仍会传送按键和力度。"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 5) {
                device("pianokeys", portName, portStatus, received ? Ink.green : Ink.muted)
                link("USB")
                device("laptopcomputer", "Mac 软音源", m.monitorStatus, m.routePaused ? Ink.ochre : Ink.muted)
                link("音频")
                device(
                    m.output.isSpeaker ? "speaker.wave.2" : m.output.isHeadphones ? "headphones" : "hifispeaker",
                    m.output.name, m.routePaused ? "待确认" : m.output.wireless ? "无线输出" : "系统输出",
                    m.routePaused ? Ink.ochre : Ink.muted)
            }
            .padding(.vertical, 13).padding(.horizontal, 12)
            .background(Ink.bg, in: RoundedRectangle(cornerRadius: 14))
            HStack(spacing: 10) {
                Menu {
                    Button("自动识别卡西欧") {
                        m.preferred = nil
                        m.input.select(nil)
                    }
                    ForEach(m.midiSources) { s in
                        Button(s.name) {
                            m.preferred = s.id
                            m.input.select(s.id)
                        }
                    }
                } label: {
                    Text(m.connected?.name ?? "自动寻找 CASIO USB-MIDI")
                }
                .controlSize(.large).frame(maxWidth: 275)
                Action("", "arrow.clockwise", 0, small: true) {
                    m.input.start()
                    m.refreshUSB()
                }
                .help("重新扫描输入设备")
                Spacer()
                SwitchControl(label: "Mac 发声", value: $m.monitoring)
            }
            if let text = m.midiProblem ?? m.calibrationProblem {
                Text(text).font(.system(size: 13)).foregroundStyle(Ink.ochre)
            }
            if m.connected == nil {
                if m.usbVisible == true {
                    Explanation(
                        icon: "cable.connector", title: "Mac 发现了卡西欧，正在找 MIDI 端口",
                        message: "先退出琴上的曲库播放。若上面一直没有 CASIO USB-MIDI，关琴重新接好数据线，再开琴。")
                } else {
                    Explanation(
                        icon: "cable.connector",
                        title: m.usbVisible == false ? "Mac 还没发现卡西欧" : "等待 CASIO USB-MIDI",
                        message: "关琴，用支持数据传输的 USB Micro-B 线接到 Mac，再开琴。已经接线的话，可以换线或绕过扩展坞试试。")
                }
                Explanation(
                    icon: "pianokeys", title: "接好后按一下中央 C 再松开",
                    message: "请退出琴上的曲库播放。这里会显示音名、力度和踏板状态，试键不会记入练习。")
            } else {
                signal
                calibration
            }
            HStack(spacing: 8) {
                Image(systemName: m.routePaused ? "pause.circle" : "info.circle")
                Text(outputHint).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if m.routePaused {
                    Action("确认并恢复声音", "speaker.wave.1", 3, small: true) { m.useOutput() }
                }
            }
            .font(.system(size: 12)).foregroundStyle(m.routePaused || m.audioProblem != nil ? Ink.ochre : Ink.muted)
            HStack {
                if m.connected == nil {
                    Action("无数据线练习", "mic", 3) { m.panel = .microphone }
                        .disabled(m.studyingHarmony)
                        .help(m.studyingHarmony ? "回到练习页后可用麦克风练单音" : "用麦克风练单音")
                } else {
                    Action("试听一个音", "speaker.wave.2", 3) {
                        if m.useOutput() { m.audio.test() }
                    }
                    .disabled(m.routePaused || m.volume == 0)
                }
                Spacer()
                Action("音色与音量", "slider.horizontal.3") { m.panel = .settings }
                Action("完成", "checkmark", 1) { m.panel = nil }
            }
        }
    }
    private var signal: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 18) {
                let last = m.lastInput
                Metric(
                    value: last.map { pitchName(cap($0.number + m.correction, 0, 127)) } ?? "—", unit: "",
                    caption: "最近按键", color: Ink.brand)
                Metric(value: last.map { String($0.value) } ?? "—", unit: "/ 127", caption: "力度")
                Metric(value: last.map { String($0.channel) } ?? "—", unit: "", caption: "输入频道")
                Spacer()
                Tag(
                    text: m.pedalDown ? "踏板踩下" : m.signal.pedalReleased ? "踏板已松开" : "踏板未测试",
                    color: m.pedalDown || m.signal.pedalReleased ? Ink.green : Ink.muted)
            }
            LevelBar(value: Double(m.lastInput?.value ?? 0) / 127)
            HStack {
                if let channel = m.filteredChannel {
                    Text("琴从频道 \(channel) 发来按键，当前只接收频道 \(m.channel)。").foregroundStyle(Ink.ochre)
                    Spacer()
                    Button("接收全部频道") { m.setInputChannel(0) }.buttonStyle(.link)
                } else if received {
                    Text(
                        m.testKeys.isEmpty
                            ? "按下 \(m.signal.received) 次 · 松开 \(m.signal.released) 次"
                            : m.testKeys.sorted().map { pitchName($0) }.joined(separator: "  ")
                    )
                    .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text("试键不记入练习")
                } else {
                    Text("请弹一下中央 C 再松开。试键不记入练习。")
                }
            }
            .font(.system(size: 12)).foregroundStyle(Ink.muted)
        }
        .padding(14).background(Ink.bg, in: RoundedRectangle(cornerRadius: 12))
    }
    private var calibration: some View {
        HStack {
            Action(m.calibrating ? "取消校准" : "校准中央 C", "scope", 3, small: true) {
                m.calibrationProblem = nil
                m.calibrating.toggle()
            }
            if m.calibrating {
                Text("请在琴上按中央 C").foregroundStyle(Ink.brand)
            } else {
                Text("输入修正 \(signed(m.correction))").font(numeral(12, .medium))
                Button("还原") {
                    m.correction = 0
                    m.audio.silence()
                    m.testKeys = []
                    m.pedalDown = false
                    m.calibrationProblem = nil
                }
                .buttonStyle(.link)
            }
            Spacer()
            Menu {
                Button("全部频道") { m.setInputChannel(0) }
                ForEach(1...16, id: \.self) { i in Button("频道 \(i)") { m.setInputChannel(i) } }
            } label: {
                Text(m.channel == 0 ? "全部频道" : "频道 \(m.channel)")
            }
            .frame(width: 105)
        }
    }
    func device(_ icon: String, _ name: String, _ sub: String, _ color: Color) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 22, weight: .medium))
            Text(name).font(numeral(13, .semibold)).lineLimit(1).truncationMode(.middle).help(name)
            Text(sub).font(.system(size: 11)).foregroundStyle(color)
        }
        .frame(maxWidth: .infinity)
    }
    func link(_ name: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: "arrow.right")
            Text(name).font(numeral(11, .medium))
        }
        .foregroundStyle(Ink.muted)
    }
}
struct SoundSettings: View {
    @ObservedObject var m: Studio
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "headphones").foregroundStyle(Ink.brand)
            Text(m.output.name).fontWeight(.semibold).lineLimit(1)
            Spacer()
            if m.routePaused {
                Action("确认并恢复声音", "speaker.wave.1", 3, small: true) { m.useOutput() }
            } else {
                Tag(text: m.output.wireless ? "无线 · 可能有延迟" : "系统输出", color: m.output.wireless ? Ink.ochre : Ink.green)
            }
        }
        .padding(14).background(Ink.bg, in: RoundedRectangle(cornerRadius: 11))
        HStack {
            Text("练习音色").fontWeight(.semibold)
            Spacer()
            Segment(titles: ["原声钢琴", "电钢琴", "颤音琴", "弦乐"], current: [0, 4, 11, 48].firstIndex(of: m.patch) ?? 0) { i in
                m.patch = [0, 4, 11, 48][i]
                if !m.routePaused { m.audio.test() }
            }
        }
        HStack {
            Text("示范唱法").fontWeight(.semibold)
            Spacer()
            Segment(
                titles: GuideStyle.allCases.map(\.rawValue), current: GuideStyle.allCases.firstIndex(of: m.guide) ?? 0
            ) { i in
                m.guide = GuideStyle.allCases[i]
                if !m.routePaused && m.guide != .off {
                    m.audio.note(62, velocity: 60, sing: m.guide == .hum)
                    if m.guide == .names { m.audio.speak(62, 0.5) }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
                        if m.panel == .settings { m.audio.release(62) }
                    }
                }
            }
        }
        HStack(spacing: 12) {
            Image(systemName: "speaker.wave.1")
            Slider(value: $m.volume, in: 0...1).tint(Ink.brand)
            Text("\(Int((m.volume*100).rounded()))%").font(numeral(14)).frame(width: 45)
        }
        HStack(spacing: 9) {
            Text("音源移调").fontWeight(.semibold)
            Action("", "minus", 0, small: true) { m.transpose = max(-12, m.transpose - 1) }
            Text("\(signed(m.transpose)) 半音").font(numeral(13, .semibold)).frame(width: 60)
            Action("", "plus", 0, small: true) { m.transpose = min(12, m.transpose + 1) }
            Button("复位") { m.transpose = 0 }.buttonStyle(.link)
            Spacer()
            SwitchControl(label: "Mac 发声", value: $m.monitoring)
        }
        Text("移调只改变 Mac 播放的音高，按键提示和判分仍以谱面为准。音量只作用于键间。").font(.system(size: 12)).foregroundStyle(Ink.muted)
            .fixedSize(horizontal: false, vertical: true)
        if let e = m.audioProblem { Text(e).foregroundStyle(Ink.coral) }
        HStack {
            Action("试音", "speaker.wave.2", 3) {
                if m.useOutput() { m.audio.test() }
            }
            .disabled(m.routePaused || m.volume == 0)
            Spacer()
            Action("完成", "checkmark", 1) { m.panel = nil }
        }
    }
}
