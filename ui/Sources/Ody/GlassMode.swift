import SwiftUI

/// Ody's own: the browser windows' background as Liquid Glass over the desktop, the page left solid.
enum GlassMode {
    static let key = "glassMode"
    /// How frosted the glass is, from clear at 0 to heavily blurred at 1.
    static let frostKey = "glassFrost"
    static let defaultFrost = 0.5
    /// How much of the desktop shows, from nearly the theme's own colours at 0 to almost untinted glass at 1.
    static let transparencyKey = "glassTransparency"
    static let defaultTransparency = 0.5
    /// AppKit's own for a titled window without a toolbar, so the glass bends light along the window's edge.
    static let windowCornerRadius: CGFloat = 16

    static var isAvailable: Bool { if #available(macOS 26, *) { true } else { false } }

    static var isOn: Bool {
        get { isAvailable && UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

@available(macOS 26, *)
struct WindowGlass: NSViewRepresentable {
    let cornerRadius: CGFloat
    /// The text's over it, which the glass then darkens or lightens for, whatever the window's appearance.
    let content: WindowTheme.Appearance

    func makeNSView(context: Context) -> NSGlassEffectView {
        let view = NSGlassEffectView()
        view.style = .clear
        return view
    }

    func updateNSView(_ view: NSGlassEffectView, context: Context) {
        view.cornerRadius = cornerRadius
        view.appearance = NSAppearance(named: content == .dark ? .darkAqua : .aqua)
    }
}

/// Glass samples what is behind its window only while the window isn't opaque.
struct WindowTransparency: NSViewRepresentable {
    let isTransparent: Bool

    func makeNSView(context: Context) -> Host { Host() }

    func updateNSView(_ view: Host, context: Context) {
        view.isTransparent = isTransparent
    }

    final class Host: NSView {
        var isTransparent = false {
            didSet { if isTransparent != oldValue { apply() } }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if isTransparent { apply() }
        }

        private func apply() {
            guard let window else { return }
            window.isOpaque = !isTransparent
            window.backgroundColor = isTransparent ? .clear : .windowBackgroundColor
            window.invalidateShadow()
        }
    }
}

/// A selected tab's card. Over glass it is a lens of its own: more glass, lit from above and bright along its rim.
struct SelectedCard<S: InsettableShape>: View {
    let shape: S
    let fill: Color
    @Environment(\.theme) private var theme

    var body: some View {
        if #available(macOS 26, *), theme.isGlass {
            shape
                .fill(
                    .linearGradient(
                        colors: [.white.opacity(theme.isDark ? 0.2 : 0.5), .white.opacity(theme.isDark ? 0.08 : 0.24)],
                        startPoint: .top, endPoint: .bottom)
                )
                .glassEffect(.clear, in: shape)
                .overlay {
                    shape.strokeBorder(
                        .linearGradient(
                            stops: [
                                .init(color: .white.opacity(theme.isDark ? 0.55 : 0.95), location: 0),
                                .init(color: .white.opacity(0.15), location: 0.5),
                                .init(color: .white.opacity(theme.isDark ? 0.3 : 0.6), location: 1),
                            ], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                .shadow(color: .black.opacity(0.14), radius: 5, y: 2)
        } else {
            shape.fill(fill)
        }
    }
}
