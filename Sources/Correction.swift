import SwiftUI

private struct ReviewChecklist: View {
    @ObservedObject var flow: ImportModel
    let jump: (Int) -> Void
    @State private var expanded = false
    var body: some View {
        let pending = flow.draft.checkBars
        let history = flow.draft.confirmedReviews ?? [:]
        let warnings = flow.issues
        VStack(alignment: .leading, spacing: 12) {
            if !pending.isEmpty {
                Text("待核对 \(pending.count)").font(.headline).foregroundStyle(Ink.ochre)
                entries(pending, reason: flow.reviewReason)
            }
            if !history.isEmpty {
                DisclosureGroup("已核对 \(history.count)", isExpanded: $expanded) {
                    entries(history.keys.sorted()) { history[$0] ?? "" }
                }
                .font(.headline).foregroundStyle(Ink.green)
            }
            if !warnings.isEmpty {
                Text("核对提示").font(.headline)
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(warnings.enumerated()), id: \.offset) { _, s in
                            Text(s).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: min(105, Double(warnings.count) * 48))
            }
        }
        .font(.system(size: 13)).padding(18).frame(width: 355)
        .onAppear { expanded = pending.isEmpty }
    }
    private func entries(_ bars: [Int], reason: @escaping (Int) -> String) -> some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(bars, id: \.self) { bar in
                    Button {
                        jump(bar)
                    } label: {
                        HStack(spacing: 8) {
                            Text("第 \(bar) 小节").font(numeral(12, .semibold)).fixedSize().foregroundStyle(Ink.brand)
                            Text(reason(bar)).font(.system(size: 12)).foregroundStyle(Ink.text)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 1)
                            Image(systemName: "chevron.right").foregroundStyle(Ink.muted)
                        }
                        .padding(8).frame(minHeight: 40)
                        .background(bar == flow.bar ? Ink.soft : Ink.bg, in: RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(height: min(145, Double(bars.count) * 52))
    }
}

