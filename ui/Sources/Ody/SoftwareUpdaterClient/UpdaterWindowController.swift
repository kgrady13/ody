import AppKit

/// Arc's `UpdaterWindowController`: the answer to a check, an update to take or none. Closing the window answers as
/// its second button would.
@MainActor
final class UpdaterWindowController: NSWindowController, NSWindowDelegate {
    private var completion: ((_ accepted: Bool) -> Void)?

    init(displayStyle: UpdaterWindowView.DisplayStyle, completion: @escaping (_ accepted: Bool) -> Void) {
        self.completion = completion
        let contentView = UpdaterWindowView(displayStyle: displayStyle)
        let window = UpdaterWindow(contentRect: NSRect(origin: .zero, size: contentView.fittingSize))
        window.contentView = contentView
        super.init(window: window)
        window.delegate = self
        contentView.actionButton.onClick = { [weak self] in self?.finish(accepted: true) }
        contentView.secondaryButton.target = self
        contentView.secondaryButton.action = #selector(close)
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Closes without an answer, for an update Sparkle has let go of.
    func dismiss() {
        completion = nil
        close()
    }

    private func finish(accepted: Bool) {
        let completion = completion
        self.completion = nil
        close()
        completion?(accepted)
    }

    func windowWillClose(_ notification: Notification) {
        completion?(false)
        completion = nil
    }
}
