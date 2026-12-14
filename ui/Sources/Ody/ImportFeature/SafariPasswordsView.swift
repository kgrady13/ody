import AppKit
import DevKit
import SwiftUI
import UniformTypeIdentifiers

/// Arc's "Stay logged in" sheet, which ends a Safari import: the steps to export Safari's passwords, and a target
/// that takes the exported CSV and imports it at once. The prompt to delete the file that Arc has words for never
/// showed there and isn't here. Ody's own, where Arc wasn't observed: a file that brought nothing turns the target
/// red with the reason and the target takes another, and one that came leaves the target done. Done and Maybe Later
/// wait for a file that is coming, and end as ✕ after one that brought nothing.
struct SafariPasswordsView: View {
    let importPasswords: (URL) async -> PasswordsImportResult
    /// For ✕, which Ody's own rule ends with no toast.
    let dismiss: () -> Void
    let done: () -> Void

    private enum Upload: Equatable { case waiting, running, succeeded, failed(PasswordsImportResult) }
    @State private var upload = Upload.waiting
    @State private var showsHelp = false

    var body: some View {
        if showsHelp { help } else { sheet }
    }

    private var sheet: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 62, height: 62)
                    .padding(.bottom, 1)
                Text("Stay logged in").font(.system(size: 17, weight: .bold)).foregroundStyle(ImportColor.title)
                    .frame(height: 21)
                Text(
                    "To use your Safari passwords in Ody, you’ll have to export them from Safari.\n\nOnce imported, your passwords will be encrypted locally on your computer and they’ll never be stored on our servers or shared with anyone else."
                )
                .font(.system(size: 16)).lineSpacing(4).foregroundStyle(ImportColor.body)
                .frame(width: 300, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }
            .padding([.leading, .top], 28)

            VStack(alignment: .leading, spacing: 25) {
                SafariExportStep(number: 1) { SafariExportWords.openSettings }
                VStack(alignment: .leading, spacing: 5) {
                    SafariExportStep(number: 2) {
                        SafariExportWords.clickPasswords
                        Text(", click ").padding(.trailing, -1)
                        SafariExportWords.more
                        Text(" and select").padding(.trailing, -1)
                        Text(" Export All Passwords").fontWeight(.semibold)
                    }
                    Button {
                        showsHelp = true
                    } label: {
                        Text("How do I find this?").font(.system(size: 14)).foregroundStyle(ImportColor.help)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).padding(.leading, 28)
                }
                SafariExportStep(number: 3) { Text("Upload your Passwords.csv file to Ody") }
            }
            .offset(x: 358, y: 90)

            target.offset(x: 358, y: 252)

            ImportCloseButton(action: dismiss).offset(x: 876, y: 28)

            HStack(spacing: 7) {
                ImportButton(title: "Maybe Later", primary: false, isEnabled: upload != .running, action: finish)
                ImportButton(title: "Done", isEnabled: upload != .running, action: finish)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(28)
        }
        .frame(width: 920, height: 540, alignment: .topLeading)
        .background(ImportColor.sheet)
    }

    private var target: some View {
        let shape = RoundedRectangle(cornerRadius: 20)
        let (symbol, words, ink, line): (String, String, Color, Color) =
            switch upload {
            case .waiting, .running:
                (
                    "key", "Drag or click here to upload\npasswords file", ImportColor.title,
                    ImportColor.dropTargetBorder
                )
            case .succeeded: ("checkmark.circle", "Success!", ImportColor.completedInk, ImportColor.completedInk)
            case .failed(let result):
                (
                    "exclamationmark.circle", "\(result.failure)\nDrag or click here to try another",
                    ImportColor.dropTargetError, ImportColor.dropTargetError
                )
            }
        return Button(action: choose) {
            VStack(spacing: 17.5) {
                if symbol == "key" {
                    Image(systemName: symbol).font(.system(size: 29)).foregroundStyle(ImportColor.key)
                        .frame(width: 19, height: 35)
                } else {
                    Image(systemName: symbol).font(.system(size: 28, weight: .semibold)).foregroundStyle(ink)
                        .frame(width: 29, height: 29)
                }
                Text(words).font(.system(size: 20, weight: .semibold)).foregroundStyle(ink)
                    .multilineTextAlignment(.center)
            }
            .padding(.bottom, 11.5)
            .frame(width: 460, height: 200)
            .background(upload == .succeeded ? ImportColor.completed : ImportColor.dropTarget, in: shape)
            .overlay(shape.stroke(line, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [7, 5])))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .dropDestination(for: URL.self) { files, _ in
            guard takesFile, let file = files.first else { return false }
            take(file)
            return true
        }
        .accessibilityLabel(words.replacingOccurrences(of: "\n", with: " "))
        .accessibilityIdentifier("keychainDropTarget")
    }

    private var takesFile: Bool { upload != .running && upload != .succeeded }

    private func finish() {
        if case .failed = upload { dismiss() } else { done() }
    }

    private func choose() {
        guard takesFile else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        if panel.runModal() == .OK, let file = panel.url { take(file) }
    }

    private func take(_ file: URL) {
        upload = .running
        Task {
            let result = await importPasswords(file)
            upload = result == .imported ? .succeeded : .failed(result)
        }
    }

    private var help: some View {
        ZStack(alignment: .topLeading) {
            Text("Exporting Safari Passwords").font(.system(size: 36, weight: .bold))
                .foregroundStyle(ImportColor.title).offset(x: 113, y: 88)
            SafariPasswordsExportIllustration().offset(x: 102, y: 176.5)
            ImportCloseButton { showsHelp = false }.offset(x: 914, y: 28)
        }
        .frame(width: 958, height: 687, alignment: .topLeading)
        .background(ImportColor.sheet)
    }
}