struct EditScore: View {
    @ObservedObject var m: Studio
    @ObservedObject var flow: ImportModel
    let height: Double
    private var reviewTitle: String {
        if !flow.draft.checkBars.isEmpty { return "待核对 \(flow.draft.checkBars.count)" }
        if let history = flow.draft.confirmedReviews { return "已核对 \(history.count)" }
        return "核对提示 \(flow.issues.count)"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                HStack(spacing: 9) {
                    Image(systemName: "pencil").foregroundStyle(Ink.muted)
                    TextField("乐谱名称", text: $flow.draft.title).font(.system(size: 15, weight: .medium))
                        .textFieldStyle(.plain)
                }
                .padding(.horizontal, 11).frame(height: 34).background(Ink.bg, in: RoundedRectangle(cornerRadius: 9))
                OrderControl(lesson: flow.draft, draft: true, focusBar: { flow.jump($0) }) { try flow.setOrder($0) }
                    .disabled(flow.listening)
                TempoControl(m: m, lesson: flow.draft, value: $flow.draft.tempo, editor: true)
                    .disabled(flow.listening)
                if !flow.draft.checkBars.isEmpty || flow.draft.confirmedReviews != nil || !flow.issues.isEmpty {
                    Action(reviewTitle, "checklist", 3, small: true) {
                        flow.stop(m)
                        flow.showIssues.toggle()
                    }
                    .fixedSize()
                    .help("查看待核对、已核对的小节和其他提示")
                    .popover(isPresented: $flow.showIssues) {
                        ReviewChecklist(flow: flow) { index in
                            flow.stop(m)
                            flow.jump(index)
                            flow.showIssues = false
                        }
                    }
                }
            }
            HStack(spacing: 18) {
                if flow.thumb != nil { ImagePaper(flow: flow).frame(minWidth: 290) }
                VStack(alignment: .leading, spacing: 8) {
                    if flow.listening {
                        HStack(spacing: 12) {
                            Text("第 \(flow.bar) 小节").font(numeral(14, .semibold)).fixedSize()
                            PlaybackControls(m: flow.review, compact: true) { flow.stop(m) }
                        }
                        .zIndex(1)
                    } else {
                        navigator
                    }
                    GrandStaff(
                        m: flow.review, beginBar: flow.bar - 1, count: 1,
                        editor: flow.listening ? nil : flow.selected,
                        editorRest: flow.listening ? nil : flow.restSelection,
                        onRest: { r in
                            flow.stop(m)
                            flow.selectRest(r)
                        },
                        onPick: { note in
                            flow.stop(m)
                            flow.select(note)
                            flow.audition(note.pitch, m)
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 5)
                    .background(.white, in: RoundedRectangle(cornerRadius: 13))
                    .overlay(RoundedRectangle(cornerRadius: 13).stroke(Ink.edge))
                    if flow.listening {
                        PreviewReadout(m: flow.review, bar: flow.bar)
                    } else {
                        // Keep the add button in place as a single note becomes a chord.
                        let chord = distinctChord
                        if let note = flow.selected, chord.count > 1 || flow.recordingPitch {
                            chordRow(chord, selected: note)
                        }
                        noteRow
                        controls
                    }
                }
                .frame(minWidth: 475, maxWidth: flow.thumb == nil ? .infinity : 620)
            }
            FineLine()
            HStack(spacing: 9) {
                if !flow.warning.isEmpty {
                    Text(flow.warning).foregroundStyle(Ink.coral).font(.system(size: 12)).lineLimit(2)
                } else if let a = flow.phraseAnchor {
                    let start = Int(a.beat) / flow.draft.meter + 1
                    Text("从第 \(start) 小节 \(a.printedName) 起，选同手的后一个音")
                        .font(.system(size: 12)).foregroundStyle(Ink.brand).lineLimit(2)
                    Menu("连到这里") {
                        Button("弧线在上") { flow.endPhrase(above: true) }
                        Button("弧线在下") { flow.endPhrase(above: false) }
                    }
                    .menuStyle(.borderlessButton).fixedSize().disabled(!flow.canEndPhrase || flow.listening)
                    Button("取消") { flow.phraseAnchor = nil }.buttonStyle(.link)
                } else if !flow.existing {
                    SwitchControl(label: "保留原文件的本机副本", value: $flow.keepSource)
                } else if !flow.draft.checkBars.contains(flow.bar) && flow.draft.confirmedReviews == nil {
                    Text("只更新曲库中的电子谱。").font(.system(size: 13)).foregroundStyle(Ink.muted)
                }
                Spacer(minLength: 2)
                if flow.phraseAnchor == nil, flow.warning.isEmpty {
                    if flow.draft.checkBars.contains(flow.bar) {
                        let reason = flow.reviewReason(flow.bar)
                        Text(reason).font(.system(size: 12)).foregroundStyle(Ink.ochre).lineLimit(2).help(reason)
                    } else if flow.draft.checkBars.isEmpty, flow.draft.confirmedReviews != nil {
                        Label("待核对已清空，仍可修改", systemImage: "checkmark.circle")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.green)
                    } else if let reason = flow.draft.confirmedReviews?[flow.bar] {
                        Text("已核对 · " + reason).font(.system(size: 12)).foregroundStyle(Ink.green).lineLimit(2)
                            .help(reason)
                    }
                }
                Spacer(minLength: 2)
                Action("导出 MusicXML", "square.and.arrow.up", 0, small: true) { m.exportScore(flow.draft) }
                    .disabled(!flow.canSave)
                Action(flow.existing ? "保存校对" : "加入曲库", "pianokeys", 1) { flow.save(m) }.disabled(!flow.canSave)
            }
        }
        .frame(height: height)
    }
    var navigator: some View {
        HStack(spacing: 8) {
            Action("", "chevron.left", 0, small: true) {
                flow.stop(m)
                flow.jump(flow.bar - 1)
            }
            .disabled(flow.bar <= 1).help("上一小节")
            Menu {
                if flow.draft.bars <= 32 {
                    ForEach(1...flow.draft.bars, id: \.self) { b in
                        Button("第 \(b) 小节") {
                            flow.stop(m)
                            flow.jump(b)
                        }
                    }
                } else {
                    ForEach(Array(stride(from: 1, through: flow.draft.bars, by: 20)), id: \.self) { a in
                        let z = min(a + 19, flow.draft.bars)
                        Menu("\(a) 至 \(z) 小节") {
                            ForEach(a...z, id: \.self) { b in
                                Button("第 \(b) 小节") {
                                    flow.stop(m)
                                    flow.jump(b)
                                }
                            }
                        }
                    }
                }
            } label: {
                Text("第 \(flow.bar) / \(flow.draft.bars) 小节").font(numeral(14, .semibold))
            }
            .menuStyle(.borderlessButton).fixedSize()
            Action("", "chevron.right", 0, small: true) {
                flow.stop(m)
                flow.jump(flow.bar + 1)
            }
            .disabled(flow.bar >= flow.draft.bars).help("下一小节")
            Spacer(minLength: 0)
            let pending = flow.draft.checkBars.contains(flow.bar)
            if pending {
                Action(flow.nextReview == nil ? "确认本节" : "确认并下一处", "", 1, small: true) {
                    flow.stop(m)
                    flow.confirmBar()
                }
                .help(flow.reviewReason(flow.bar))
            } else if flow.draft.confirmedReviews?[flow.bar] != nil {
                Action("重新标为待核对", "", 0, small: true) { flow.reopenBar() }
            }
            if let next = flow.nextReview {
                Button(pending ? "先跳过" : "下一处") {
                    flow.stop(m)
                    flow.jump(next)
                }
                .buttonStyle(.link).font(.system(size: 13)).fixedSize()
                .help(pending ? "保留本节待核对，跳到第 \(next) 小节" : "跳到待核对的第 \(next) 小节")
            }
            Action("试听本节", "play.fill", 3, small: true) {
                flow.listen(m)
            }
            .disabled(flow.draft.span(from: flow.start, to: flow.end) <= 0)
        }
    }
    var noteRow: some View {
        HStack(spacing: 5) {
            if let r = flow.restSelection {
                Tag(text: r.hand.rawValue, color: Ink.hand(r.hand))
                Text("休止符").font(.system(size: 14, weight: .medium))
                Text("第 \(format(r.beat-flow.start+1)) 拍").font(numeral(12, .medium)).foregroundStyle(Ink.muted)
                if let first = flow.indices.first {
                    Button("选音符") { flow.select(flow.draft.parts[first]) }
                        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Ink.brand)
                }
            } else if let n = flow.selected, let i = flow.pick {
                Action("", "chevron.backward", 4, small: true) { flow.stepNote(-1) }.disabled(i == 0).help("上一个音")
                Text("第 \(format(n.beat-flow.start+1)) 拍").font(numeral(12, .medium)).foregroundStyle(Ink.muted)
                Text(n.printedName).font(numeral(18)).foregroundStyle(Ink.hand(n.hand))
                Action("", "chevron.forward", 4, small: true) { flow.stepNote(1) }.disabled(i + 1 >= flow.draftCount)
                    .help("下一个音")
            } else {
                Text("这里没有音符").font(.system(size: 13)).foregroundStyle(Ink.muted)
            }
            if let r = flow.selection?.rhythm, !r.groups.isEmpty {
                Text(r.groups.map { $0.ratio.label }.joined(separator: " · ")).lineLimit(1)
                    .font(numeral(12, .semibold)).fixedSize()
                    .foregroundStyle(Ink.brand).minimumScaleFactor(0.82)
                    .help(r.detail(denominator: flow.draft.denominator))
            }
            Spacer(minLength: 2)
            restMenu
            addNote
            Action("", "trash", 4, small: true) {
                if flow.restSelection != nil { flow.removeRest() } else { flow.remove() }
            }
            .disabled(flow.selected == nil && flow.restSelection == nil)
            .help(flow.restSelection == nil ? "只删除选中的音 · Delete" : "删除选中的休止 · Delete")
            Action("", "arrow.uturn.backward", 4, small: true) { flow.undo() }.disabled(flow.undoStack.isEmpty)
                .help("撤销校对 · ⌘Z")
        }
        .lineLimit(1).minimumScaleFactor(0.81).disabled(flow.listening)
    }
    @ViewBuilder private var addNote: some View {
        if let n = flow.selected {
            HStack(spacing: 0) {
                Action("同拍加音", "plus", 3, small: true) { flow.insert() }
                    .help("保留 \(n.printedName)，在同一拍加一个音，手别、声部和时值不变")
                FineLine(vertical: true).frame(height: 15)
                Menu {
                    Button("在此音结束处加音") { flow.insertAfter() }
                } label: {
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Ink.brand).frame(width: 26, height: 32).contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("其他加音方式").help("在此音结束处加音")
            }
            .background(Ink.soft, in: RoundedRectangle(cornerRadius: 8))
        } else if flow.restSelection != nil {
            Action("转为音符", "plus", 3, small: true) { flow.insert() }
                .help("用等时值的音符替换选中的休止")
        } else {
            Action("添加音符", "plus", 3, small: true) { flow.insert() }
                .help("在本节起始处添加音符")
        }
    }
    func format(_ n: Double) -> String {
        for d in [1, 2, 3, 4, 5, 6, 7, 8, 9, 12, 14, 16, 24, 32]
        where abs(n * Double(d) - (n * Double(d)).rounded()) < 0.00002 {
            let a = Int((n * Double(d)).rounded())
            if d == 1 { return String(a) }
            let lead = a >= d ? "\(a/d) " : ""
            return lead + "\(a%d)/\(d)"
        }
        return String(format: "%.3f", n).replacingOccurrences(of: "\\.?0+$", with: "", options: .regularExpression)
    }
    var pedalMenu: some View {
        let at = flow.chosenBeat
        let current = flow.pedalsHere.filter { $0.kind != .sostenuto }
        return Menu("延音踏板") {
            Section("第 \(format(at-flow.start+1)) 拍") {
                Button("踩下") { flow.editPedal(.start, at: at) }
                Button("放开") { flow.editPedal(.stop, at: at) }
                Button("换踏板") { flow.editPedal(.change, at: at) }
                Button("在本节末放开") { flow.editPedal(.stop, at: flow.notatedBounds.upperBound) }
            }
            if !current.isEmpty {
                Section("移除本节踏板记号") {
                    ForEach(Array(current.enumerated()), id: \.offset) { _, p in
                        let action = p.kind == .change ? "换踏板" : [.start, .resume].contains(p.kind) ? "踩下" : "放开"
                        let when = p.beat == flow.end ? "末尾" : "第 \(format(p.beat-flow.start+1)) 拍"
                        Button("\(when) · \(action)") { flow.editPedal(nil, at: p.beat) }
                    }
                }
            }
        }
    }
    var phraseMenu: some View {
        Menu("乐句线") {
            Button(flow.phraseAnchor == nil ? "从此音开始" : "改从此音开始") { flow.beginPhrase() }
            if flow.phraseAnchor != nil {
                Button("连到此音 · 上方") { flow.endPhrase(above: true) }.disabled(!flow.canEndPhrase)
                Button("连到此音 · 下方") { flow.endPhrase(above: false) }.disabled(!flow.canEndPhrase)
                Button("取消连线") { flow.phraseAnchor = nil }
            }
            let links = flow.selectedPhrases
            if !links.isEmpty {
                Divider()
                ForEach(Array(links.enumerated()), id: \.offset) { _, link in
                    let first = Int(link.from.beat) / flow.draft.meter + 1
                    let last = Int(link.to.beat) / flow.draft.meter + 1
                    Button("移除 \(first) 节 \(link.from.printedName) → \(last) 节 \(link.to.printedName)") {
                        flow.removePhrase(link)
                    }
                }
            }
        }
    }
    func symbolMenu(_ n: StaffNote) -> some View {
        Menu {
            Button(n.tieOut ? "取消延音线" : "延音至下一个同音") { flow.modify(tieOut: !n.tieOut) }.disabled(!flow.canTie)
            phraseMenu
            pedalMenu
            if n.tremolo?.paired == true {
                Text("双音交替 · 原谱 \(n.tremolo?.strokes ?? 0) 划")
                if flow.canRemoveUnpaired {
                    Button("移除此音未配对的双音交替记号") { flow.setRepetitions(nil) }
                }
            } else {
                Menu(n.tremolo == nil ? "轮指 · 同音反复" : "轮指 · \(n.tremolo?.strokes ?? 0) 划") {
                    Button("不反复") { flow.setRepetitions(nil) }
                    ForEach(1...4, id: \.self) { count in
                        let strokes = max(0, n.rhythm?.unit?.power ?? 0) + count
                        let type = NoteUnit.allCases.first { $0.power == strokes }?.chinese ?? ""
                        Button("\(count) 划 · \(type)音符") { flow.setRepetitions(count) }
                    }
                }
            }
            Menu("延长记号") {
                Button(n.signs.contains(.fermata) ? "移除上方延长" : "在上方标记") { flow.toggle(.fermata) }
                Button(n.signs.contains(.invertedFermata) ? "移除下方延长" : "在下方标记") { flow.toggle(.invertedFermata) }
            }
            Divider()
            ForEach(
                [
                    ScoreSign.staccato, .staccatissimo, .detachedLegato, .tenuto, .accent, .marcato, .trill, .mordent,
                    .upperMordent, .turn,
                    .invertedTurn, .arpeggiate,
                ], id: \.self
            ) { sign in
                Button {
                    flow.toggle(sign)
                } label: {
                    if n.signs.contains(sign) {
                        Label(sign.label, systemImage: "checkmark")
                    } else {
                        Text(sign.label)
                    }
                }
            }
            Divider()
            ForEach(Array(n.graces.indices), id: \.self) { i in
                let cue = n.graces[i]
                Menu("\(cue.after ? "后倚音":"倚音") \(cue.note.printedName)") {
                    Button("升半音") { flow.editGrace(i, pitch: cue.pitch + 1) }.disabled(cue.pitch >= 127)
                    Button("降半音") { flow.editGrace(i, pitch: cue.pitch - 1) }.disabled(cue.pitch <= 0)
                    Button(cue.slash ? "去掉斜线" : "加上斜线") { flow.updateGrace(i, slash: !cue.slash) }
                    Menu("符尾") {
                        ForEach(1...3, id: \.self) { count in
                            Button("\(count) 条") { flow.updateGrace(i, flags: count) }
                        }
                    }
                    Button("移除此音") { flow.editGrace(i) }
                }
            }
            ForEach([false, true], id: \.self) { after in
                Menu(after ? "添加后倚音" : "添加前倚音") {
                    ForEach(max(0, n.pitch - 12)...min(127, n.pitch + 12), id: \.self) { pitch in
                        Button(pitchName(pitch)) { flow.editGrace(nil, pitch: pitch, after: after) }
                    }
                }
                .disabled(n.graces.count >= 16)
            }
        } label: {
            let count =
                n.graces.count + n.signs.filter { $0 != .trembleEnd && $0 != .trembleStart }.count
                + (n.tieOut ? 1 : 0) + flow.selectedPhrases.count + (n.tremolo == nil ? 0 : 1)
            Text(count > 0 ? "记号 \(count)" : "记号")
        }
        .menuStyle(.borderlessButton).fixedSize()
    }
    @ViewBuilder var controls: some View {
        if let r = flow.restSelection {
            silenceControls(r)
        } else if let n = flow.selected {
            VStack(spacing: 9) {
                HStack(spacing: 7) {
                    Segment(titles: ["右手", "左手"], current: n.hand == .right ? 0 : 1) {
                        flow.modify(hand: $0 == 0 ? .right : .left)
                    }
                    Spacer(minLength: 1)
                    if m.connected != nil || flow.recordingPitch {
                        SwitchControl(label: "琴键改音", value: $flow.recordingPitch)
                            .help("按一个键修改选中音，同时按多个键将它改成和弦。原有的其他音保留。")
                    }
                    symbolMenu(n)
                    Spacer(minLength: 1)
                    pitchControl(n)
                }
                HStack(spacing: 11) {
                    Adjuster(
                        label: "落点", value: format(n.beat - flow.start + 1),
                        canDown: n.beat - flow.quantum >= flow.notatedBounds.lowerBound - 0.00001,
                        canUp: n.beat + flow.quantum < flow.notatedBounds.upperBound - 0.00001
                    ) {
                        flow.modify(beat: n.beat + Double($0) * flow.quantum)
                    }
                    FineLine(vertical: true).frame(height: 20)
                    Adjuster(
                        label: "时值", value: format(n.length) + " 拍", canDown: n.length > flow.quantum + 0.00001,
                        canUp: n.beat + n.length < flow.notatedBounds.upperBound - 0.00001
                    ) { flow.modify(length: n.length + Double($0) * flow.quantum) }
                    stepMenu
                }
            }
            .padding(11).background(Ink.bg, in: RoundedRectangle(cornerRadius: 12)).disabled(flow.listening)
        } else {
            Text("点「添加音符」写入第一个音，也可用「添加休止」补写空拍。")
                .font(.system(size: 13)).foregroundStyle(Ink.muted).frame(height: 95)
        }
    }
    private func pitchControl(_ note: StaffNote) -> some View {
        HStack(spacing: 4) {
            Action("", "chevron.down", 0, small: true) { changePitch(note.pitch - 1) }
                .disabled(note.pitch <= 0).accessibilityLabel("降半音").help("选中音降半音")
            Button {
                flow.audition(note.pitch, m)
            } label: {
                HStack(spacing: 4) {
                    Text(note.printedName).font(numeral(14, .semibold))
                    Image(systemName: "speaker.wave.2").font(.system(size: 11))
                }
                .foregroundStyle(Ink.hand(note.hand)).frame(minWidth: 52, minHeight: 32)
            }
            .buttonStyle(Pressed()).help("试听选中的音")
            Action("", "chevron.up", 0, small: true) { changePitch(note.pitch + 1) }
                .disabled(note.pitch >= 127).accessibilityLabel("升半音").help("选中音升半音")
        }
    }
    private func changePitch(_ pitch: Int) {
        flow.modify(pitch: pitch)
        if let value = flow.selected?.pitch, value == pitch { flow.audition(value, m) }
    }
    private var distinctChord: [StaffNote] {
        var seen = Set<Int>()
        return flow.selectedChord.filter { seen.insert($0.pitch).inserted }
    }
    private func chordRow(_ chord: [StaffNote], selected: StaffNote) -> some View {
        HStack(spacing: 7) {
            if chord.count > 1 {
                Text("同拍和弦").foregroundStyle(Ink.muted).fixedSize()
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(chord, id: \.pitch) { tone in
                                let active = tone.pitch == selected.pitch
                                Button {
                                    flow.select(tone)
                                    flow.audition(tone.pitch, m)
                                } label: {
                                    Text(tone.printedName).font(numeral(13, .semibold))
                                        .foregroundStyle(active ? .white : Ink.hand(tone.hand))
                                        .padding(.horizontal, 8).frame(height: 26)
                                        .background(
                                            active ? Ink.hand(tone.hand) : .white,
                                            in: RoundedRectangle(cornerRadius: 7))
                                }
                                .buttonStyle(Pressed()).accessibilityAddTraits(active ? .isSelected : [])
                                .help("选中并试听 \(tone.printedName)")
                            }
                        }
                    }
                    .onChange(of: selected, initial: true) { _, note in proxy.scrollTo(note.pitch) }
                }
                .frame(height: 26)
                Action("听和弦", "speaker.wave.2", 4, small: true) { flow.audition(chord.map(\.pitch), m) }
                    .fixedSize().help("试听同手、同声部、同拍且等时值的音")
            }
            if flow.recordingPitch {
                Text("单按改所选音，齐按补成和弦").foregroundStyle(Ink.green).fixedSize()
                if chord.count <= 1 { Spacer() }
            }
        }
        .padding(.horizontal, 9).frame(height: 32)
        .background(Ink.bg, in: RoundedRectangle(cornerRadius: 9))
        .font(.system(size: 12, weight: .medium))
    }
    var restMenu: some View {
        Menu {
            if let n = flow.selected {
                let count = flow.selectedChord.count
                Button(count > 1 ? "把选中和弦（\(count) 音）改为休止" : "把 \(n.printedName) 改为休止符") {
                    flow.replaceWithRest()
                }
            } else if flow.restSelection != nil {
                Button("删除选中的休止符") { flow.removeRest() }
                Button("改为音符") { flow.insert() }
            }
            if !flow.barRests.isEmpty {
                Section("本节休止") {
                    ForEach(Array(flow.barRests.enumerated()), id: \.offset) { _, r in
                        Button(
                            "\(r.hand.rawValue) · 第 \(format(r.beat-flow.start+1)) 拍 · \(format(r.length)) 拍\(r.fermata != nil ? " · 延长":"")"
                        ) {
                            flow.selectRest(r)
                        }
                    }
                }
            }
            Section("在空拍处补休止") {
                ForEach([Hand.right, .left], id: \.self) { hand in
                    let gaps = flow.openings(hand)
                    if gaps.isEmpty {
                        Text("\(hand.rawValue)没有空拍")
                    } else {
                        ForEach(Array(gaps.enumerated()), id: \.offset) { _, gap in
                            let voice = flow.voices(hand).count > 1 ? " · 声部 \(gap.voice ?? 1)" : ""
                            Button(
                                "\(hand.rawValue) · 第 \(format(gap.beat-flow.start+1)) 拍起 · 空 \(format(gap.length)) 拍\(voice)"
                            ) {
                                flow.insertRest(gap)
                            }
                        }
                    }
                }
            }
        } label: {
            Text("添加休止")
        }
        .menuStyle(.borderlessButton).fixedSize().help("添加休止符、把音符改为休止，或选中已有休止符")
    }
    var stepMenu: some View {
        Menu {
            ForEach([0.5, 0.25, 1.0 / 3, 0.125, 1.0 / 6], id: \.self) { v in
                Button("\(v==1.0/3 ? "1/3":v==1.0/6 ? "1/6":format(v)) 拍") { flow.quantum = v }
            }
        } label: {
            Text("步长")
        }
        .menuStyle(.borderlessButton).fixedSize()
    }
    func silenceControls(_ r: RestMark) -> some View {
        VStack(spacing: 9) {
            HStack(spacing: 9) {
                Segment(titles: ["右手", "左手"], current: r.hand == .right ? 0 : 1) {
                    flow.editRest(hand: $0 == 0 ? .right : .left)
                }
                Spacer()
                let voices = flow.voices(r.hand)
                if voices.count > 1 {
                    Menu {
                        ForEach(voices, id: \.self) { v in
                            Button("声部 \(v)") { flow.editRest(voice: v) }
                        }
                    } label: {
                        Text("声部 \(r.voice ?? 1)")
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                }
                pedalMenu.menuStyle(.borderlessButton).fixedSize()
                Menu {
                    Button("无延长记号") { flow.setRestHold(nil) }
                    Button("延长记号在上") { flow.setRestHold(true) }
                    Button("延长记号在下") { flow.setRestHold(false) }
                } label: {
                    Text(r.fermata.map { $0 ? "延长 · 上" : "延长 · 下" } ?? "延长记号")
                }
                .menuStyle(.borderlessButton).fixedSize()
            }
            HStack(spacing: 11) {
                Adjuster(
                    label: "落点", value: format(r.beat - flow.start + 1),
                    canDown: r.beat - flow.quantum >= flow.notatedBounds.lowerBound - 0.00001,
                    canUp: r.beat + r.length + flow.quantum <= flow.notatedBounds.upperBound + 0.00001
                ) {
                    flow.editRest(beat: r.beat + Double($0) * flow.quantum)
                }
                FineLine(vertical: true).frame(height: 20)
                Adjuster(
                    label: "时值", value: format(r.length) + " 拍",
                    canDown: r.length > flow.quantum + 0.00001,
                    canUp: r.beat + r.length + flow.quantum <= flow.notatedBounds.upperBound + 0.00001
                ) {
                    flow.editRest(length: r.length + Double($0) * flow.quantum)
                }
                stepMenu
            }
        }
        .padding(11).background(Ink.bg, in: RoundedRectangle(cornerRadius: 12)).disabled(flow.listening)
    }
}

