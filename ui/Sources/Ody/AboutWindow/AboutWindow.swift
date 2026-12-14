import AppKit

/// As Arc's `AboutWindow`: a panel of its own in the shape of AppKit's About panel, 360 pt wide with 11 pt text, as
/// measured on Arc. The line for the engine is left out on the stub, which is Ody's own.
@MainActor
final class AboutWindow: NSPanel, NSTextViewDelegate {
    private static let width: CGFloat = 360
    private let open: (URL) -> Void

    init(chromiumVersion: String?, open: @escaping (URL) -> Void) {
        self.open = open
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 230), styleMask: [.titled, .closable],
            backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        titlebarSeparatorStyle = .line

        let info = Bundle.main.infoDictionary ?? [:]
        let name = info["CFBundleName"] as? String ?? "Ody"
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        let versions = NSStackView(views: [
            label(
                "Version \(info["CFBundleShortVersionString"] as? String ?? "") (\(info["CFBundleVersion"] as? String ?? ""))"
            )
        ])
        if let chromiumVersion { versions.addArrangedSubview(label("Chromium Engine Version \(chromiumVersion)")) }
        versions.orientation = .vertical
        versions.spacing = 0

        let credits = credits(name: name)
        let stack = NSStackView(views: [icon, label(name, font: .boldSystemFont(ofSize: 14)), versions])
        if let copyright = info["NSHumanReadableCopyright"] as? String { stack.addArrangedSubview(label(copyright)) }
        stack.addArrangedSubview(credits)
        stack.orientation = .vertical
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 0, bottom: 20, right: 0)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 64), icon.heightAnchor.constraint(equalToConstant: 64),
            stack.widthAnchor.constraint(equalToConstant: Self.width),
            credits.widthAnchor.constraint(equalToConstant: credits.frame.width),
            credits.heightAnchor.constraint(equalToConstant: credits.frame.height),
        ])
        contentView = stack
        setContentSize(stack.fittingSize)
        center()
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        if let url = link as? URL { open(url) }
        return true
    }

    private func label(_ text: String, font: NSFont = .systemFont(ofSize: 11)) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = font
        label.alignment = .center
        label.isSelectable = false
        label.preferredMaxLayoutWidth = Self.width - 12
        return label
    }

    private func credits(name: String) -> NSTextView {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let phrase = "open source software"
        let text = NSMutableAttributedString(
            string: "\(name) is made possible by the Chromium open source project, Chromium's \(phrase), "
                + "as well as other \(phrase).",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor,
                .paragraphStyle: paragraph,
            ])
        let string = text.string as NSString
        let links: [(NSRange, URL?)] = [
            (
                string.range(of: "Chromium", range: NSRange(location: name.count, length: string.length - name.count)),
                URL(string: "https://www.chromium.org/")
            ),
            (string.range(of: phrase), URL(string: "chrome://credits/")),
            (
                string.range(of: phrase, options: .backwards),
                Bundle.module.url(forResource: "Credits", withExtension: "html")
            ),
        ]
        for case (let range, let url?) in links { text.addAttribute(.link, value: url, range: range) }

        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: Self.width - 16, height: 0))
        view.textStorage?.setAttributedString(text)
        view.isEditable = false
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.delegate = self
        if let layout = view.layoutManager, let container = view.textContainer {
            layout.ensureLayout(for: container)
            view.frame.size.height = ceil(layout.usedRect(for: container).height)
        }
        return view
    }
}
