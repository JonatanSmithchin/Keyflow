import SwiftUI
import UniformTypeIdentifiers

struct ImportPreview: View {
    @ObservedObject var m: Studio
    @ObservedObject var flow: ImportModel
    @State private var receiving = false
    @State private var confirmNew = false
    @State private var symbolIndex: SymbolIndex?
    var body: some View {
        GeometryReader { geo in
            let wide = flow.phase == .edit
            let online = flow.phase == .mutopia
            let width = min(
                geo.size.width - 46,
                wide ? (flow.thumb == nil ? 835 : 1180) : flow.phase == .source ? 945 : online ? 865 : 700)
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Text(flow.title).font(.system(size: 22, weight: .bold))
                    if wide {
                        Tag(text: "\(flow.draft.bars) 小节 · \(flow.draftCount) 个音")
                        Tag(text: "\(flow.draft.meter)/\(flow.draft.denominator) 拍", color: Ink.green)
                        let restCount = flow.draft.restMarks.filter { $0.hidden != true }.count
                        let cues = flow.draft.ornamentCount
                        Button {
                            flow.stop(m)
                            symbolIndex = SymbolIndex(flow.draft)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "list.bullet").font(.system(size: 12, weight: .medium))
                                Text("记号索引").font(.system(size: 13, weight: .medium))
                                if restCount > 0 || cues > 0 {
                                    Text("\(restCount) 休止 · \(cues) 装饰")
                                        .font(numeral(12, .medium)).foregroundStyle(Ink.muted).lineLimit(1)
                                        .minimumScaleFactor(0.83)
                                }
                                Image(systemName: "chevron.down").font(.system(size: 10))
                            }
                            .foregroundStyle(Ink.brand).padding(.horizontal, 8).frame(height: 28)
                            .background(Ink.bg, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(Pressed()).help("按音名、小节、手别查找延音线、乐句线、倚音和踏板")
                        .popover(item: $symbolIndex) { index in
                            SymbolBrowser(index: index) { entry in
                                symbolIndex = nil
                                flow.locate(entry)
                            }
                        }
                    } else if online {
                        Tag(text: "在线曲库", color: Ink.green)
                    } else {
                        Tag(text: "本机识谱", color: Ink.green)
                    }
                    Spacer()
                    if online {
                        Action("本机文件", "folder", 3, small: true) { flow.clear(m) }
                    }
                    if let credit = wide ? flow.draft.mutopia : flow.onlineSource {
                        Link(destination: credit.page) {
                            Image(systemName: "arrow.up.right.square").foregroundStyle(Ink.brand)
                        }
                        .help(credit.attribution).accessibilityLabel("在 Mutopia 查看来源和许可")
                    }
                    if wide { Action("换文件", "arrow.triangle.2.circlepath", 4, small: true) { confirmNew = true } }
                    Action("", "xmark", 4, small: true) { m.panel = nil }.help("关闭 · 保留当前草稿")
                }
                switch flow.phase {
                case .choose: chooser
                case .mutopia:
                    MutopiaView(catalogue: flow.catalogue, m: m)
                        .frame(height: min(515, geo.size.height - 172))
                case .source: preparation.frame(height: min(465, geo.size.height - 217))
                case .reading: loading
                case .edit: EditScore(m: m, flow: flow, height: min(595, geo.size.height - 158))
                }
                if !flow.warning.isEmpty && !wide {
                    Label(flow.warning, systemImage: "exclamationmark.circle")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.coral).lineLimit(3)
                }
            }
            .padding(24).frame(width: width)
            .background(
                RoundedRectangle(cornerRadius: 21, style: .continuous).fill(.white)
                    .shadow(color: Ink.surface.opacity(0.15), radius: 30, y: 13)
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .alert("要换一份乐谱吗？", isPresented: $confirmNew) {
                Button("保留草稿", role: .cancel) {}
                Button("换乐谱", role: .destructive) {
                    let fromSearch = flow.onlineSource != nil
                    flow.clear(m)
                    if fromSearch { flow.browseMutopia() }
                }
            } message: {
                Text("尚未保存的校对将丢失，原文件保持不变。")
            }
            .alert(
                "要替换当前草稿吗？",
                isPresented: Binding(get: { flow.replacement != nil }, set: { if !$0 { flow.replacement = nil } }),
                presenting: flow.replacement
            ) { target in
                Button("继续当前草稿", role: .cancel) {}
                Button("放弃草稿并继续", role: .destructive) { flow.openEditor(target, m) }
            } message: { target in
                let action = target.rescan ? "重新识别" : "校对"
                Text("继续\(action)《\(target.lesson.title)》会丢失当前未保存的改动。要保留改动，请先保存草稿。")
            }
        }
    }
    private var chooser: some View {
        VStack(alignment: .leading, spacing: 18) {
            Button {
                flow.chooseFile(m)
            } label: {
                VStack(spacing: 12) {
                    Image(systemName: "music.note.list").font(.system(size: 33, weight: .medium))
                        .foregroundStyle(Ink.brand).frame(width: 64, height: 64)
                        .background(.white, in: RoundedRectangle(cornerRadius: 16))
                        .shadow(color: Ink.brand.opacity(0.1), radius: 8, y: 3)
                    Text("把乐谱拖到这里，或点选文件").font(.system(size: 18, weight: .semibold))
                    Text("PDF  ·  JPG  ·  PNG  ·  HEIC  ·  MusicXML  ·  MXL  ·  MIDI").foregroundStyle(Ink.muted)
                        .font(numeral(13, .medium))
                }
                .frame(maxWidth: .infinity).frame(height: 205)
                .background(Ink.soft.opacity(receiving ? 1 : 0.52), in: RoundedRectangle(cornerRadius: 15))
                .overlay(
                    RoundedRectangle(cornerRadius: 15)
                        .stroke(receiving ? Ink.brand : Ink.light, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
            }
            .buttonStyle(Pressed())
            .dropDestination(for: URL.self) { urls, _ in
                guard let file = urls.first, file.isFileURL else { return false }
                flow.load(file, m)
                return true
            } isTargeted: {
                receiving = $0
            }
            Explanation(icon: "doc.viewfinder", title: "印刷五线谱", message: "PDF 可以选页。拍照请保留两行谱表、谱号和小节线。手写谱与简谱照片暂不支持。")
            Explanation(
                icon: "music.quarternote.3", title: "已有电子谱",
                message: "优先选 MusicXML 或 MXL，能保留更多声部与时值信息。MIDI 的左右手可以在导入后调整。")
            FineLine()
            HStack {
                Action("搜索 Mutopia 曲谱", "globe", 3) { flow.browseMutopia() }
                if let example = Recognition.example {
                    Action("试识别内置 PDF", "doc.text.magnifyingglass", 0) { flow.load(example, m) }
                }
                Spacer()
                Action("选择乐谱", "folder", 1) { flow.chooseFile(m) }
            }
        }
    }
    private var preparation: some View {
        HStack(spacing: 21) {
            ImagePaper(flow: flow)
            VStack(alignment: .leading, spacing: 15) {
                Text(flow.onlineSource?.name ?? flow.source?.lastPathComponent ?? "文件")
                    .font(.system(size: 17, weight: .semibold)).lineLimit(2)
                    .truncationMode(.middle)
                if flow.isPDF {
                    Text("识别范围 · 共 \(flow.pages) 页").font(.system(size: 13)).foregroundStyle(Ink.muted)
                    if flow.pages > 1 {
                        Adjuster(
                            label: "从", value: "\(flow.options.first) 页", canDown: flow.options.first > 1,
                            canUp: flow.options.first < flow.pages
                        ) {
                            let x = flow.options.first + $0
                            flow.options.first = x
                            flow.options.last = cap(flow.options.last, x, min(flow.pages, x + 39))
                            flow.turnTo(x)
                        }
                        Adjuster(
                            label: "到", value: "\(flow.options.last) 页",
                            canDown: flow.options.last > flow.options.first,
                            canUp: flow.options.last < min(flow.options.first + 39, flow.pages)
                        ) {
                            flow.options.last += $0
                            flow.turnTo(flow.options.last)
                        }
                        if flow.pages > 40 { Text("每次最多识别 40 页。").font(.caption).foregroundStyle(Ink.muted) }
                    }
                } else {
                    SwitchControl(label: "自动校正倾斜", value: $flow.options.deskew)
                        .onChange(of: flow.options.deskew) { _, _ in flow.turnTo(flow.page) }
                    SwitchControl(label: "增强纸面明暗对比", value: $flow.options.enhance)
                }
                Action("顺时针旋转 90°", "rotate.right", 3, small: true) {
                    flow.options.turn = (flow.options.turn + 1) % 4
                    flow.turnTo(flow.page)
                }
                Text("识别后可对着原谱逐小节试听，点击音符或休止符，修正音高、时值和手别。").font(.system(size: 13)).lineSpacing(3)
                    .foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if !Recognition.bundled {
                    Text("此副本可以读部分带乐谱字体的 PDF。扫描件和照片需要完整版。").font(.caption).foregroundStyle(Ink.coral)
                }
                HStack {
                    if flow.onlineSource != nil {
                        Action("返回搜索", "chevron.left", 0) {
                            flow.clear(m)
                            flow.browseMutopia()
                        }
                    } else {
                        Action("换文件", "folder", 0) { flow.chooseFile(m) }
                    }
                    Spacer()
                    Action("识别 \(flow.options.last-flow.options.first+1) 页", "text.viewfinder", 1) { flow.read() }
                }
            }
            .frame(width: 285)
        }
    }
    private var loading: some View {
        HStack(spacing: 24) {
            if let thumb = flow.thumb {
                Image(nsImage: thumb).resizable().scaledToFit().frame(width: 143, height: 195)
                    .background(Ink.bg, in: RoundedRectangle(cornerRadius: 10))
            }
            VStack(alignment: .leading, spacing: 14) {
                Text(flow.onlineSource?.name ?? flow.source?.lastPathComponent ?? "电子谱")
                    .font(.system(size: 16, weight: .medium)).lineLimit(1)
                Text(flow.progress.phase).font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.brand)
                LevelBar(value: flow.progress.fraction)
                Text("正在本地处理。完成后请对照原谱检查双手分配与节奏。").font(.system(size: 13)).foregroundStyle(Ink.muted).lineSpacing(3)
                HStack {
                    Spacer()
                    Action("取消", "xmark", 0, small: true) { flow.cancel() }
                }
            }
        }
        .padding(.vertical, 15)
    }
}

