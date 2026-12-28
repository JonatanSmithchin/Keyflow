import SwiftUI

struct PanelView: View {
    @ObservedObject var m: Studio
    let p: Panel
    var title: String {
        switch p {
        case .range: return "选择练习小节"
        case .rhythm: return "选择节奏型"
        case .device: return "琴到耳机"
        case .microphone: return "麦克风单音练习"
        case .settings: return "Mac 声音"
        case .report: return "练习复盘"
        case .harmony: return "试试和弦"
        case .takeTonality: return "调性分析"
        case .lessons: return "选择练习"
        case .help: return "练习指南"
        case .importing: return "导入乐谱"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 19) {
            HStack {
                Text(title).font(.system(size: 22, weight: .bold))
                Spacer()
                if p == .report && !m.hits.isEmpty {
                    Action("调性分析", "chart.bar.fill", 3, small: true) { m.open(.takeTonality) }
                } else if p == .takeTonality {
                    Action("返回复盘", "chevron.left", 3, small: true) { m.open(.report) }
                }
                Action("", "xmark", 4, small: true) { m.panel = nil }.help("关闭 · Esc")
            }
            switch p {
            case .range: RangePanel(m: m, first: m.startBar, last: m.endBar)
            case .rhythm: RhythmSettings(m: m, draft: m.grid)
            case .report: Report(m: m)
            case .harmony:
                if let context = m.harmonyContext { HarmonyPanel(m: m, context: context).id(context.id) }
            case .takeTonality:
                TonalityPanel(m: m, fromReport: true).id(m.tonalitySession).frame(height: 410)
            case .importing: EmptyView()
            case .device: Devices(m: m)
            case .microphone: MicPanel(m: m)
            case .settings: SoundSettings(m: m)
            case .help: Help(m: m)
            case .lessons: LibraryView(m: m)
            }
        }
        .padding(25)
        .frame(width: [.report, .importing, .harmony, .takeTonality].contains(p) ? 800 : p == .rhythm ? 672 : 592)
        .background(.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .background(
            RoundedRectangle(cornerRadius: 22).fill(.white)
                .shadow(color: Ink.surface.opacity(0.18), radius: 32, y: 14))
    }
}
struct RhythmSettings: View {
    @ObservedObject var m: Studio
    @State var draft: Grid
    @State private var token: UUID?
    @State private var playingSlot: Double?
    func stop() {
        if token != nil && !m.live && !m.playing { m.audio.silence() }
        token = nil
        playingSlot = nil
    }
    func listen() {
        if token != nil {
            stop()
            return
        }
        guard !m.routePaused else { return }
        let id = UUID()
        token = id
        m.audio.setup()
        let seconds = 60.0 / 76
        let grid = draft
        for i in 0..<(grid.slots.count * 2) {
            let b = grid.at(i)
            let delay = b * seconds
            let local = b.truncatingRemainder(dividingBy: Double(grid.beats))
            let strong = abs(local) < 0.0001
            let downbeat = abs(local - local.rounded()) < 0.0001
            let pitch = strong ? 60 : downbeat ? 67 : 72
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard token == id, m.panel == .rhythm, !m.routePaused else { return }
                playingSlot = local
                m.audio.note(pitch, velocity: strong ? 96 : downbeat ? 76 : 51)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay + min(0.15, grid.gap(i) * seconds * 0.7)) {
                guard token == id, m.panel == .rhythm else { return }
                m.audio.release(pitch)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds * 2 * Double(grid.beats)) {
            if token == id { stop() }
        }
    }
    var body: some View {
        HStack(spacing: 15) {
            Text("拍号").fontWeight(.semibold)
            Segment(titles: ["2/4", "3/4", "4/4", "6/8"], current: draft.isCompound ? 3 : draft.beats - 2) { i in
                if i == 3 {
                    draft = Grid(beats: 2, pattern: .triplet, custom: [0, 2, 4, 6, 8, 10], compound: true)
                } else if draft.isCompound {
                    draft = Grid(beats: i + 2)
                } else {
                    draft.beats = i + 2
                    draft.writtenUnit = nil
                }
            }
            Spacer()
            Action(token == nil ? "听两小节" : "停止试听", token == nil ? "play.fill" : "stop.fill", 3, small: true) {
                listen()
            }
            .disabled(m.routePaused)
            Tag(text: "速度跟随你")
        }
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
            ForEach(Pattern.allCases.filter { $0 != .custom }, id: \.self) { type in
                let active = draft.pattern == type
                Button {
                    draft.pattern = type
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(draft.title(type)).font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(active ? Ink.brand : Ink.text)
                            Text(draft.description(type)).font(.system(size: 11)).foregroundStyle(Ink.muted)
                        }
                        Spacer()
                        RhythmMini(grid: Grid(beats: 2, pattern: type, compound: draft.compound))
                            .frame(width: 47, height: 20)
                    }
                    .padding(13).frame(height: 68)
                    .background(active ? Ink.soft : Ink.bg, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(active ? Ink.brand : .clear, lineWidth: 1.4))
                }
                .buttonStyle(Pressed())
            }
        }
        HStack {
            Text(draft.pattern == .custom ? "自定义节奏" : "拍内落点").fontWeight(.semibold)
            Spacer()
            Text(draft.isCompound ? "每小节两大拍，每大拍六格" : draft.pattern == .triplet ? "每拍三等分" : "每拍四格，空格为休止")
                .font(.system(size: 12)).foregroundStyle(Ink.muted)
            Action("自定义", "slider.horizontal.3", draft.pattern == .custom ? 3 : 0, small: true) {
                draft.pattern = .custom
            }
        }
        HStack(spacing: 12) {
            ForEach(0..<draft.beats, id: \.self) { b in
                VStack(spacing: 6) {
                    let count = draft.isCompound ? 6 : draft.pattern == .triplet ? 3 : 4
                    Text("第 \(b+1) 拍").font(numeral(11, .medium)).foregroundStyle(Ink.muted)
                    HStack(spacing: 4) {
                        ForEach(0..<count, id: \.self) { s in
                            let index = b * draft.customResolution + s
                            let position = Double(b) + Double(s) / Double(count)
                            let active = draft.slots.contains { abs($0 - position) < 0.00001 }
                            let sounding = abs((playingSlot ?? -1) - position) < 0.0001
                            Button {
                                if draft.pattern != .custom {
                                    draft.custom = Set(
                                        draft.slots.map { Int(($0 * Double(draft.customResolution)).rounded()) })
                                    draft.pattern = .custom
                                }
                                if draft.custom.contains(index) {
                                    if draft.custom.filter({ $0 < draft.beats * draft.customResolution }).count > 1 {
                                        draft.custom.remove(index)
                                    }
                                } else {
                                    draft.custom.insert(index)
                                }
                            } label: {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(sounding ? Ink.green : active ? Ink.brand : Ink.edge)
                                    .frame(height: 32)
                                    .overlay { if active { Circle().fill(.white).frame(width: 6, height: 6) } }
                            }
                            .buttonStyle(Pressed()).disabled(count == 3)
                        }
                    }
                }
            }
        }
        HStack(spacing: 12) {
            Text(
                m.routePaused
                    ? "请先确认 Mac 输出设备。" : draft.isCompound ? "按两大拍起伏，每大拍分三小拍。速度按大拍估算。" : "第一个音从首个亮格开始。之后按你自己的速度弹。"
            )
            .font(.system(size: 12)).foregroundStyle(Ink.muted)
            Spacer()
            Action("应用节奏", "checkmark", 1) {
                stop()
                m.configure(draft)
            }
        }
        .onChange(of: draft) { _, _ in stop() }.onDisappear { stop() }
    }
}
struct Explanation: View {
    var icon: String
    var title: String
    var message: String
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).foregroundStyle(Ink.brand).font(.system(size: 17, weight: .medium))
                .frame(width: 34, height: 34).background(Ink.soft, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(message).font(.system(size: 13)).foregroundStyle(Ink.muted).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}
