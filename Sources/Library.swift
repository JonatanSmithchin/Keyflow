import AppKit
import Foundation
import UniformTypeIdentifiers

/// Local library identities are stable across renames and changes in sort order.
/// File names used on disk are made from the ID, never from a score title.
@MainActor extension Studio {
    func sourceURL(_ l: Lesson) -> URL? {
        if Czerny599.number(l.id) != nil, l.originalName == Czerny599.filename {
            return booksDirectory?.appendingPathComponent(Czerny599.filename)
        }
        return localSourceURL(l)
    }
    /// Only a private copy under Sources may be created or moved to Trash.
    private func localSourceURL(_ l: Lesson) -> URL? {
        guard Czerny599.number(l.id) == nil else { return nil }
        guard let id = l.referenceID, UUID(uuidString: id) != nil, let name = l.originalName else { return nil }
        let ext = (name as NSString).pathExtension.lowercased()
        guard (Recognition.digital.union(Recognition.imageTypes).union(["pdf"])).contains(ext) else { return nil }
        return folder?.appendingPathComponent("Sources/\(id).\(ext)")
    }
    func storeScore(_ proposed: Lesson, source: URL?, keepPracticeView: Bool = false) throws {
        var l = proposed
        let title = l.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let id = l.referenceID, UUID(uuidString: id) != nil, !title.isEmpty else {
            throw ScoreFailure("请给乐谱起个名字。")
        }
        guard let folder else { throw ScoreFailure("目前无法写入曲库。可以先导出电子谱。") }
        guard l.sane else { throw ScoreFailure("电子谱缺少可用音符，请检查音高、位置和时值。") }
        l.title = String(title.prefix(140))
        l.caption = "\(l.bars) 小节 · \(l.meter)/\(l.denominator) 拍 · \(l.parts.count) 个音"
        if !l.checkBars.isEmpty { l.caption += " · \(l.checkBars.count) 处待核" }
        let existing = imported.firstIndex(where: { $0.id == id })
        var copied: URL?
        if let source, existing == nil {
            if l.originalName == nil
                || (l.originalName! as NSString).pathExtension.lowercased() != source.pathExtension.lowercased()
            {
                l.originalName = source.lastPathComponent
            }
            guard let target = localSourceURL(l) else { throw ScoreFailure("原文件格式无法保存。") }
            if !FileManager.default.fileExists(atPath: target.path) {
                let bytes = try Data(contentsOf: source, options: .mappedIfSafe)
                try bytes.write(to: target, options: [.atomic])
                copied = target
            }
        }
        do {
            let data = try JSONEncoder().encode(l)
            try data.write(to: folder.appendingPathComponent("Scores/\(id).json"), options: .atomic)
        } catch {
            if let copied { try? FileManager.default.removeItem(at: copied) }
            throw ScoreFailure("乐谱保存失败，请确认磁盘有足够空间。")
        }
        if live { finish(report: false) }
        let returnToPractice = existing != nil && page == .score && lesson.id == id
        let previousTempo = lesson.tempo
        if let existing {
            if imported[existing].tempo != l.tempo { practiceSpeeds[l.id] = nil }
            imported[existing] = l
        } else {
            imported.insert(l, at: 0)
        }
        invalidateScore()
        if returnToPractice {
            let top = manualTop
            if !allowedHands.contains(hands) {
                hands = allowedHands.first ?? .both
                restoreRange(nil, through: nil)
            } else {
                restoreRange(loopBar, through: throughBar)
            }
            if l.tempo != previousTempo { tempo = l.tempo }
            if style == .original && originalURL == nil { style = .staff }
            reset()
            manualTop = top
            persist()
            return
        }
        page = .score
        let index = library.firstIndex(where: { $0.id == l.id })!
        if !keepPracticeView {
            focus = false
            hands = l.validHands.first ?? .both
        }
        choose(index)
        if !keepPracticeView {
            style = originalURL == nil ? .staff : .original
            let dense = l.parts.count / max(1, l.bars) > 11
            if dense && measuresPerRow > 3 { measuresPerRow = 3 }
        }
        persist()
    }
    /// A playback preference must not reset the selected hand, range,
    /// practice history, editor draft or the user's current scroll position.
    func saveOrder(_ value: PlayOrder?, for id: String) throws {
        guard !playing, !live, id == lesson.id, let folder,
            let index = imported.firstIndex(where: { $0.id == id })
        else {
            throw ScoreFailure("请先停止练习，打开要修改的本机乐谱。")
        }
        var saved = imported[index]
        saved.playOrder = try value?.checked(for: saved)
        guard saved.sane else { throw ScoreFailure("无法应用顺序，请先核对这份乐谱。") }
        let url = folder.appendingPathComponent("Scores/\(id).json")
        try JSONEncoder().encode(saved).write(to: url, options: .atomic)
        imported[index] = saved
    }
    func removeScore(_ l: Lesson) {
        guard l.isImport, let id = l.referenceID, UUID(uuidString: id) != nil, let folder else { return }
        let record = folder.appendingPathComponent("Scores/\(id).json")
        let keep = lesson.id
        let fm = FileManager.default
        do {
            if fm.fileExists(atPath: record.path) { try fm.trashItem(at: record, resultingItemURL: nil) }
        } catch {
            show("无法把电子谱移到废纸篓。")
            return
        }
        if let original = localSourceURL(l), fm.fileExists(atPath: original.path) {
            do { try fm.trashItem(at: original, resultingItemURL: nil) } catch { show("原文件的本机副本仍在曲库目录。") }
        }
        if intake.phase == .edit && intake.draft.id == id { intake.clear(self) }
        imported.removeAll { $0.id == id }
        practiceSpeeds[id] = nil
        if keep == l.id {
            choose(0)
            panel = .lessons
        } else {
            lessonIndex = library.firstIndex(where: { $0.id == keep }) ?? 0
        }
        persist()
    }
    func exportScore(_ score: Lesson, midi: Bool = false) {
        var l = score
        if !(panel == .importing && intake.phase == .edit) {
            l.tempo = practiceSpeeds[l.id] ?? l.tempo
        }
        saveDocument(midi ? MIDIFile.score(l) : ScoreCodec.write(l), title: l.title, ext: midi ? "mid" : "musicxml")
    }
    func exportTake(_ a: Attempt) {
        saveDocument(MIDIFile.performance(a), title: a.name + " · 我的演奏", ext: "mid")
    }
    private func saveDocument(_ data: Data, title: String, ext: String) {
        let sheet = NSSavePanel()
        sheet.nameFieldStringValue =
            String(title.prefix(120)).replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-") + "." + ext
        if let format = UTType(filenameExtension: ext) { sheet.allowedContentTypes = [format] }
        sheet.prompt = "导出"
        sheet.canCreateDirectories = true
        guard sheet.runModal() == .OK, let url = sheet.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            show("已导出 \(url.lastPathComponent)")
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }
}
