import AppKit

/// Arc's `UpdaterWindowView`: the app's name and version over a line about the update and its buttons. Arc's shows
/// the update's notes beside them, which Ody leaves out, so the window ends under the buttons, as Arc's does when up
/// to date.
@MainActor
final class UpdaterWindowView: UpdaterContentView {
    enum DisplayStyle {
        case hasUpdate(AppUpdate, primaryButtonTitle: String)
        case upToDate
    }

    let secondaryButton = NSButton(title: "Remind me Later", target: nil, action: nil)

    init(displayStyle: DisplayStyle) {
        super.init()
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? ""
        let titleLabel = label(
            info["CFBundleName"] as? String ?? "Ody", font: .boldSystemFont(ofSize: 24), color: .labelColor)
        let versionLabel = label(
            "\(version) (\(info["CFBundleVersion"] as? String ?? ""))", font: .systemFont(ofSize: 11),
            color: Self.secondaryTextColor)
        let currentVersionPrompt = label(font: .systemFont(ofSize: 13), color: Self.secondaryTextColor)
        currentVersionPrompt.usesSingleLineMode = false
        currentVersionPrompt.cell?.wraps = true
        secondaryButton.isBordered = false
        secondaryButton.font = .systemFont(ofSize: 13)
        secondaryButton.contentTintColor = Self.secondaryTextColor
        add(secondaryButton)

        let bottom: NSView
        switch displayStyle {
        case .hasUpdate(let update, let primaryButtonTitle):
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.lineSpacing = 4
            currentVersionPrompt.attributedStringValue = NSAttributedString(
                string: "You have v\(version).\nWould you like to download v\(update.displayVersionString) now?",
                attributes: [
                    .paragraphStyle: paragraph, .font: NSFont.systemFont(ofSize: 13),
                    .foregroundColor: Self.secondaryTextColor,
                ])
            actionButton.title = primaryButtonTitle
            bottom = secondaryButton
        case .upToDate:
            currentVersionPrompt.stringValue = "Your browser is up to date"
            actionButton.title = "Close"
            secondaryButton.isHidden = true
            bottom = actionButton
        }
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 270),
            titleLabel.topAnchor.constraint(equalTo: imageView.bottomAnchor, constant: 12),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            versionLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor),
            versionLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            versionLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            currentVersionPrompt.topAnchor.constraint(equalTo: versionLabel.bottomAnchor, constant: 20),
            currentVersionPrompt.centerXAnchor.constraint(equalTo: centerXAnchor),
            currentVersionPrompt.widthAnchor.constraint(equalToConstant: 206),
            actionButton.topAnchor.constraint(equalTo: currentVersionPrompt.bottomAnchor, constant: 30),
            secondaryButton.topAnchor.constraint(equalTo: actionButton.bottomAnchor, constant: 20),
            secondaryButton.centerXAnchor.constraint(equalTo: centerXAnchor),
            bottom.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -38),
        ])
    }
}
