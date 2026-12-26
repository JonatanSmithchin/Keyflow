import AppKit
import SwiftUI

/// Only send events to a private, never-ordered test window. The system mouse,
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
    }
}
