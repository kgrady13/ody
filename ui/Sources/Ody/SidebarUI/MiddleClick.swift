import AppKit
import SwiftUI

extension View {
    /// Runs `action` on a middle click over this view. SwiftUI has no gesture for buttons past the second.
    func onMiddleClick(isEnabled: Bool = true, perform action: @escaping () -> Void) -> some View {
        background(MiddleClick(isEnabled: isEnabled, action: action))
    }
}

private struct MiddleClick: NSViewRepresentable {
    let isEnabled: Bool
    let action: () -> Void

    func makeNSView(context: Context) -> MiddleClickView { MiddleClickView() }

    func updateNSView(_ view: MiddleClickView, context: Context) { view.action = isEnabled ? action : nil }

    static func dismantleNSView(_ view: MiddleClickView, coordinator: ()) { view.stopMonitoring() }
}

private final class MiddleClickView: NSView {
    var action: (() -> Void)?
    private var monitor: Any?
    /// As Chrome's tab strip: the click lands on mouse-up, over the row it went down on.
    private var pressed = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopMonitoring()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown, .otherMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) == true } ? nil : event
        }
    }

    func stopMonitoring() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard event.buttonNumber == 2 else { return false }
        let inside =
            event.window === window && !isHiddenOrHasHiddenAncestor && action != nil
            && bounds.contains(convert(event.locationInWindow, from: nil))
            && visibleRect.contains(convert(event.locationInWindow, from: nil))
        if event.type == .otherMouseDown {
            pressed = inside
            return inside
        }
        defer { pressed = false }
        guard pressed, inside, let action else { return false }
        action()
        return true
    }
}