struct Help: View {
    @ObservedObject var m: Studio
    var body: some View {
        Explanation(
            icon: "keyboard", title: "先自由弹奏，准备好再点「开始练习」",
            message: "自由弹奏时会自动跟谱，不计分、不留记录。可在谱面下方关闭「自动跟谱」。点「开始练习」后，第一个音起拍。按空格结束，点「复盘」回看。左手 Z 从 C3 开始，右手 A 从 C4 开始。")
        Explanation(icon: "mic", title: "没有数据线也能练单音", message: "点右上角「麦克风」，让琴外放。开启试音后选自由跟拍或一个单音声部。和弦、力度和踏板用 USB-MIDI。")
        Explanation(icon: "metronome", title: "你选节奏，速度由你决定", message: "左上角选择拍号和节奏型。前三个落点用于估速，之后按此前的速度评估。长停顿后重新估速。")
        Explanation(
            icon: "waveform.path.ecg", title: "读懂落点图",
            message: "彩条左端是按键时刻，长度是按住的时间。下方曲线以毫秒显示偏差，负值为提前，正值为滞后。紫色起拍不评分。点击彩条可以看详情。")
        Explanation(
            icon: "music.note.list", title: "先听，再弹",
            message: "从「图书」点曲号练《车尔尼 599》。上排右手、下排左手，分手练可开另一手伴奏。默认弹齐才前进。打开「连续跟弹」可带错继续，复盘标出错音与可能的漏音。")
        Text("⌘O 导入乐谱。大谱可选 3、4 或 5 行，用 ↑ ↓ 翻行。点谱行左侧的 ▶ 只听这一行。").font(.system(size: 12)).foregroundStyle(Ink.muted)
        HStack {
            Spacer()
            Action("知道了", "checkmark", 1) { m.panel = nil }
        }
    }
}
struct Report: View {
    @ObservedObject var m: Studio
    var body: some View {
        let s = m.summary
        let insight = m.reviewInsight
        HStack(spacing: 17) {
            Metric(value: m.bpm.map(String.init) ?? "—", unit: "BPM", caption: "末段速度")
            Metric(value: s.judged.isEmpty ? "—" : "\(s.percent)", unit: "%", caption: "合拍率", color: Ink.green)
            Metric(value: s.judged.isEmpty ? "—" : "\(s.mean)", unit: "ms", caption: "平均绝对偏差")
            Metric(value: "\(s.early)", unit: "次", caption: "提前", color: Ink.ochre)
            Metric(value: "\(s.late)", unit: "次", caption: "滞后", color: Ink.coral)
            if let ms = m.handGap { Metric(value: "\(ms)", unit: "ms", caption: "双手时差中位数", color: Ink.blue) }
            if m.page == .score { Metric(value: "\(m.hits.filter(\.pitchMiss).count)", unit: "次", caption: "错音") }
            if !m.omissions.isEmpty {
                Metric(value: "\(m.omissions.count)", unit: "个", caption: "漏音", color: Ink.coral)
            }
            Spacer()
            Text(timeLabel(m.elapsed)).font(numeral(17)).foregroundStyle(Ink.muted)
        }
        VStack(spacing: 0) {
            TraceHeader(m: m)
            Trace(m: m, review: true)
        }
        .frame(height: 235).clipShape(RoundedRectangle(cornerRadius: 12))
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if m.hits.first?.acoustic == true {
                    Label("麦克风估算", systemImage: "mic").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Ink.green)
                }
                Text(m.selected == nil ? "下一遍可以这样练" : "落点详情").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Ink.brand)
                Spacer()
                if m.page == .score && m.hands == .both {
                    Text(m.errorsByHand).font(.system(size: 12)).foregroundStyle(Ink.muted)
                }
            }
            Text(insight.message).font(.system(size: 14, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
        .background(Ink.soft, in: RoundedRectangle(cornerRadius: 11))
        HStack(spacing: 10) {
            Text("\(m.hits.count) 个音 · 已分析 \(s.judged.count) 组落点").font(.system(size: 12)).foregroundStyle(Ink.muted)
            Spacer()
            if let a = m.activeTake {
                Action("MIDI", "square.and.arrow.up", 0, small: true) { m.exportTake(a) }
                    .help(m.hits.first?.acoustic == true ? "导出估算的单音 MIDI" : "导出原演奏 MIDI")
            }
            Action("回放", "play.fill") { m.replay(back: true) }
            if let target = m.practiceTarget(for: insight) {
                Action(target.label, "repeat", 3) { m.practice(target) }
            }
            if m.hits.first?.acoustic == true && m.connected == nil {
                Action("麦克风再练", "mic", 1) {
                    m.open(.microphone)
                    m.requestListening()
                }
            } else {
                Action("再练一次", "arrow.counterclockwise", 1) { m.armPractice() }
                    .disabled(m.page == .score && !m.isScoreAvailable)
            }
        }
    }
}
struct History: View {
    @ObservedObject var m: Studio
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                Text("练习记录").font(.system(size: 25, weight: .bold))
                Tag(text: "保存在本机", color: Ink.green)
                Spacer()
                Text("共 \(m.saved.count) 次").foregroundStyle(Ink.muted)
            }
            if m.saved.isEmpty {
                VStack(spacing: 14) {
                    Spacer()
                    Image(systemName: "waveform.path.ecg.rectangle").font(.system(size: 50, weight: .light))
                        .foregroundStyle(Ink.brand)
                    Text("还没有录下练习").font(.system(size: 21, weight: .semibold))
                    Text("点「开始练习」后弹几个音，按空格结束，就能在这里回听。").foregroundStyle(Ink.muted)
                    Action("去试弹", "pianokeys", 1) { m.navigate(.pulse) }.padding(.top, 8)
                    Spacer()
                }
                .frame(maxWidth: .infinity).whitePanel()
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(m.saved) { a in
                            let s = Summary(a.hits)
                            Button {
                                m.restore(a)
                            } label: {
                                HStack(spacing: 25) {
                                    Image(systemName: a.lesson == nil ? "waveform.path.ecg" : "music.note.list")
                                        .foregroundStyle(Ink.brand).font(.title2)
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(a.name).font(.system(size: 16, weight: .bold)).lineLimit(1)
                                            .truncationMode(.middle)
                                        Text(a.date.formatted(.dateTime.month().day().hour().minute()))
                                            .font(.system(size: 12)).foregroundStyle(Ink.muted)
                                    }
                                    .frame(width: 180, alignment: .leading)
                                    Text("\(a.hits.count) 个音").foregroundStyle(Ink.muted)
                                    Spacer()
                                    Text(a.speed.map { "\($0) BPM" } ?? "估速不足").font(numeral(15, .semibold))
                                    Text(s.judged.isEmpty ? "未评级" : "合拍 \(s.percent)%").foregroundStyle(Ink.green)
                                        .frame(width: 100)
                                    Text(timeLabel(a.duration)).font(numeral(14, .medium)).foregroundStyle(Ink.muted)
                                    Image(systemName: "chevron.right").foregroundStyle(Ink.muted)
                                }
                                .padding(20).whitePanel(radius: 14)
                            }
                            .buttonStyle(Pressed())
                            .contextMenu {
                                Button("查看复盘") { m.restore(a) }
                                Button("导出这次演奏为 MIDI…") { m.exportTake(a) }
                                Button("移到废纸篓", role: .destructive) { m.removeAttempt(a) }
                            }
                        }
                    }
                    .padding(2)
                }
            }
        }
        .frame(maxWidth: 1140).frame(maxWidth: .infinity)
    }
}