struct Adjuster: View {
    let label: String
    let value: String
    var canDown = true
    var canUp = true
    let change: (Int) -> Void
    var body: some View {
        HStack(spacing: 5) {
            if !label.isEmpty {
                Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.muted)
                Spacer(minLength: 2)
            }
            Action("", "minus", 0, small: true) { change(-1) }.disabled(!canDown).help("减少")
            Text(value).font(numeral(14, .semibold)).foregroundStyle(Ink.text).frame(minWidth: 46).lineLimit(1)
                .minimumScaleFactor(0.79)
            Action("", "plus", 0, small: true) { change(1) }.disabled(!canUp).help("增加")
        }
    }
}
struct ImagePaper: View {
    @ObservedObject var flow: ImportModel
    @State private var pan = CGSize.zero
    @GestureState private var drag = CGSize.zero
    @State private var follow = true
    var current: (line: SourceLine, measure: SourceMeasure)? {
        guard flow.phase == .edit,
            let line = flow.draft.systems?.first(where: { $0.page == flow.page && $0.contains(flow.bar) }),
            let bar = line.measures.first(where: { $0.bar == flow.bar })
        else { return nil }
        return (line, bar)
    }
    func focus(_ img: NSImage, _ size: CGSize) {
        guard follow, let selection = current else { return }
        let scale = min(size.width / img.size.width, size.height / img.size.height)
        let w = img.size.width * scale
        let h = img.size.height * scale
        let box = selection.measure
        let line = selection.line
        let zoom = cap(
            min(
                size.width / (w * max(0.02, box.right - box.left + 0.04)),
                size.height / (h * max(0.02, line.bottom - line.top + 0.025))), 1, 6.5)
        flow.zoom = zoom
        pan = constrain(
            CGSize(
                width: (1 - box.left - box.right) * w * zoom / 2,
                height: (1 - line.top - line.bottom) * h * zoom / 2), size)
    }
    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Tag(text: "原谱", color: Ink.green)
                if flow.pages > 1 {
                    Action("", "chevron.left", 4, small: true) { flow.turnTo(flow.page - 1) }.disabled(flow.page <= 1)
                    Text("\(flow.page)/\(flow.pages)").font(numeral(13))
                    Action("", "chevron.right", 4, small: true) { flow.turnTo(flow.page + 1) }
                        .disabled(flow.page >= flow.pages)
                }
                Spacer()
                if current != nil {
                    Button {
                        follow.toggle()
                        if !follow {
                            flow.zoom = 1
                            pan = .zero
                        }
                    } label: {
                        Image(systemName: follow ? "scope" : "viewfinder")
                            .foregroundStyle(follow ? Ink.brand : Ink.muted)
                    }
                    .buttonStyle(.plain).help(follow ? "显示整页" : "定位当前小节")
                }
                Action("", "minus.magnifyingglass", 4, small: true) {
                    follow = false
                    flow.zoom = max(1, flow.zoom / 1.5)
                    if flow.zoom == 1 { pan = .zero }
                }
                .disabled(flow.zoom == 1)
                Text("\(Int((flow.zoom*100).rounded()))%").font(numeral(12, .medium)).foregroundStyle(Ink.muted)
                Action("", "plus.magnifyingglass", 4, small: true) {
                    follow = false
                    flow.zoom = min(7, flow.zoom * 1.5)
                }
                .disabled(flow.zoom >= 7)
            }
            .padding(.horizontal, 6)
            GeometryReader { geo in
                if let img = flow.thumb {
                    Image(nsImage: img).resizable().scaledToFit()
                        .overlay {
                            GeometryReader { scaled in
                                ZStack {
                                    Color.clear
                                    if let item = current {
                                        PaperSelection(
                                            flow: flow, review: flow.review, line: item.line, measure: item.measure)
                                    }
                                }
                                .contentShape(Rectangle())
                                .gesture(
                                    SpatialTapGesture(count: 2).exclusively(before: SpatialTapGesture())
                                        .onEnded { event in
                                            switch event {
                                            case .first:
                                                follow = false
                                                flow.zoom = flow.zoom > 1 ? 1 : 2.6
                                                pan = .zero
                                            case .second(let tap):
                                                guard scaled.size.width > 0, scaled.size.height > 0 else { return }
                                                flow.focusSource(
                                                    page: flow.page, x: tap.location.x / scaled.size.width,
                                                    y: tap.location.y / scaled.size.height)
                                            }
                                        })
                            }
                        }
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(flow.zoom)
                        .offset(
                            constrain(
                                CGSize(width: pan.width + drag.width, height: pan.height + drag.height), geo.size)
                        )
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture().updating($drag) { d, state, _ in state = d.translation }
                                .onEnded { d in
                                    follow = false
                                    pan = constrain(
                                        CGSize(
                                            width: pan.width + d.translation.width,
                                            height: pan.height + d.translation.height), geo.size)
                                }
                        )
                        .onAppear { focus(img, geo.size) }
                        .onChange(of: flow.bar) { _, bar in
                            if flow.draft.checkBars.contains(bar) || flow.draft.confirmedReviews?[bar] != nil {
                                follow = true
                            }
                            focus(img, geo.size)
                        }
                        .onChange(of: follow) { _, _ in focus(img, geo.size) }
                        .onChange(of: geo.size) { _, v in focus(img, v) }
                        .onChange(of: flow.page) { _, _ in
                            if current != nil {
                                focus(img, geo.size)
                            } else {
                                flow.zoom = 1
                                pan = .zero
                            }
                        }
                }
            }
            .clipped()
            Text(flow.phase == .edit ? "单击定位 · 双击缩放 · 拖动查看" : "双击放大或还原，拖动查看细节").font(.system(size: 11.5))
                .foregroundStyle(Ink.muted).padding(.bottom, 8)
        }
        .padding(5).background(Ink.bg, in: RoundedRectangle(cornerRadius: 14))

    }
    func constrain(_ pos: CGSize, _ size: CGSize) -> CGSize {
        let x = size.width * (flow.zoom - 1) / 2
        let y = size.height * (flow.zoom - 1) / 2
        return CGSize(width: cap(pos.width, -x, x), height: cap(pos.height, -y, y))
    }
}

