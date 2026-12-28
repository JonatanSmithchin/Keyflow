import SwiftUI

struct LibraryView: View {
    @ObservedObject var m: Studio
    @State private var remove: Lesson?
    @State private var query = ""
    private var list: [Lesson] {
        (m.imported + Lesson.library)
            .filter {
                query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
                    || $0.mutopia?.name.localizedCaseInsensitiveContains(query) == true
            }
    }
    var body: some View {
        if m.imported.count > 3 {
            TextField("搜索曲名", text: $query).textFieldStyle(.roundedBorder)
        }
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(list) { l in
                    let selected = l.id == m.lesson.id
                    HStack(spacing: 9) {
                        Button {
                            if let index = m.library.firstIndex(where: { $0.id == l.id }) { m.choose(index) }
                        } label: {
                            HStack(spacing: 13) {
                                Image(
                                    systemName: selected
                                        ? "checkmark.circle.fill" : l.isImport ? "doc.text" : "pianokeys"
                                )
                                .foregroundStyle(Ink.brand).font(.system(size: 18))
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(l.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                                        .truncationMode(.middle)
                                    Text(l.caption).font(.system(size: 12)).foregroundStyle(Ink.muted).lineLimit(1)
                                }
                                Spacer(minLength: 7)
                                let bpm = m.practiceSpeeds[l.id] ?? l.tempo
                                Tag(text: (l.noTempo || bpm != l.referenceTempo ? "练习 " : "") + "\(bpm) BPM")
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(Pressed())
                        if l.isImport {
                            Action("", "pencil", 4, small: true) {
                                m.intake.requestEdit(l, m)
                            }
                            .help("校对电子谱")
                        }
                        Menu {
                            Button("导出 MusicXML…") { m.exportScore(l) }
                            Button("导出 MIDI…") { m.exportScore(l, midi: true) }
                            if l.isImport {
                                Button("编辑电子谱") {
                                    m.intake.requestEdit(l, m)
                                }
                                if let credit = l.mutopia {
                                    Link("Mutopia 来源与许可 · \(credit.compactLicense)", destination: credit.page)
                                }
                                if let n = Czerny599.number(l.id) {
                                    Button("查看原书第 \(Czerny599.page(n)) 页") {
                                        m.readExercise(n)
                                    }
                                    .disabled(!m.canStudy)
                                } else if let file = m.sourceURL(l), FileManager.default.fileExists(atPath: file.path)
                                {
                                    if !Recognition.digital.contains(file.pathExtension.lowercased()) {
                                        Button("从原谱重新识别（另存副本）") {
                                            m.intake.requestEdit(l, m, rescan: true)
                                        }
                                    }
                                    Button("在访达显示原谱副本") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                                }
                                Divider()
                                Button("移到废纸篓", role: .destructive) { remove = l }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle").font(.system(size: 15))
                        }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("导出和管理")
                    }
                    .padding(.horizontal, 13).frame(height: 67)
                    .background(selected ? Ink.soft : Ink.bg, in: RoundedRectangle(cornerRadius: 12))
                }
                if list.isEmpty { Text("没有匹配的乐谱").foregroundStyle(Ink.muted).padding() }
            }
        }
        .frame(maxHeight: min(395, Double(max(1, list.count)) * 75))
        HStack {
            Action("导入乐谱", "square.and.arrow.down", 3) { m.panel = .importing }
            Action("图书", "books.vertical", 3) {
                m.panel = nil
                m.browseBooks()
            }
            .disabled(!m.canStudy)
            if m.intake.canBrowseMutopia {
                Action("Mutopia", "globe", 3) {
                    m.intake.browseMutopia()
                    m.panel = .importing
                }
                .help("在线搜索 Mutopia 曲谱")
            }
            Spacer()
            Text("\(m.imported.count) 份本机乐谱 · \(Lesson.library.count) 首内置练习").font(.system(size: 12))
                .foregroundStyle(Ink.muted)
        }
        .alert(
            "移除这份乐谱？", isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }),
            presenting: remove
        ) { l in
            Button("取消", role: .cancel) {}
            Button("移到废纸篓", role: .destructive) { m.removeScore(l) }
        } message: { l in
            if Czerny599.number(l.id) != nil {
                Text("将《\(l.title)》的本机副本和改谱移到废纸篓。图书原谱和练习记录都会保留。")
            } else {
                Text("将《\(l.title)》的电子谱和曲库内的副本移到废纸篓。外部原文件和已有练习记录都会保留。")
            }
        }
    }
}
