import AppKit
import SwiftUI

/// What Arc's `UpdaterStatusView` and `UpdaterWindowView` each build for themselves: its window background without
/// a theme, the app's icon and the button. Sizes are Arc's; the colours were measured on its dark window, and
/// the light ones mirror them.
@MainActor
class UpdaterContentView: NSView {
    static let secondaryTextColor = NSColor(name: nil) { appearance in
        (appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor.white : .black).withAlphaComponent(0.5)
    }

    let imageView = NSImageView(image: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
    let actionButton = UpdaterButton()

    init() {
        super.init(frame: .zero)
        let background = NSHostingView(rootView: UpdaterBackground())
        imageView.image?.size = NSSize(width: 64, height: 64)
        for view in [background, imageView, actionButton] { add(view) }
        NSLayoutConstraint.activate([
            background.topAnchor.constraint(equalTo: topAnchor),
            background.bottomAnchor.constraint(equalTo: bottomAnchor),
            background.leadingAnchor.constraint(equalTo: leadingAnchor),
            background.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.topAnchor.constraint(equalTo: topAnchor, constant: 54),
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 82),
            imageView.heightAnchor.constraint(equalToConstant: 82),
            actionButton.centerXAnchor.constraint(equalTo: centerXAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func add(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
    }

    func label(_ text: String = "", font: NSFont, color: NSColor) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.textColor = color
        label.alignment = .center
        add(label)
        return label
    }
}

private struct UpdaterBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        WindowSurface(background: WindowTheme.AppearanceBased.unthemed[colorScheme], renderer: .swiftUI)
            .ignoresSafeArea()
    }
}

/// Arc's `HoverableButton` as its updater styles it. The shadow stands in for Arc's `CellDropShadow` image, which
/// fades over 10 pt around the button.
@MainActor
final class UpdaterButton: NSButton {
    var onClick: () -> Void = {}

    init() {
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        font = .boldSystemFont(ofSize: 13)
        contentTintColor = NSColor(name: nil) { appearance in
            (appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor.white : .black)
                .withAlphaComponent(0.8)
        }
        target = self
        action = #selector(click)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.shadowOpacity = 0.06
        layer?.shadowRadius = 5
        layer?.shadowOffset = .zero
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 170), heightAnchor.constraint(equalToConstant: 48),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateBackground()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackground()
    }

    // Arc's `UpdaterButtonBackgroundColor`.
    private func updateBackground() {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.backgroundColor = isDark ? .black : .white
    }

    @objc private func click() { onClick() }
}