private struct PreviewReadout: View {
    @ObservedObject var m: Studio
    let bar: Int
    var body: some View {
        let events = m.currentScoreEvents(bar)
        VStack(spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: m.paused ? "pause.circle.fill" : "speaker.wave.2.fill").foregroundStyle(Ink.brand)
                let beat = m.progressBeat - Double((bar - 1) * m.lesson.meter)
                Text(String(format: "第 %.2f 拍", beat + 1)).font(numeral(13, .medium)).foregroundStyle(Ink.muted)
                Spacer()
                Text(m.paused ? "已暂停" : "试听中").font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.muted)
            }
            ForEach([Hand.right, .left], id: \.self) { hand in
                let notes = events.filter { $0.hand == hand }
                let names =
                    notes.compactMap { e -> StaffNote? in
                        if case .note(let n) = e { return n }
                        return nil
                    }
                    .distinctLabels.map(\.printedName)
                let label = names.isEmpty ? (notes.isEmpty ? "—" : "休止") : names.joined(separator: " · ")
                HStack(spacing: 10) {
                    Tag(text: hand.rawValue, color: Ink.hand(hand))
                    Text(label).font(numeral(15, .semibold)).foregroundStyle(Ink.hand(hand))
                    Spacer(minLength: 3)
                    if let r = notes.first?.rhythm {
                        Text(r.detail(denominator: m.lesson.denominator))
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.muted)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.77)
            }
        }
        .padding(14).background(Ink.bg, in: RoundedRectangle(cornerRadius: 12))
    }
}
