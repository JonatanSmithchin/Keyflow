import SwiftUI

struct Header: View {
    @ObservedObject var m: Studio
    let compact: Bool

    private func tab(_ title: String, _ icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: compact ? 5 : 7) {
                Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                Text(title).font(.system(size: 14, weight: active ? .bold : .medium))
            }
            .foregroundStyle(active ? Ink.brand : Ink.muted)
            .fixedSize(horizontal: true, vertical: false).padding(.horizontal, 5).frame(height: 63)
            .overlay(alignment: .bottom) { if active { Capsule().fill(Ink.brand).frame(height: 3) } }
        }
        .buttonStyle(Pressed()).accessibilityAddTraits(active ? .isSelected : [])
    }

    var body: some View {
        HStack(spacing: compact ? 8 : 11) {
            Logo()
            VStack(alignment: .leading, spacing: 0) {
                Text("键间").font(.system(size: 18, weight: .bold))
                Text("KEYFLOW").font(numeral(9, .bold)).tracking(1.2).foregroundStyle(Ink.muted)
            }
            if !compact { Tag(text: "本机", color: Ink.green) }
            Spacer(minLength: 3)
            HStack(spacing: compact ? 6 : 17) {
                ForEach(Page.allCases, id: \.self) { page in
                    let icon =
                        page == .pulse
                        ? "waveform.path.ecg" : page == .score ? "music.note.list" : "clock.arrow.circlepath"
                    tab(page.rawValue, icon, active: !m.studyingHarmony && m.page == page) { m.navigate(page) }
                    if page == .score {
                        tab("和弦学习", "pianokeys", active: m.studyingHarmony) { m.studyHarmony() }
                            .disabled(!m.canStudyHarmony)
                            .opacity(m.canStudyHarmony ? 1 : 0.55)
                            .help(m.canStudyHarmony ? "从 C 大调开始听和试弹" : "先结束当前练习或麦克风监听")
                    }
                }
            }
            Spacer(minLength: 3)
            HStack(spacing: 7) {
                if m.connected == nil && !m.mic.armed {
                    Action("麦克风", "mic", 3, small: true) { m.open(.microphone) }
                        .disabled(m.studyingHarmony)
                        .help(m.studyingHarmony ? "麦克风仅用于单音练习" : "没带数据线？用麦克风练单音")
                        .accessibilityLabel("麦克风单音练习")
                }
                Button {
                    m.open(.device)
                } label: {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(
                                m.connected == nil
                                    ? Color(hex: 0xADB3C4)
                                    : m.signal.received == 0 || m.filteredChannel != nil ? Ink.ochre : Ink.green
                            )
                            .frame(width: 7, height: 7)
                        Text(
                            m.connected == nil
                                ? "连接 CT-S300"
                                : m.filteredChannel != nil
                                    ? "检查频道"
                                    : m.signal.received == 0
                                        ? "请按琴键" : (m.connected?.isCasio == true ? "CT-S300 已连接" : "MIDI 已连接")
                        )
                        .font(numeral(13, .semibold))
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Ink.muted)
                    }
                    .padding(.horizontal, 12).frame(height: 31).background(Ink.bg, in: Capsule())
                }
                .buttonStyle(Pressed()).help("琴与耳机 · 连接向导")
                Action(
                    "",
                    m.routePaused
                        ? "speaker.badge.exclamationmark" : m.volume == 0 ? "speaker.slash" : "speaker.wave.2", 4,
                    small: true
                ) { m.open(.settings) }
                .help("音色与音量")
                Action("", "questionmark.circle", 4, small: true) { m.open(.help) }.help("使用帮助")
            }
        }
        .padding(.leading, 88).padding(.trailing, compact ? 14 : 24).frame(height: 64).background(.white)
        .overlay(alignment: .bottom) { FineLine() }
    }
}
struct Toolbar: View {
    @ObservedObject var m: Studio
    var body: some View {
        HStack(spacing: 10) {
            if m.playing {
                PlaybackControls(m: m) { m.stopReplay() }
            } else {
                if m.page == .pulse {
                    Text("节奏跟随").font(.system(size: 25, weight: .bold)).padding(.trailing, 6)
                    Button {
                        m.open(.rhythm)
                    } label: {
                        HStack(spacing: 11) {
                            Text(m.grid.signature).font(numeral(15, .bold))
                            FineLine(vertical: true).frame(height: 15)
                            RhythmMini(grid: m.grid).frame(width: 62, height: 21)
                            Text(m.grid.title(m.grid.pattern)).font(.system(size: 14, weight: .semibold))
                            Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Ink.muted)
                        }
                        .padding(.horizontal, 15).frame(height: 38).whitePanel(radius: 11)
                    }
                    .buttonStyle(Pressed()).help("选择拍号和节奏型")
                    if !m.live && !m.playing && m.mode == .ready {
                        Text(m.mic.armed ? "弹一个音起拍" : "等你起拍").font(.system(size: 13)).foregroundStyle(Ink.muted)
                    }
                } else {
                    Button {
                        m.open(.lessons)
                    } label: {
                        HStack(spacing: 10) {
                            Text(m.lesson.title).font(.system(size: 24, weight: .bold)).lineLimit(1)
                                .truncationMode(.middle)
                            Image(systemName: "chevron.down").font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Ink.muted)
                        }
                    }
                    .buttonStyle(Pressed()).help("选择练习")
                    if m.mic.armed {
                        Tag(text: m.hands.rawValue + " · 单音", color: Ink.green)
                    } else {
                        Segment(
                            titles: m.allowedHands.map(\.rawValue),
                            current: m.allowedHands.firstIndex(of: m.hands) ?? 0
                        ) { i in
                            m.changeHands(m.allowedHands[i])
                        }
                        .padding(.leading, 6)
                    }
                    Text("\(m.lesson.meter)/\(m.lesson.denominator) 拍").font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Ink.muted).padding(.leading, 3)
                }
                Spacer()
                if m.page == .score && !m.live && !m.playing && !m.mic.armed {
                    Action("导入乐谱", "square.and.arrow.down") { m.open(.importing) }
                }
                if m.mode == .review {
                    Action("复盘", "chart.bar.xaxis") { m.open(.report) }
                }
                if m.mic.armed {
                    if m.live { Text(timeLabel(m.elapsed)).font(numeral(15, .semibold)).foregroundStyle(Ink.muted) }
                    Action(m.live ? "结束并关闭麦克风" : "关闭麦克风", "mic.fill", 2) {
                        if m.live { m.finish() } else { m.endListening() }
                    }
                } else if m.live {
                    Text(timeLabel(m.elapsed)).font(numeral(15, .semibold)).foregroundStyle(Ink.muted)
                    Action("结束练习", "stop.fill", 2) { m.finish() }
                } else {
                    if m.page == .score {
                        Action("听示范", "play.fill", 1) { m.replay(demo: true) }.disabled(!m.isScoreAvailable)
                    } else if !m.hits.isEmpty {
                        Action(m.example ? "播放示例" : "回放", "play.fill") { m.replay() }
                    }
                    if m.mode == .ready {
                        if m.page == .pulse {
                            Action("返回示例", "arrow.uturn.backward", 3) { m.reset(true) }
                        } else {
                            Tag(text: "按键即跟练", color: Ink.green)
                        }
                    } else {
                        Action(
                            m.mode == .review ? "再练一次" : "开始练习",
                            m.mode == .review ? "arrow.counterclockwise" : "record.circle", 1
                        ) { m.reset() }
                    }
                }
            }
            Action("", m.focus ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", 0) {
                m.focus.toggle()
            }
            .help("专注模式 · Esc 退出")
        }
        .lineLimit(1).frame(height: 48)
    }
}
struct RhythmMini: View {
    var grid: Grid
    var body: some View {
        Canvas { ctx, s in
            let unit = Double(s.width) / Double(grid.beats)
            let slots = grid.slots
            for j in 0..<grid.beats {
                let x = Double(j) * unit
                let sub = slots.filter { $0 >= Double(j) && $0 < Double(j + 1) }
                for val in sub {
                    let first = Double(j) == val
                    let height = Double(s.height) * (first ? 0.87 : 0.48)
                    ctx.box(
                        CGRect(
                            x: x + (val - Double(j)) * unit + 1, y: (Double(s.height) - height) / 2,
                            width: min(4, unit / 5), height: height), first ? Ink.brand : Ink.light, 2)
                }
                if sub.isEmpty { ctx.dot(x + 2, s.height / 2, 1.6, Ink.muted) }
            }
        }
    }
}
struct PulseMeter: View {
    @ObservedObject var m: Studio
    var body: some View {
        let summary = m.summary
        let last = m.displayHit
        let color = last.map { Ink.dot($0, light: true) } ?? Ink.muted
        HStack(spacing: 22) {
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(m.bpm.map(String.init) ?? "—").font(numeral(38)).tracking(-1.5).foregroundStyle(Ink.text)
                Text("BPM").font(numeral(13, .bold)).foregroundStyle(Ink.muted)
            }
            .frame(minWidth: 90, alignment: .leading)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    ForEach(0..<m.grid.beats, id: \.self) { i in
                        let active = !m.hits.isEmpty && Int(m.playBeat) % m.grid.beats == i
                        Capsule().fill(active ? Ink.brand : i == 0 ? Ink.light : Ink.edge)
                            .frame(width: i == 0 ? 24 : 19, height: 7)
                    }
                }
                Text(m.bpm == nil ? "估速中" : m.grid.isCompound ? "大拍跟速" : "自动跟速")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.muted)
            }
            FineLine(vertical: true).frame(height: 38)
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Text("提前").font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.ochre)
                    Spacer()
                    Text(
                        last?.error == nil
                            ? "等待落点"
                            : last!.kind == 0
                                ? "合拍　\(signed(last!.error!)) ms"
                                : last!.kind < 0 ? "提前　\(abs(last!.error!)) ms" : "滞后　\(last!.error!) ms"
                    )
                    .font(numeral(14, .semibold)).foregroundStyle(color)
                    Spacer()
                    Text("滞后").font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.coral)
                }
                Canvas { ctx, s in
                    let mid = s.width / 2
                    let range = Double(last?.window ?? 60) * 2.7
                    let value = Double(last?.error ?? 0)
                    let dx = cap(value / range, -0.96, 0.96) * Double(mid)
                    ctx.box(CGRect(x: 0, y: 5, width: s.width, height: 5), Ink.edge, 2.5)
                    ctx.box(
                        CGRect(x: mid - mid / 2.7, y: 5, width: mid * 2 / 2.7, height: 5), Ink.mint.opacity(0.62), 3)
                    for i in -10...10 {
                        let x = mid + CGFloat(i) * mid / 10
                        ctx.line(
                            x, i == 0 ? 0 : 4, x, i == 0 ? 15 : 10, i == 0 ? Ink.green : Ink.muted.opacity(0.38), 1)
                    }
                    if last?.error != nil {
                        ctx.dot(mid + dx, 7.5, 7.5, .white)
                        ctx.dot(mid + dx, 7.5, 5.5, color)
                    }
                }
                .frame(height: 15)
            }
            .frame(maxWidth: 420).frame(maxWidth: .infinity)
            FineLine(vertical: true).frame(height: 38)
            Metric(value: summary.judged.isEmpty ? "—" : "\(summary.percent)", unit: "%", caption: "合拍率")
            Spacer().frame(maxWidth: 9)
            Metric(value: summary.judged.isEmpty ? "—" : "\(summary.mean)", unit: "ms", caption: "平均偏差")
            Spacer().frame(maxWidth: 9)
            Metric(value: "\(m.hits.count)", unit: "", caption: "按键数")
        }
        .padding(.horizontal, 25).frame(height: 78)
    }
}
struct HintStrip: View {
    @ObservedObject var m: Studio
    var compact = false
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: m.selected != nil ? "scope" : "waveform").font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Ink.brand)
            Text(m.hint).font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.text).lineLimit(2)
                .minimumScaleFactor(0.9)
            Spacer()
            if m.page == .score && m.lesson.isImport && !m.live && !m.playing && !m.mic.armed {
                Action("校对本节", "pencil", 3, small: true) {
                    m.intake.requestEdit(m.lesson, m, at: m.nowBar)
                }
                .help("在电子谱中修改第 \(m.nowBar) 小节")
            }
            if m.selected != nil {
                Action("取消选中", "xmark", 4, small: true) { m.selectedID = nil }
            } else if m.page == .pulse {
                Text(m.mode == .live ? "空格结束" : "点音符查看详情").font(.system(size: 12)).foregroundStyle(Ink.muted)
            } else if let pass = m.previousPass {
                Text("上遍错 \(pass.hits.filter(\.pitchMiss).count) · 漏 \(pass.omissions?.count ?? 0)")
                    .font(numeral(13, .semibold)).foregroundStyle(Ink.muted).fixedSize()
                Action("上遍复盘", "chart.bar.xaxis", 3, small: true) { m.reviewPreviousPass() }
            } else {
                if let pair = m.matchedPairs.last, m.hands == .both {
                    Text(abs(pair.milliseconds) < 18 ? "双手同步" : pair.lagging + "比另一手晚 \(abs(pair.milliseconds)) ms")
                        .font(numeral(13, .semibold))
                        .foregroundStyle(abs(pair.milliseconds) > 70 ? Ink.ochre : Ink.green)
                } else {
                    Text(m.lesson.isImport ? "点小节可单练" : "1 指为拇指").font(.system(size: 12)).foregroundStyle(Ink.muted)
                }
            }
        }
        .padding(.horizontal, 22).frame(height: compact ? 36 : 42)
    }
}
struct Room: View {
    @ObservedObject var m: Studio
    var body: some View {
        GeometryReader { geo in
            let tight = geo.size.height < 778
            let analysis = m.page == .score && m.style == .tonality
            let margin: CGFloat = geo.size.width > 1330 ? 50 : geo.size.width >= 1070 ? 32 : 21
            ZStack {
                Ink.bg
                VStack(spacing: 0) {
                    if !m.focus {
                        Header(m: m, compact: geo.size.width < 1100)
                    } else {
                        Color.clear.frame(height: 14)
                    }
                    // Keep the underlying score view mounted, including its selected key-signature range.
                    ZStack {
                        Group {
                            if m.page == .history {
                                History(m: m).padding(margin)
                            } else {
                                VStack(spacing: tight ? 8 : 13) {
                                    Toolbar(m: m).zIndex(1)
                                    VStack(spacing: 0) {
                                        if m.page == .pulse {
                                            PulseMeter(m: m)
                                            TraceHeader(m: m)
                                            Trace(m: m)
                                        } else {
                                            ScoreStage(m: m, compact: tight || geo.size.width < 1070)
                                        }
                                        if !analysis { HintStrip(m: m, compact: tight && m.page == .score) }
                                    }
                                    .background(.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                    .whitePanel(radius: 18)
                                    if !analysis && (m.page != .score || !m.largeScore || m.style == .roll) {
                                        KeyPanel(m: m)
                                            .frame(
                                                height: m.page == .score && m.style != .roll
                                                    ? cap(geo.size.height * 0.175, 133, 164)
                                                    : cap(geo.size.height * 0.225, 146, 228))
                                    }
                                }
                                .padding(.top, tight ? 6 : 15).padding(.horizontal, margin)
                                .padding(.bottom, tight ? 10 : 17)
                            }
                        }
                        .opacity(m.studyingHarmony ? 0 : 1)
                        .disabled(m.studyingHarmony)
                        .allowsHitTesting(!m.studyingHarmony)
                        .accessibilityHidden(m.studyingHarmony)
                        if m.studyingHarmony {
                            HarmonyStudy(m: m, key: HarmonyExercise.cMajor)
                                .padding(.horizontal, margin)
                                .padding(.vertical, tight ? 10 : 18)
                                .disabled(m.panel != nil)
                        }
                    }
                }
                if let p = m.panel {
                    Ink.surface.opacity(0.32).contentShape(Rectangle()).onTapGesture { m.panel = nil }
                    if p == .importing {
                        ImportPreview(m: m, flow: m.intake)
                    } else {
                        PanelView(m: m, p: p).frame(maxHeight: geo.size.height - 48)
                    }
                }
            }
            .foregroundStyle(Ink.text)
        }
        .font(.system(size: 14)).environment(\.colorScheme, .light).ignoresSafeArea()
    }
}
