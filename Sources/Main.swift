import AppKit
import SwiftUI

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    let studio = Studio()
    private var practiceWindow: PracticeWindow!
    var monitor: Any?
    var wheelDelta = 0.0
    var wheelTime = 0.0
    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--preview"), i + 1 < args.count {
            renderPreviews(directory: args[i + 1])
            NSApplication.shared.terminate(nil)
            return
        }
        setupMenu()
        studio.startSession()
        if args.contains("--harmony") { studio.studyHarmony() }
        if args.contains("--books") { studio.browseBooks() }
        let readingCount =
            args.firstIndex(of: "--reading-rows")
            .flatMap { i in
                i + 1 < args.count ? Int(args[i + 1]) : nil
            } ?? (args.contains("--three-rows") ? 3 : nil)
        if let readingCount, studio.page == .score {
            if !studio.style.usesScoreRows {
                studio.style = studio.originalURL == nil ? .staff : .original
            }
            studio.selectReadingRows(readingCount)
            studio.focus = true
        }
        practiceWindow = PracticeWindow(studio: studio)
        let window = practiceWindow.window
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if args.contains("--full-screen") {
            DispatchQueue.main.async {
                if window.isVisible && !window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
            }
        }
        // An explicit file opens in the normal, unsaved proofreading flow.
        if let i = args.firstIndex(of: "--review"), i + 1 < args.count {
            let file = URL(fileURLWithPath: args[i + 1])
            studio.panel = .importing
            studio.intake.load(file, studio)
            if studio.intake.phase == .source { studio.intake.read() }
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .scrollWheel]) { [weak self] e in
            guard let self else { return e }
            return self.handle(e)
        }
    }
    func handle(_ e: NSEvent) -> NSEvent? {
        let window = practiceWindow.window
        guard e.window === window else { return e }
        if e.type == .scrollWheel && studio.page == .score && studio.style.usesScoreRows && studio.panel == nil
            && !studio.inStudy
        {
            if !e.momentumPhase.isEmpty { return nil }
            if e.timestamp - wheelTime > 0.23 { wheelDelta = 0 }
            wheelDelta += e.scrollingDeltaY
            wheelTime = e.timestamp
            if !e.hasPreciseScrollingDeltas || abs(wheelDelta) > 42 {
                if wheelDelta != 0 { studio.turnRows(wheelDelta < 0 ? 1 : -1) }
                wheelDelta = 0
            }
            return nil
        }
        if studio.harmonyActive, e.type == .keyUp, let pitch = macKeys[e.keyCode] {
            studio.releaseHarmonyKey(pitch, from: .keyboard)
            return nil
        }
        if !studio.mic.armed, e.type == .keyUp, let p = macKeys[e.keyCode],
            studio.freeLocalKeys.contains(p) || (studio.held.contains(p) && !studio.playedOnMIDI.contains(p))
        {
            studio.keyUp(p)
            return nil
        }
        if e.type == .keyDown, studio.panel == .importing, studio.intake.phase == .edit,
            !studio.intake.listening, !(window.firstResponder is NSTextView)
        {
            let flags = e.modifierFlags.intersection([.command, .control, .option, .shift])
            if flags == .command && e.keyCode == 6 {
                if !e.isARepeat { studio.intake.undo() }
                return nil
            }
            if flags.isEmpty && [51, 117].contains(e.keyCode) {
                if !e.isARepeat {
                    if studio.intake.restSelection != nil {
                        studio.intake.removeRest()
                    } else {
                        studio.intake.remove()
                    }
                }
                return nil
            }
        }
        guard e.type == .keyDown, e.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return e
        }
        if e.keyCode == 53 {
            if studio.panel == .importing && studio.intake.listening {
                studio.intake.stop(studio)
            } else if studio.panel != nil {
                studio.panel = nil
            } else if studio.harmonyReading {
                studio.harmonyReading = false
            } else if studio.bookPage != nil {
                studio.bookPage = nil
            } else if studio.inStudy {
                studio.leaveStudy()
            } else if studio.mic.armed {
                studio.endListening()
            } else if studio.playing {
                studio.stopReplay()
            } else if studio.live {
                studio.finish()
            } else if studio.practiceArmed {
                studio.cancelPractice()
            } else {
                studio.focus = false
            }
            return nil
        }
        if studio.harmonyReading || studio.browsingBooks { return e }
        if studio.harmonyActive {
            if e.keyCode == 49 {
                if !e.isARepeat { studio.harmonyPlayer.togglePause() }
                return nil
            }
            if let pitch = macKeys[e.keyCode] {
                if !e.isARepeat { studio.playHarmonyKey(pitch, from: .keyboard) }
                return nil
            }
            return e
        }
        if studio.panel == .importing && studio.intake.listening && !(window.firstResponder is NSTextView) {
            let replay = studio.intake.review
            if e.keyCode == 49 {
                if !e.isARepeat { replay.togglePause() }
                return nil
            }
            if [123, 124].contains(e.keyCode) {
                replay.skipPlayback(e.keyCode == 123 ? -1 : 1)
                return nil
            }
        }
        guard studio.panel == nil, studio.page != .history else { return e }
        if studio.playing && [123, 124].contains(e.keyCode) {
            studio.skipPlayback(e.keyCode == 123 ? -1 : 1)
            return nil
        }
        if studio.page == .score && studio.style.usesScoreRows {
            if [125, 121].contains(e.keyCode) {
                studio.turnRows(1)
                return nil
            }
            if [126, 116].contains(e.keyCode) {
                studio.turnRows(-1)
                return nil
            }
        }
        if e.keyCode == 49 {
            if !e.isARepeat {
                if !studio.mic.armed && !studio.practiceArmed && studio.mode == .ready && studio.page == .score {
                    studio.replay(demo: true)
                } else {
                    studio.primary()
                }
            }
            return nil
        }
        if let p = macKeys[e.keyCode] {
            if !e.isARepeat { studio.keyDown(p) }
            return nil
        }
        return e
    }
    func setupMenu() {
        let main = NSMenu()
        let top = NSMenuItem()
        main.addItem(top)
        let menu = NSMenu()
        top.submenu = menu
        menu.addItem(
            withTitle: "关于键间", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "隐藏键间", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        menu.addItem(withTitle: "退出键间", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = NSMenuItem()
        main.addItem(file)
        let fm = NSMenu(title: "乐谱")
        file.submenu = fm
        fm.addItem(withTitle: "导入乐谱…", action: #selector(importPage), keyEquivalent: "o").target = self
        fm.addItem(withTitle: "导出当前 MusicXML…", action: #selector(sendXML), keyEquivalent: "e").target = self
        fm.addItem(withTitle: "导出当前 MIDI…", action: #selector(sendMIDI), keyEquivalent: "").target = self
        fm.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = NSMenuItem()
        main.addItem(edit)
        let em = NSMenu(title: "编辑")
        edit.submenu = em
        for (title, command, key) in [
            ("撤销", "undo:", "z"), ("剪切", "cut:", "x"), ("复制", "copy:", "c"), ("粘贴", "paste:", "v"),
            ("全选", "selectAll:", "a"),
        ] {
            em.addItem(withTitle: title, action: Selector(command), keyEquivalent: key)
        }
        let win = NSMenuItem()
        main.addItem(win)
        let wm = NSMenu(title: "窗口")
        win.submenu = wm
        wm.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        wm.addItem(withTitle: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        let help = NSMenuItem()
        main.addItem(help)
        let mm = NSMenu(title: "帮助")
        help.submenu = mm
        mm.addItem(withTitle: "试弹指南", action: #selector(openHelp), keyEquivalent: "?").target = self
        mm.addItem(withTitle: "完整练习指南", action: #selector(guideDocument), keyEquivalent: "").target = self
        mm.addItem(withTitle: "识谱工具与许可", action: #selector(licenseDocument), keyEquivalent: "").target = self
        NSApp.mainMenu = main
    }
    var exporting: Lesson {
        studio.panel == .importing && studio.intake.phase == .edit ? studio.intake.draft : studio.lesson
    }
    @objc func sendXML() { studio.exportScore(exporting) }
    @objc func sendMIDI() { studio.exportScore(exporting, midi: true) }
    @objc func importPage() {
        studio.navigate(.score)
        studio.open(.importing)
    }
    @objc func openHelp() { studio.open(.help) }
    @objc func guideDocument() { showDocument("练习指南") }
    @objc func licenseDocument() { showDocument("ThirdParty/README") }
    func showDocument(_ item: String) {
        guard let path = Bundle.main.resourceURL?.appendingPathComponent(item + ".md"),
            FileManager.default.fileExists(atPath: path.path)
        else { return }
        NSWorkspace.shared.open(
            [path], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
            configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ n: Notification) {
        studio.shutdown()
        if let monitor { NSEvent.removeMonitor(monitor) }
    }
    func renderPreviews(directory: String) {
        studio.audio.disabled = true
        let path = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        func shot(_ name: String, _ w: Double = 1260, _ h: Double = 810) {
            let view = Room(m: studio).frame(width: w, height: h)
            let box = NSRect(x: 0, y: 0, width: w, height: h)
            let preview = NSWindow(contentRect: box, styleMask: [.borderless], backing: .buffered, defer: false)
            preview.appearance = NSAppearance(named: .aqua)
            let host = NSHostingView(rootView: view)
            preview.contentView = host
            host.frame = box
            host.layoutSubtreeIfNeeded()
            if CommandLine.arguments.contains("--harmony") || CommandLine.arguments.contains("--books") {
                RunLoop.current.run(until: Date().addingTimeInterval(0.12))
                host.layoutSubtreeIfNeeded()
            }
            host.displayIfNeeded()
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: box) else { return }
            host.cacheDisplay(in: box, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else {
                print("Failed: \(name)")
                return
            }
            preview.contentView = nil
            try? png.write(to: path.appendingPathComponent(name + ".png"))
            print("Rendered \(name)")
        }
        // Optional local PDF for visual acceptance checks. No library
        // writes, microphone permission or hardware playback in this mode.
        let args = CommandLine.arguments
        if args.contains("--books") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            studio.startSession(dataAt: root, hardware: false)
            defer {
                studio.folder = nil
                try? FileManager.default.removeItem(at: root)
            }
            studio.browseBooks()
            shot("books", 1290, 777)
            shot("booksSmall", 950, 650)
            studio.bookSelection = .orem
            shot("chapters", 950, 650)
            studio.bookSelection = .czerny
            studio.bookPage = Czerny599.page(1)
            shot("czernyReader", 950, 650)
            studio.bookPage = nil
            for n in [1, 2, 17, 35, 36, 59, 84, 100] {
                studio.practiceExercise(n)
                guard Czerny599.number(studio.lesson.id) == n else { continue }
                studio.focus = false
                studio.style = .original
                shot("czerny\(n)", 1290, 777)
                if n == 59 {
                    studio.focus = true
                    studio.selectReadingRows(5)
                    shot("czernyReading", 950, 650)
                    studio.focus = false
                }
                if n == 100 {
                    studio.style = .roll
                    shot("czernyRoll", 950, 650)
                    studio.panel = .lessons
                    shot("czernyLibrary", 950, 650)
                    studio.panel = nil
                }
                studio.style = .staff
                shot("staff\(n)", 950, 650)
            }
            return
        }
        if let i = args.firstIndex(of: "--source-score"), i + 1 < args.count {
            let file = URL(fileURLWithPath: args[i + 1])
            guard let count = try? Recognition.inspect(file), count > 0, count <= 40,
                var sample = try? VectorDecoder.read(file, first: 1, last: count)
            else {
                print("Unsupported visual check input")
                return
            }
            ScoreAudit.run(&sample)
            studio.navigate(.score)
            sample.referenceID = UUID().uuidString
            sample.originalName = file.lastPathComponent
            studio.imported = [sample]
            studio.choose(Lesson.library.count)
            // Exercise the actual PDF viewport without storing a library entry.
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            studio.folder = root
            defer {
                studio.folder = nil
                try? FileManager.default.removeItem(at: root)
            }
            if let url = studio.sourceURL(sample) {
                try? FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? FileManager.default.createSymbolicLink(at: url, withDestinationURL: file)
                studio.style = .original
                studio.originalRows = 2
                shot("twoRows", 1290, 777)
                studio.focus = true
                studio.selectReadingRows(3)
                shot("threeRows", 1290, 777)
                shot("threeRowsSmall", 950, 650)
                if args.contains("--reading") {
                    for count in 4...5 {
                        studio.selectReadingRows(count)
                        shot("reading\(count)", 1290, 777)
                        shot("reading\(count)Small", 950, 650)
                        studio.enlargeCurrentRow = true
                        shot("reading\(count)Large", 1290, 777)
                        studio.enlargeCurrentRow = false
                    }
                    studio.turnRows(3)
                    shot("readingCrossPage", 1290, 777)
                    studio.turnRows(1000)
                    shot("readingEnd", 1290, 777)
                    studio.manualTop = nil
                    if (sample.systems?.count ?? 0) >= 4 {
                        studio.toggleRowDemo(3)
                        if studio.playing {
                            studio.togglePause()
                            shot("rowPlaying", 950, 650)
                            studio.stopReplay()
                        }
                    }
                    studio.replay(demo: true)
                    studio.togglePause()
                    studio.enlargeCurrentRow = true
                    shot("readingPlayback", 950, 650)
                    studio.stopReplay()
                    studio.enlargeCurrentRow = false
                    studio.measuresPerRow = 3
                    for style in [ScoreStyle.staff, .number] {
                        studio.style = style
                        studio.labels = true
                        let prefix = style == .staff ? "staff" : "number"
                        for count in 4...5 {
                            studio.selectReadingRows(count)
                            shot("\(prefix)\(count)", 1290, 777)
                            shot("\(prefix)\(count)Small", 950, 650)
                        }
                        studio.enlargeCurrentRow = true
                        shot("\(prefix)LargeSmall", 950, 650)
                        studio.enlargeCurrentRow = false
                    }
                    studio.focus = false
                    studio.style = .original
                    shot("readingTools", 950, 650)
                    return
                }
                studio.focus = false
                studio.style = .staff
            }
            studio.panel = .importing
            let flow = studio.intake
            flow.load(file, studio)
            flow.startEdit(sample)
            for bar in args.dropFirst(i + 2).compactMap({ Int($0) }) where (1...sample.bars).contains(bar) {
                flow.jump(bar)
                shot("bar-\(bar)", 1260, 810)
                if let index = flow.indices.dropFirst(2).first { flow.select(sample.parts[index]) }
                shot("compact-\(bar)", 950, 650)
                flow.listen(studio)
                flow.review.seek(to: flow.review.until * 0.37)
                flow.review.togglePause()
                shot("scrub-\(bar)", 1260, 810)
                flow.stop(studio)
            }
            return
        }
        if args.contains("--harmony") {
            studio.navigate(.score)
            studio.studyHarmony()
            shot("first", 950, 650)
            shot("lesson")
            studio.harmonyReading = true
            shot("beginnerBook", 950, 650)
            studio.harmonyUnit = HarmonyUnit.allCases.last!
            shot("advancedBook")
            studio.harmonyReading = false
            studio.harmonyHardFirst = true
            shot("cadence", 950, 650)
            studio.harmonyHardFirst = false
            studio.harmonyUnit = HarmonyUnit.allCases[1]
            shot("scale", 950, 650)
            if let triad = HarmonyBook.orem.lessons.first(where: { $0.chapter == 8 }) {
                studio.harmonyUnit = triad
                shot("triad", 950, 650)
            }
            let longest = HarmonyUnit.allCases.max { $0.principle.count < $1.principle.count }
            studio.harmonyUnit = longest ?? .first
            shot("dense", 950, 650)
            studio.harmonyReview = true
            shot("review", 950, 650)
            studio.leaveHarmony()
            return
        }
        shot("pulse")
        shot("small", 950, 650)
        studio.replay()
        studio.seek(to: studio.until * 0.46)
        shot("pulseSeek", 950, 650)
        studio.stopReplay()
        studio.panel = .rhythm
        shot("rhythm")
        studio.grid = Grid(beats: 2, pattern: .triplet, compound: true)
        shot("compound", 950, 650)
        studio.grid = Grid()
        studio.panel = .device
        shot("device")
        let regularOutput = studio.output
        studio.output = OutputDevice(name: "外接耳机", wireless: false, id: 1, terminal: 770)
        studio.routePaused = true
        shot("devicePaused", 950, 650)
        studio.routePaused = false
        studio.output = regularOutput
        studio.panel = .microphone
        shot("mic", 950, 650)
        studio.mic = ListeningState(
            phase: .ready, device: "Mac 内建麦克风", level: -25, lastKey: 60, currentKey: 60, count: 3)
        shot("micInput", 950, 650)
        studio.mic = ListeningState()
        studio.panel = .settings
        shot("settings", 950, 650)
        studio.panel = nil
        studio.navigate(.score)
        shot("score")
        shot("scoreSmall", 950, 650)
        studio.replay(demo: true)
        studio.seek(to: studio.until * 0.395)
        shot("seek")
        studio.dragPlayback(to: studio.until * 0.623)
        shot("seekDrag", 950, 650)
        studio.finishPlaybackDrag()
        studio.togglePause()
        shot("seekPause", 950, 650)
        studio.stopReplay()
        studio.panel = .microphone
        studio.mic = ListeningState(
            phase: .ready, device: "内建麦克风 · 界面演示", level: -19, lastKey: 60, currentKey: 60, count: 3)
        shot("micScore", 950, 650)
        studio.practiceWithMicrophone(hand: .right)
        shot("micArmed", 950, 650)
        studio.mic = ListeningState()
        studio.changeHands(.both)
        studio.panel = .help
        shot("micHelp", 950, 650)
        studio.panel = nil
        studio.largeScore = true
        shot("expanded")
        studio.largeScore = false
        studio.style = .number
        shot("number")
        studio.style = .roll
        shot("roll")
        studio.style = .staff
        studio.changeHands(.left)
        studio.playOther = true
        shot("left")
        studio.changeHands(.both)
        studio.panel = .importing
        shot("import")
        if let file = Recognition.example {
            studio.intake.load(file, studio)
            shot("source")
            let fixture = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("tests/Fixtures/duet-pdf.mxl")
            if var sample = try? ScoreCodec.readFile(fixture) {
                sample.title = "五指阶梯"
                studio.intake.startEdit(sample)
                studio.intake.jump(2)
                shot("reviewScore")
                shot("reviewSmall", 950, 650)
                if studio.intake.selected != nil {
                    studio.intake.recordingPitch = true
                    studio.intake.insert()
                    shot("reviewChordSmall", 950, 650)
                    studio.intake.undo()
                    studio.intake.recordingPitch = false
                }
                studio.intake.listen(studio)
                studio.intake.review.seek(to: studio.intake.review.until * 0.59)
                shot("reviewSeek", 950, 650)
                studio.intake.stop(studio)
                studio.imported = [sample]
                studio.choose(Lesson.library.count)
                shot("imported")
                studio.panel = .lessons
                shot("library")
                studio.panel = nil
                let chords = fixture.deletingLastPathComponent().appendingPathComponent("chords-png.mxl")
                if let c = try? ScoreCodec.readFile(chords) {
                    studio.imported = [c]
                    studio.choose(Lesson.library.count)
                    shot("chords")
                }
            }
        }
        studio.panel = nil
        studio.navigate(.score)
        studio.choose(0)
        studio.hands = .both
        studio.continuous = true
        studio.armPractice()
        shot("armed", 950, 650)
        let onset = studio.now
        for (p, t) in [
            (48, 0.0), (60, 0.029), (62, 0.71), (52, 1.42), (64, 1.502), (65, 2.14),
            (67, 2.92), (65, 3.57), (52, 4.30), (64, 4.323), (63, 4.94),
        ] {
            studio.keyDown(p, at: onset + t, velocity: 73, channel: 1)
            studio.keyUp(p, at: onset + t + 0.48)
        }
        shot("following")
        studio.finish()
        shot("freeAfterPractice", 950, 650)
        for (index, step) in studio.steps.dropFirst(16).prefix(6).enumerated() {
            let t = onset + 10 + Double(index) * 0.5
            for key in step.keys { studio.keyDown(key.pitch, at: t) }
            for key in step.keys { studio.keyUp(key.pitch, at: t + 0.2) }
        }
        shot("freeFollowing", 950, 650)
        studio.focus = true
        studio.selectReadingRows(3)
        shot("threeStaffRows", 950, 650)
        studio.focus = false
        studio.open(.report)
        shot("duetReport")
        shot("duetReportSmall", 950, 650)
        studio.panel = nil
        studio.reset()
        studio.changeHands(.left)
        shot("leftSmall", 950, 650)
        studio.navigate(.pulse)
        studio.mode = .review
        studio.panel = .report
        studio.elapsed = 6
        shot("report")
        studio.panel = nil
        studio.navigate(.history)
        shot("history")
    }
}
@main enum Main {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = Delegate()
        app.setActivationPolicy(CommandLine.arguments.contains("--preview") ? .prohibited : .regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
