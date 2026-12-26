import SwiftUI

extension MutopiaCredit {
    var compactLicense: String {
        if license == "Public Domain" { return "公有领域" }
        if license.isEmpty { return "许可见原站" }
        return license.replacingOccurrences(of: "Creative Commons Attribution-ShareAlike", with: "CC BY-SA")
            .replacingOccurrences(of: "Creative Commons Attribution", with: "CC BY")
    }
}

struct MutopiaView: View {
    @ObservedObject var catalogue: MutopiaBrowser
    @ObservedObject var m: Studio
    @FocusState private var focused: Bool

    private var busy: Bool { catalogue.activity != nil }
    private var emptyQuery: Bool { catalogue.query.keywords.allSatisfy(\.isWhitespace) }
    private var imported: Set<Int> { Set(m.imported.compactMap { $0.mutopia?.id }) }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 15) {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted)
                    TextField("曲名、作曲家或作品号", text: $catalogue.query.keywords)
                        .textFieldStyle(.plain).font(.system(size: 15))
                        .focused($focused).onSubmit { catalogue.search() }
                    if !emptyQuery {
                        Button {
                            catalogue.query.keywords = ""
                            focused = true
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Ink.muted)
                        }
                        .buttonStyle(.plain).accessibilityLabel("清空关键词")
                    }
                }
                .padding(.horizontal, 13).frame(height: 40)
                .background(Ink.bg, in: RoundedRectangle(cornerRadius: 11))
                .overlay(RoundedRectangle(cornerRadius: 11).stroke(focused ? Ink.light : .clear))
                Toggle(
                    "含钢琴",
                    isOn: Binding(
                        get: { catalogue.query.piano },
                        set: { value in
                            let searched = !catalogue.pages.isEmpty
                            catalogue.query.piano = value
                            if searched { catalogue.search() }
                        })
                )
                .toggleStyle(.checkbox).fixedSize().help("包含钢琴独奏、伴奏及合奏")
                Action(emptyQuery ? "浏览" : "搜索", "magnifyingglass", 1) { catalogue.search() }
            }
            .disabled(busy)
            if let page = catalogue.pages.last {
                if page.pieces.isEmpty {
                    let extra = catalogue.query.piano ? "，也可以取消「含钢琴」" : ""
                    placeholder("magnifyingglass", "没有找到匹配的曲谱", "试试原文曲名、作曲家姓氏或作品号\(extra)。")
                } else {
                    results(page).disabled(busy)
                }
            } else if busy {
                placeholder("globe", "正在查询 Mutopia", "只向官网发送搜索条件，乐谱将在本机识别。")
            } else if !catalogue.problem.isEmpty {
                placeholder("exclamationmark.circle", "未能完成搜索", catalogue.problem)
            } else {
                VStack(spacing: 19) {
                    Image(systemName: "music.note.list").font(.system(size: 34, weight: .medium))
                        .foregroundStyle(Ink.brand)
                    Text("从 Mutopia 查找乐谱").font(.system(size: 19, weight: .semibold))
                    Text("输入原文曲名、作曲家或作品号，也可以试试「肖邦夜曲」和「致爱丽丝」。")
                        .font(.system(size: 14)).foregroundStyle(Ink.muted)
                    HStack(spacing: 9) {
                        ForEach(["巴赫", "莫扎特", "贝多芬", "肖邦", "车尔尼", "BWV 846"], id: \.self) { keyword in
                            Action(keyword, "", 0, small: true) {
                                catalogue.query.keywords = keyword
                                catalogue.search()
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Ink.soft.opacity(0.55), in: RoundedRectangle(cornerRadius: 15))
            }
            footer
        }
        .onAppear { focused = true }
    }

    private func placeholder(_ icon: String, _ title: String, _ message: String) -> some View {
        VStack(spacing: 13) {
            Image(systemName: icon).font(.system(size: 28)).foregroundStyle(Ink.brand)
            Text(title).font(.system(size: 17, weight: .semibold))
            Text(message).font(.system(size: 13)).foregroundStyle(Ink.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Ink.bg, in: RoundedRectangle(cornerRadius: 14))
    }

    private func results(_ page: Mutopia.Page) -> some View {
        let known = imported
        return VStack(spacing: 9) {
            HStack {
                Text("第 \(catalogue.pages.count) 页 · 本页 \(page.pieces.count) 份")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.muted)
                let term = catalogue.query.term
                if !term.isEmpty && term != catalogue.query.keywords {
                    Text("检索词 · \(term)").font(.system(size: 12)).foregroundStyle(Ink.muted)
                        .lineLimit(1).help(term)
                }
                Spacer()
                Action("上一页", "chevron.left", 4, small: true) { catalogue.previous() }
                    .disabled(catalogue.pages.count <= 1)
                Action("下一页", "chevron.right", 4, small: true) { catalogue.search(next: true) }
                    .disabled(page.next == nil)
            }
            ScrollView {
                LazyVStack(spacing: 7) {
                    ForEach(page.pieces) { piece in
                        row(piece, saved: known.contains(piece.id))
                    }
                }
            }
            .id(catalogue.pages.count)
        }
    }

    private func row(_ piece: Mutopia.Piece, saved: Bool) -> some View {
        let credit = piece.credit
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(credit.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        .help(credit.name)
                    if !credit.opus.isEmpty {
                        Text(credit.opus).font(numeral(12, .medium)).foregroundStyle(Ink.brand).lineLimit(1)
                    }
                    if saved { Tag(text: "已入库", color: Ink.green).help("再次导入会另存一份，原有校对将保留。") }
                }
                HStack(spacing: 9) {
                    Text([credit.composer, credit.instruments].filter { !$0.isEmpty }.joined(separator: " · "))
                        .lineLimit(1).help(credit.attribution)
                    Text(credit.compactLicense).foregroundStyle(Ink.green).lineLimit(1).help(credit.license)
                }
                .font(.system(size: 12)).foregroundStyle(Ink.muted)
            }
            Spacer(minLength: 2)
            if piece.midi != nil {
                Action("MIDI", "arrow.down", 3, small: true) { m.intake.importMutopia(piece, .midi, m) }
                    .help("下载 MIDI 并试听校对").accessibilityLabel("导入 \(credit.title) 的 MIDI")
            }
            if piece.pdf != nil {
                Action("PDF", "arrow.down", 0, small: true) { m.intake.importMutopia(piece, .pdf, m) }
                    .help("下载 PDF 并选页识谱").accessibilityLabel("导入 \(credit.title) 的 PDF")
            }
            if piece.pdf == nil && piece.midi == nil {
                Text("请到原站查看文件").font(.caption).foregroundStyle(Ink.muted)
            }
            Link(destination: credit.page) {
                Image(systemName: "arrow.up.right.square").foregroundStyle(Ink.brand).frame(width: 26, height: 32)
            }
            .help("打开曲目详情和许可").accessibilityLabel("在 Mutopia 查看 \(credit.title) 的详情和许可")
        }
        .padding(.horizontal, 14).frame(height: 68)
        .background(Ink.bg, in: RoundedRectangle(cornerRadius: 12))
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let activity = catalogue.activity {
                ProgressView().controlSize(.small)
                Text(activity).foregroundStyle(Ink.brand).lineLimit(1)
                Spacer()
                Action("取消", "xmark", 0, small: true) { catalogue.cancel() }
            } else {
                if !catalogue.problem.isEmpty && !catalogue.pages.isEmpty {
                    Label(catalogue.problem, systemImage: "exclamationmark.circle").foregroundStyle(Ink.coral)
                        .lineLimit(2)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("MIDI 可直接试听校对，PDF 可选页识谱。")
                        Text("仅向 Mutopia 发送搜索条件和所选文件请求。分享前请查看曲目许可。")
                    }
                }
                Spacer()
                Link("Mutopia 官网 ↗", destination: Mutopia.site).foregroundStyle(Ink.brand)
            }
        }
        .font(.system(size: 12)).foregroundStyle(Ink.muted).frame(height: 36)
    }
}