extension PasswordsImportResult {
    /// Ody's own words: Arc's for a file it can't take aren't known.
    fileprivate var failure: String {
        switch self {
        case .imported: ""
        case .nothingImported: "No new passwords in that file"
        case .unreadable: "Ody couldn’t read that file"
        case .notPasswords: "That isn’t a passwords file"
        case .tooLarge: "That file is over 1000 KB"
        case .tooMany: "That file has over 3000 passwords"
        case .profileUnavailable: "This Profile can’t take passwords"
        case .partlyImported: "Some passwords couldn’t be saved"
        }
    }
}

private struct SafariExportStep<Words: View>: View {
    let number: Int
    var size: CGFloat = 14
    @ViewBuilder let words: Words

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(number)").font(.system(size: 12, weight: .semibold)).foregroundStyle(ImportColor.stepNumber)
                .frame(width: 20, height: 20).background(ImportColor.dropTarget, in: Circle())
            HStack(spacing: 0) { words }.font(.system(size: size)).foregroundStyle(ImportColor.title)
                .padding(.top, 1.5)
        }
    }
}

/// The words the sheet's steps and the drawing's callouts share, spaced as Arc's.
private enum SafariExportWords {
    @ViewBuilder static var openSettings: some View {
        Text("Open")
        Text("Safari").fontWeight(.semibold).padding(.leading, 2)
        Image(systemName: "chevron.right").font(.system(size: 13)).frame(width: 6.5)
            .padding(.leading, 3.5).padding(.trailing, 4)
        Text("Settings").fontWeight(.semibold)
    }

    @ViewBuilder static var clickPasswords: some View {
        Text("Click on ").padding(.trailing, -1)
        Text("Passwords").fontWeight(.semibold)
    }

    static var more: some View {
        Image(systemName: "ellipsis.circle").font(.system(size: 14)).frame(width: 14, height: 14)
            .padding(.horizontal, 1)
    }
}

/// Ody's own drawing in the frame of Arc's screenshot of Safari: Arc's three callouts, on Safari's menu and on the
/// Passwords pane of its Settings.
private struct SafariPasswordsExportIllustration: View {
    private static let faint = ImportColor.cardText.opacity(0.22)
    private static let panel = RoundedRectangle(cornerRadius: 10)
    private static let toolbar = [
        "gearshape", "square.on.square", "rectangle.and.pencil.and.ellipsis", "key.fill", "magnifyingglass", "lock",
        "hand.raised", "globe", "puzzlepiece.extension", "gearshape.2",
    ]

    var body: some View {
        ZStack(alignment: .topLeading) {
            menu.offset(x: 309)
            settings.offset(x: 309, y: 122.5)

            // From each callout to what it names: Settings… in the menu, the pane's tab, the export item.
            Path { path in
                for (y, end) in [(67.5, 335.0), (158.75, 447), (438.75, 352)] {
                    path.move(to: CGPoint(x: 246, y: y))
                    path.addLine(to: CGPoint(x: end, y: y))
                }
            }
            .stroke(ImportColor.accent, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1.5, 5.5]))