private struct PaperSelection: View {
    @ObservedObject var flow: ImportModel
    @ObservedObject var review: Studio
    let line: SourceLine
    let measure: SourceMeasure
    var body: some View {
        let events = flow.listening ? review.currentScoreEvents(flow.bar) : flow.selection.map { [$0] } ?? []
        let beat = flow.listening ? review.progressBeat : flow.selection?.beat
        Canvas { ctx, size in
            let x = measure.left * size.width
            let y = line.staffTop * size.height
            let width = (measure.right - measure.left) * size.width
            let h = (line.staffBottom - line.staffTop) * size.height
            let color = flow.draft.checkBars.contains(flow.bar) ? Ink.ochre : Ink.brand
            let rect = CGRect(x: x, y: y - 2, width: width, height: h + 4)
            ctx.box(rect, color.opacity(0.055))
            ctx.stroke(Path(rect), with: .color(color.opacity(0.57)), lineWidth: 1 / flow.zoom)
            if let beat, !measure.slots.isEmpty {
                let cx =
                    (flow.listening
                        ? measure.cursor(beat - flow.start, end: Double(flow.draft.meter))
                        : measure.position(beat - flow.start)) * size.width
                let w = max(1.5, 6 / flow.zoom)
                ctx.box(.init(x: cx - w * 0.5, y: y - 2, width: w, height: h + 4), Ink.brand.opacity(0.13))
            }
            for event in events {
                guard let a = event.anchor, a.page == line.page else { continue }
                ctx.markSource(
                    a, width: size.width, height: size.height, left: 0, top: 0, color: Ink.hand(event.hand),
                    zoom: flow.zoom)
            }
        }
        .allowsHitTesting(false)
    }
}

extension GraphicsContext {
    mutating func markSource(
        _ a: SourceAnchor, width: Double, height: Double, left: Double, top: Double, color: Color, zoom: Double
    ) {
        let x = (a.x - left) * width
        let y = (a.y - top) * height
        let r = max(4.4 / zoom, min(a.span * width * 0.87, 21 / zoom))
        let ring = Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        fill(ring, with: .color(color.opacity(0.18)))
        stroke(ring, with: .color(color), lineWidth: 1.65 / zoom)
    }
}
