import AppKit
import SwiftUI

/// Only send events to private, invisible test windows. The system mouse,
/// keyboard, microphone, MIDI endpoints, sound device and user library are unused.
@main enum TransportUITests {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.finishLaunching()
        let m = Studio()
        m.audio.disabled = true
        m.navigate(.score)
        m.replay(demo: true)
        m.togglePause()
        let rect = NSRect(x: 0, y: 0, width: 600, height: 48)
        let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        window.isMovableByWindowBackground = true
        let host = NSHostingView(rootView: SeekTrack(m: m).frame(width: 600, height: 48))
        window.contentView = host
        host.frame = rect
        func sync() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.015))
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
        }
        sync()
        var i = 0
        var captured: NSView?
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat) {
            i += 1
            let event = NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: 24),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: i, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
            precondition(event.window === window)
            // NSWindow discards mouse events while hidden. Dispatch to the
            // actual AppKit hit-test winner and retain capture through drag.
            switch type {
            case .leftMouseDown:
                captured = host.hitTest(event.locationInWindow)
                precondition(captured != nil && captured !== host && captured?.mouseDownCanMoveWindow == false)
                captured?.mouseDown(with: event)
            case .leftMouseDragged: captured?.mouseDragged(with: event)
            case .leftMouseUp:
                captured?.mouseUp(with: event)
                captured = nil
            default: fatalError("unsupported mouse test")
            }
            sync()
        }
        mouse(.leftMouseDown, 300)
        precondition(m.motion.dragging && m.clock == nil && abs(m.progress / m.until - 0.5) < 0.005)
        mouse(.leftMouseDragged, 440)
        precondition(m.motion.dragging && m.progress / m.until > 0.79)
        mouse(.leftMouseUp, 440)
        precondition(m.paused && m.clock == nil)
        mouse(.leftMouseDown, 220)
        mouse(.leftMouseUp, 220)
        precondition(m.paused && m.progress / m.until < 0.34)
        m.togglePause()
        mouse(.leftMouseDown, 300)
        mouse(.leftMouseDragged, -80)
        precondition(m.progress == 0)
        mouse(.leftMouseDragged, 780)
        precondition(m.progress == m.until && m.lit.isEmpty)
        mouse(.leftMouseUp, 300)
        precondition(m.motion == .running && m.clock != nil && abs(m.progress / m.until - 0.5) < 0.01)
        print("PASS native AppKit slider hit testing, click, drag, capture, pause and resume")
        m.stopReplay()
        window.contentView = nil
        checkRowDemo()
        checkBooks()
        checkFullScreenLayout()
    }

    @MainActor private static func checkFullScreenLayout() {
        let m = Studio()
        m.audio.disabled = true
        m.navigate(.score)
        m.style = .staff
        m.measuresPerRow = 2
        m.changeHands(.right)
        m.focus = true
        m.selectReadingRows(4)
        let owner = PracticeWindow(studio: m)
        let window = owner.window
        precondition(window.collectionBehavior.contains(.fullScreenPrimary))
        let mask = window.contentView!.autoresizingMask
        precondition(mask.contains([.width, .height]))

        // Observe the size SwiftUI actually used, not just the NSWindow frame.
        // The test stays in the current Space and never changes the user's desktop.
        final class Geometry {
            var size = CGSize.zero
            func record(_ value: CGSize) { size = value }
        }
        let geometry = Geometry()
        let host = NSHostingView(
            rootView: GeometryReader { proxy in
                let _ = geometry.record(proxy.size)
                Room(m: m)
            }
            .ignoresSafeArea())
        host.sizingOptions = []
        host.autoresizingMask = mask
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -40000, y: -40000))
        window.alphaValue = 0
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        host.layoutSubtreeIfNeeded()
        m.toggleRowDemo(2)
        m.togglePause()
        let position = m.progress
        let first = window.frame
        func note(_ name: Notification.Name) -> Notification { Notification(name: name, object: window) }
        func resize(_ size: CGSize) {
            window.setFrame(NSRect(origin: first.origin, size: size), display: false)
            owner.windowDidResize(note(NSWindow.didResizeNotification))
            precondition(host.bounds.size == window.frame.size)
            precondition(geometry.size == host.bounds.size, "Old-sized score survived the resize callback")
            precondition(m.rowDemo?.bars == BarRun(5, 6) && m.paused && m.progress == position)
        }
        for destination in [CGSize(width: 1470, height: 923), CGSize(width: 1728, height: 1080)] {
            owner.windowWillEnterFullScreen(note(NSWindow.willEnterFullScreenNotification))
            resize(destination)
            owner.windowDidEnterFullScreen(note(NSWindow.didEnterFullScreenNotification))
            owner.windowWillExitFullScreen(note(NSWindow.willExitFullScreenNotification))
            resize(first.size)
            owner.windowDidExitFullScreen(note(NSWindow.didExitFullScreenNotification))
        }
        owner.windowWillEnterFullScreen(note(NSWindow.willEnterFullScreenNotification))
        owner.windowDidFailToEnterFullScreen(window)
        owner.windowWillExitFullScreen(note(NSWindow.willExitFullScreenNotification))
        owner.windowDidFailToExitFullScreen(window)
        m.stopReplay()
        precondition(m.readingScore && m.readingRows == 4 && m.hands == .right && m.saved.isEmpty)
        print("PASS synchronous full-screen layout, return, interrupted transitions and paused row preservation")
    }

    @MainActor private static func withSmallWindow(
        _ m: Studio, run: (_ sync: () -> Void, _ tap: (Double, Double) -> Void) -> Void
    ) {
        let rect = NSRect(x: 0, y: 0, width: 950, height: 650)
        let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        window.isMovableByWindowBackground = true
        let host = NSHostingView(rootView: Room(m: m).frame(width: rect.width, height: rect.height))
        window.contentView = host
        host.frame = rect
        // SwiftUI gestures require an ordered window. Keep it transparent,
        // off screen and dispatch only locally, without moving the pointer.
        window.setFrameOrigin(NSPoint(x: -40000, y: -40000))
        window.alphaValue = 0
        window.orderFront(nil)
        defer {
            window.orderOut(nil)
            window.contentView = nil
        }
        func sync() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.045))
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
        }
        var counter = 0
        func tap(_ x: Double, _ y: Double) {
            counter += 1
            let time = ProcessInfo.processInfo.systemUptime
            for down in [true, false] {
                let event = NSEvent.mouseEvent(
                    with: down ? .leftMouseDown : .leftMouseUp, location: CGPoint(x: x, y: rect.height - y),
                    modifierFlags: [], timestamp: time + (down ? 0 : 0.012), windowNumber: window.windowNumber,
                    context: nil, eventNumber: counter, clickCount: 1, pressure: down ? 1 : 0)!
                precondition(event.window === window)
                window.sendEvent(event)
                sync()
            }
        }
        sync()
        run(sync, tap)
    }

    @MainActor private static func checkBooks() {
        let m = Studio()
        m.audio.disabled = true
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        m.booksDirectory = URL(fileURLWithPath: files.currentDirectoryPath).appendingPathComponent("docs/Books")
        m.startSession(dataAt: root, hardware: false)
        defer {
            m.shutdown()
            try? files.removeItem(at: root)
        }
        withSmallWindow(m) { sync, tap in
            tap(374, 32)
            precondition(m.browsingBooks && m.imported.isEmpty)
            tap(883, 572)
            precondition(m.currentExercise == 100 && m.freePlay && m.style == .original)
            let keys = KeyMap(CGSize(width: 880, height: 76), m.visibleKeyRange)
            for pitch in Set(m.parts.map(\.pitch)) {
                let key = keys.rect(pitch)
                precondition(keys.key(CGPoint(x: key.midX, y: key.maxY - 8)) == pitch)
            }
            tap(374, 32)
            precondition(m.browsingBooks && m.bookNumber == 100)
            tap(313, 218)
            precondition(m.currentExercise == 1 && m.freePlay)
            let row = m.lesson.systems!.first!
            tap(374, 32)
            tap(377, 218)
            let second = m.lesson.systems!.first!
            precondition(m.currentExercise == 2 && row.page == second.page && second.top > row.bottom)
            precondition(m.imported.count == 3 && m.saved.isEmpty)
            tap(374, 32)
            tap(114, 282)
            precondition(m.bookSelection == .orem)
            tap(883, 115)
            precondition(m.studyingHarmony && m.harmonyUnit.book == .orem && m.saved.isEmpty)
        }
        print("PASS native bookshelf, first and last studies, shared PDF, extended keyboard and harmony course")
    }

    /// Exercise the actual row buttons in the smallest five-row reading window.
    @MainActor private static func checkRowDemo() {
        let m = Studio()
        m.audio.disabled = true
        m.navigate(.score)
        var sample = Lesson(title: "Window", caption: "", tempo: 80, targets: (36..<100).map { Target($0, 0) })
        sample.referenceID = UUID().uuidString
        m.imported = [sample]
        m.choose(Lesson.library.count)
        m.changeHands(.right)
        m.style = .staff
        m.measuresPerRow = 3
        m.focus = true
        withSmallWindow(m) { sync, tap in
            precondition(m.readingRows == 4)
            tap(791, 27)
            precondition(m.readingRows == 5 && m.visibleRows == 5)
            for style in [ScoreStyle.staff, .number] {
                m.style = style
                sync()
                tap(35, 218)
                precondition(m.rowDemo?.bars == BarRun(4, 6) && m.nowBar == 4 && m.panel == nil)
                tap(35, 546)
                precondition(m.rowDemo?.bars == BarRun(13, 15) && m.nowBar == 13)
                precondition(m.viewportTop(line: 4, rows: 6, visible: 5) == 0)
                tap(35, 546)
                precondition(m.freePlay && m.rowDemo == nil && m.nowBar == 1)
            }
            precondition(m.loopBar == nil && m.saved.isEmpty && m.readingRows == 5)
        }
        print("PASS five-row controls, staff and numbered score row start, switch in place and stop")
    }
}
