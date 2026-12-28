import SwiftUI

struct FallingRoll: View {
    @ObservedObject var m: Studio
    var body: some View {
        Canvas { ctx, size in
            let range = m.visibleKeyRange
            let keys = KeyMap(.init(width: size.width - 28, height: 120), range)
            let h = Double(size.height)
            let w = Double(size.width)
            ctx.box(.init(origin: .zero, size: size), Ink.surface)
            for p in keys.whites {
                let r = keys.rect(p)
                ctx.line(r.minX + 14, 0, r.minX + 14, h, .white.opacity(0.07))
            }
            let position = m.progressBeat
            let u = (h - 15) / 5.5
            for i in 0..<6 {
                let y = h - 8 - u * Double(i)
                ctx.line(14, y, w - 14, y, .white.opacity(0.10), 1, dash: [4, 5])
            }
            let low = range.lowerBound
            let high = range.upperBound
            let notes = m.rollWindow(at: position)
            let playingHand = m.hands
            var lower = Set<String>()
            var higher = Set<String>()
            for n in notes {
                let distance = n.distance
                if n.pitch < low || n.pitch > high {
                    if distance <= 1.05 {
                        if n.pitch < low { lower.insert(n.printedName) } else { higher.insert(n.printedName) }
                    }
                    continue
                }
                let y = h - 10 - distance * u
                let r = keys.rect(n.pitch)
                let barW = min(60.0, Double(r.width) * 0.88)
                let height = max(14, n.length * u - 6)
                let x = Double(r.midX) + 14
                if y < 0 || y - height > h { continue }
                let tint = Ink.key(n.hand)
                ctx.box(
                    .init(x: x - barW / 2, y: y - height, width: barW, height: height),
                    tint.opacity(playingHand.includes(n.hand) ? 1 : 0.44), min(8, height * 0.28))
                let visibleTop = max(0, y - height)
                let visibleEnd = min(h - 11, y)
                if visibleEnd - visibleTop > 12 {
                    let labelY = (visibleTop + visibleEnd) / 2
                    let chars = Double(n.printedName.count)
                    if barW < chars * 7 && visibleEnd - visibleTop > chars * 7 {
                        var key = ctx
                        key.translateBy(x: x, y: labelY)
                        key.rotate(by: .degrees(-90))
                        key.label(
                            n.printedName, x: 0, y: 0, size: max(7, min(11, barW - 1)), color: Ink.surface,
                            weight: .bold)
                    } else if barW > 6 * chars {
                        ctx.label(
                            n.printedName, x: x, y: labelY, size: min(12, barW / chars * 1.38), color: Ink.surface,
                            weight: .bold)
                    }
                }
            }
            for (left, items) in [(true, lower), (false, higher)] where !items.isEmpty {
                let side = items.sorted().joined(separator: " ")
                ctx.label(
                    left ? "‹ " + side : side + " ›", x: left ? 18 : w - 18, y: h - 40, size: 13,
                    color: Ink.early, weight: .bold, anchor: left ? .leading : .trailing)
            }
            ctx.line(14, h - 8, w - 14, h - 8, Ink.mint, 2)
            ctx.label("落键线", x: w - 30, y: h - 26, size: 12, color: Ink.mint, anchor: .trailing)
        }
    }
}
struct PerformanceMeter: View {
    @ObservedObject var m: Studio
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "waveform.path.ecg").foregroundStyle(Ink.brand)
            if let bpm = m.bpm {
                Text(m.live ? "跟随速度" : "末段速度").font(.system(size: 12)).foregroundStyle(Ink.muted)
                Text("\(bpm) BPM").font(numeral(15, .bold))
            } else {
                Text("正在估速").foregroundStyle(Ink.muted).font(.system(size: 13))
            }
            if let hit = m.displayHit {
                FineLine(vertical: true).frame(height: 18)
                Text((hit.hand.map { $0.rawValue + " " } ?? "") + pitchName(hit.pitch))
                    .foregroundStyle(hit.pitchMiss && !m.live ? Ink.coral : Ink.hand(hit.hand ?? .right))
                    .font(numeral(14, .bold))
                if hit.pitchMiss {
                    if !m.live { Tag(text: hit.extra == true ? "多弹" : "错音", color: Ink.coral) }
                } else if let error = hit.error {
                    let label = hit.kind < 0 ? "提前" : hit.kind > 0 ? "滞后" : "合拍"
                    Text(label + " " + signed(error) + " ms").font(numeral(14, .semibold))
                        .foregroundStyle(Ink.dot(hit, light: true))
                } else {
                    Tag(text: "估速参考")
                }
            }
            if !m.live && !m.omissions.isEmpty { Tag(text: "漏音 \(m.omissions.count)", color: Ink.coral) }
        }
    }
}
struct ScoreStage: View {
    @ObservedObject var m: Studio
    var compact = false
    var body: some View {
        VStack(spacing: 0) {
            if !m.readingScore {
                let options = ScoreStyle.allCases.filter { $0 != .original || m.originalURL != nil }
                HStack(spacing: compact ? 8 : 12) {
                    Segment(
                        titles: options.map(\.rawValue),
                        current: options.firstIndex(of: m.style) ?? 0
                    ) { m.style = options[$0] }
                    Spacer()
                    if m.live || m.mode == .playback {
                        PerformanceMeter(m: m)
                    } else if m.mic.armed {
                        Label("麦克风单音 · 伴奏暂停", systemImage: "mic.fill").font(.system(size: 13))
                            .foregroundStyle(Ink.green)
                        SwitchControl(label: "连续跟弹", value: $m.continuous)
                    } else {
                        SwitchControl(label: "连续跟弹", value: $m.continuous).disabled(m.live || m.playing)
                            .help(m.continuous ? "正式练习时按你的速度跟谱，弹错也继续。" : "正式练习时等你弹齐当前音再前进。")
                        if m.hands != .both { SwitchControl(label: "另一手伴奏", value: $m.playOther).disabled(m.playing) }
                        TempoControl(
                            m: m, lesson: m.lesson, value: Binding(get: { m.tempo }, set: m.setPracticeTempo)
                        )
                        .disabled(m.playing)
                        FineLine(vertical: true).frame(height: 18)
                        Menu {
                            ForEach(GuideStyle.allCases, id: \.self) { g in
                                Button {
                                    m.guide = g
                                } label: {
                                    if m.guide == g {
                                        Label(g.rawValue, systemImage: "checkmark")
                                    } else {
                                        Text(g.rawValue)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: m.guide == .off ? "pianokeys" : "waveform")
                                    .foregroundStyle(Ink.brand)
                                Text(m.guide.rawValue).font(.system(size: 13, weight: .medium))
                            }
                        }
                        .menuStyle(.borderlessButton).fixedSize().help("示范可选乐器、合成哼唱或 Do Re Mi 唱名，合手时跟随右手旋律。")
                        if m.rowDemo != nil {
                            Tag(text: "单行示范")
                        } else {
                            SwitchControl(label: "循环示范", value: $m.repeatDemo)
                        }
                    }
                }
                .padding(.horizontal, 20).frame(height: compact ? 43 : 49)
                FineLine()
            }
            if m.style == .tonality {
                TonalityPanel(m: m, fromReport: false)
                    .padding(.horizontal, 22).padding(.vertical, compact ? 12 : 20)
            } else if m.style == .roll {
                FallingRoll(m: m).clipped()
            } else if m.style == .original, let url = m.originalURL, let rows = m.lesson.systems {
                OriginalScore(m: m, url: url, rows: rows)
            } else {
                ScorePages(m: m)
            }
            FineLine()
            if !m.readingScore {
                HStack(spacing: 12) {
                    if let demo = m.rowDemo {
                        Tag(text: "第 \(demo.bars.label) 小节")
                    } else if m.mic.armed {
                        Tag(text: m.rangeTitle)
                    } else {
                        Action(m.rangeTitle, "repeat", 3, small: true) { m.open(.range) }
                    }
                    if m.lesson.isImport && !m.mic.armed && !m.live && !m.playing {
                        let id = m.lesson.id
                        OrderControl(lesson: m.lesson, compact: compact) { try m.saveOrder($0, for: id) }
                    }
                    if m.loopBar != nil && !m.mic.armed && m.rowDemo == nil {
                        Action("全曲", "arrow.uturn.backward", 4, small: true) { m.selectRange(nil) }
                    }
                    if m.style.usesScoreRows {
                        FineLine(vertical: true).frame(height: 19)
                        if m.style == .original {
                            let page = m.lesson.systems?.first(where: { $0.contains(m.nowBar) })?.page ?? 1
                            HStack(spacing: 3) {
                                Action("", "minus.magnifyingglass", 4, small: true) {
                                    m.originalRows = min(Studio.readingChoices.upperBound, m.visibleRows + 1)
                                    m.manualTop = nil
                                }
                                .disabled(
                                    m.visibleRows
                                        >= min(Studio.readingChoices.upperBound, m.lesson.systems?.count ?? 0)
                                )
                                .help("显示更多谱行")
                                Menu {
                                    Button("自动适应窗口") {
                                        m.originalRows = nil
                                        m.manualTop = nil
                                    }
                                    ForEach(1...Studio.readingChoices.upperBound, id: \.self) { count in
                                        Button("每屏 \(count) 行") {
                                            m.originalRows = count
                                            m.manualTop = nil
                                        }
                                    }
                                } label: {
                                    Text(m.originalRows.map { "每屏 \($0) 行" } ?? "自动行数")
                                }
                                .fixedSize()
                                Action("", "plus.magnifyingglass", 4, small: true) {
                                    m.originalRows = max(1, m.visibleRows - 1)
                                    m.manualTop = nil
                                }
                                .disabled(m.visibleRows == 1).help("放大原谱")
                            }
                            if !compact { Text("第 \(page) 页 · \(m.nowBar) 小节").foregroundStyle(Ink.muted) }
                        } else {
                            HStack(spacing: 3) {
                                Action("", "minus.magnifyingglass", 4, small: true) {
                                    m.measuresPerRow = min(6, m.measuresPerRow + 1)
                                }
                                .disabled(m.measuresPerRow == 6).help("每行显示更多小节")
                                Text("每行 \(m.measuresPerRow) 小节").foregroundStyle(Ink.muted)
                                Action("", "plus.magnifyingglass", 4, small: true) {
                                    m.measuresPerRow = max(2, m.measuresPerRow - 1)
                                }
                                .disabled(m.measuresPerRow == 2).help("放大乐谱")
                            }
                            SwitchControl(label: "指法唱名", value: $m.labels)
                        }
                        if m.lesson.checkBars.contains(m.nowBar) && !compact { Tag(text: "待核对", color: Ink.ochre) }
                        Action(
                            m.largeScore ? "显示琴键" : "展开乐谱", m.largeScore ? "pianokeys" : "rectangle.expand.vertical",
                            m.largeScore ? 3 : 0, small: true
                        ) { m.largeScore.toggle() }
                    }
                    Spacer()
                    if m.playing {
                        Text(m.jumpsByBar ? "← → 切换小节" : "← → 调整位置").foregroundStyle(Ink.muted)
                        FineLine(vertical: true).frame(height: 14)
                        Text(m.paused ? "空格继续" : "空格暂停").foregroundStyle(Ink.muted)
                    } else if m.freePlay {
                        if m.style == .tonality {
                            SwitchControl(label: "自动跟谱", value: $m.freeFollowEnabled)
                        }
                        if m.connected != nil {
                            let audible = m.monitoring && !m.routePaused && m.audioProblem == nil && m.volume > 0
                            Label(
                                audible ? m.output.name : m.monitorStatus,
                                systemImage: audible ? "speaker.wave.2" : "speaker.slash"
                            )
                            .lineLimit(1).foregroundStyle(audible ? Ink.green : Ink.ochre)
                        } else if m.largeScore || m.style == .tonality {
                            Label("自由弹奏", systemImage: "pianokeys").foregroundStyle(Ink.green)
                        }
                    } else {
                        Text("练习进度").foregroundStyle(Ink.muted)
                        LevelBar(
                            value: Double(max(0, m.cursor - m.targetStart))
                                / Double(max(1, m.targetEnd - m.targetStart))
                        )
                        .frame(width: 78)
                        Text("\(max(0,m.cursor-m.targetStart)) / \(m.targetEnd-m.targetStart)")
                            .font(numeral(13, .semibold))
                    }
                }
                .font(.system(size: 13)).padding(.horizontal, 22).frame(height: compact ? 42 : 45)
            }
        }
    }
}