            callout(1, height: 42) { SafariExportWords.openSettings }.offset(y: 46.5)
            callout(2, height: 42) { SafariExportWords.clickPasswords }.offset(y: 137.75)
            callout(3, height: 58.5) {
                (Text("Click \(Image(systemName: "ellipsis.circle")) and select ")
                    + Text("Export All\nPasswords").fontWeight(.semibold))
                    .lineSpacing(1).fixedSize()
            }
            .offset(y: 409.5)
        }
        .frame(width: 754, height: 468, alignment: .topLeading)
        .contentShape(Rectangle())
        .accessibilityElement()
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(
            "Safari’s menu with Settings chosen, and the Passwords pane of its Settings with Export All Passwords chosen"
        )
    }

    private func callout(_ number: Int, height: CGFloat, @ViewBuilder words: () -> some View) -> some View {
        // The size Arc's screenshot shows them at.
        SafariExportStep(number: number, size: 13.5, words: words)
            .padding(.leading, 14.5)
            .frame(width: 238, height: height, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(ImportColor.accent))
    }

    private var menu: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 14) {
                Image(systemName: "apple.logo")
                Text("Safari").fontWeight(.bold)
                    .padding(.horizontal, 6).frame(height: 16)
                    .background(Self.faint, in: RoundedRectangle(cornerRadius: 4)).padding(.horizontal, -6)
                ForEach(["File", "Edit", "View", "History", "Bookmarks", "Window"], id: \.self) { Text($0) }
            }
            .padding(.leading, 14).frame(height: 22)
            VStack(alignment: .leading, spacing: 0) {
                menuRow("About Safari")
                menuRow("Safari Extensions…")
                menuRow("Settings…", key: "⌘ ,", isOn: true)
            }
            .padding(.horizontal, 4)
            .frame(width: 180, height: 60, alignment: .top)
            .background(ImportColor.sheet, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ImportColor.cardBorder))
            .padding(.leading, 30)
        }
        .font(.system(size: 10.5)).foregroundStyle(ImportColor.cardText)
        .frame(width: 370, height: 80, alignment: .topLeading)
        .background(ImportColor.card)
        .clipShape(Self.panel)
        .overlay(Self.panel.strokeBorder(ImportColor.cardBorder))
    }

    private func menuRow(_ title: String, key: String = "", isOn: Bool = false) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(key)
        }
        .foregroundStyle(isOn ? .white : ImportColor.cardText)
        .padding(.horizontal, 8).frame(height: 17)
        .background(isOn ? ImportColor.accent : .clear, in: RoundedRectangle(cornerRadius: 4))
    }

    private var settings: some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 5) {
                ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0.opacity(0.75)).frame(width: 7) }
            }
            .frame(height: 7).offset(x: 8, y: 6)
            Text("Passwords").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(ImportColor.cardText)
                .frame(width: 427, height: 16).offset(y: 1)

            HStack(spacing: 0) {
                ForEach(Self.toolbar, id: \.self) { symbol in
                    let isOn = symbol == "key.fill"
                    VStack(spacing: 2) {
                        Image(systemName: symbol).font(.system(size: 11))
                            .foregroundStyle(isOn ? ImportColor.key : Self.faint).frame(height: 14)
                        if isOn {
                            Text("Passwords").font(.system(size: 7)).foregroundStyle(ImportColor.key)
                                .fixedSize().frame(height: 9)
                        } else {
                            Capsule().fill(Self.faint).frame(width: 22, height: 4).frame(height: 9)
                        }
                    }
                    .frame(width: 40, height: 31)
                    .background(isOn ? Self.faint : .clear, in: RoundedRectangle(cornerRadius: 5))
                }
            }
            .offset(x: 13.5, y: 17.25)
            ImportColor.cardBorder.frame(width: 427, height: 1).offset(y: 52)

            VStack(spacing: 0) {
                Capsule().strokeBorder(ImportColor.cardBorder).frame(height: 14).padding(6)
                ForEach([44, 56, 48, 52, 40] as [CGFloat], id: \.self) { width in
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 4).fill(Self.faint).frame(width: 18, height: 18)
                        VStack(alignment: .leading, spacing: 4) {
                            Capsule().fill(Self.faint).frame(width: width, height: 5)
                            Capsule().fill(Self.faint).frame(width: 34, height: 3)
                        }
                        Spacer()
                    }
                    .padding(.leading, 6).frame(height: 25)
                }
                Spacer(minLength: 0)
                Text("+   −   \(Image(systemName: "ellipsis.circle"))").font(.system(size: 10))
                    .foregroundStyle(ImportColor.cardText)
                    .padding(.leading, 6).frame(maxWidth: .infinity, minHeight: 16, alignment: .leading)
                    .overlay(alignment: .top) { ImportColor.cardBorder.frame(height: 1) }
            }
            .frame(width: 150, height: 216)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ImportColor.cardBorder))
            .offset(x: 10, y: 63)

            VStack(spacing: 5) {
                Capsule().fill(Self.faint).frame(width: 150, height: 4)
                Capsule().fill(Self.faint).frame(width: 96, height: 4)
            }
            .frame(width: 249, height: 216)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ImportColor.cardBorder))
            .offset(x: 168, y: 63)

            VStack(alignment: .leading, spacing: 0) {
                menuRow("Import Passwords…")
                menuRow("Export All Passwords…", isOn: true)
            }
            .font(.system(size: 9.5))
            .padding(2)
            .frame(width: 140)
            .background(ImportColor.sheet, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ImportColor.cardBorder))
            .offset(x: 38, y: 279.25)
        }
        .frame(width: 427, height: 321, alignment: .topLeading)
        .background(ImportColor.sheet)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(ImportColor.cardBorder))
        .frame(width: 445, height: 339)
        .background(ImportColor.card, in: Self.panel)
        .overlay(Self.panel.strokeBorder(ImportColor.cardBorder))
    }
}
