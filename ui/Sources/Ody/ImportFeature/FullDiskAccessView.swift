import AppKit
import SwiftUI

/// Arc's "Import from Safari" sheet, shown when macOS keeps Safari's files from the app. It opens System Settings at
/// Full Disk Access and watches for the grant. Ody's own, where Arc's button wasn't tried: Restart relaunches the
/// app, and the import starts over from the menu.
struct FullDiskAccessView: View {
    let dismiss: () -> Void
    let next: () -> Void
    let restart: () -> Void

    @State private var isAuthorized = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 62, height: 62)
                    .padding(.bottom, 1)
                Text("Import from Safari").font(.system(size: 17, weight: .bold)).frame(height: 21)
                Group {
                    Text(
                        "To import Safari browser history, Ody will need Full Disk Access. Feel free to remove access when this step is finished."
                    )
                    Text(
                        "After you have given access, you can choose to restart Ody now, or continue and restart later."
                    )
                }
                .font(.system(size: 16)).lineSpacing(4).foregroundStyle(ImportColor.body)
                .frame(width: 300, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }
            .padding([.leading, .top], 28)

            FullDiskAccessIllustration().offset(x: 348, y: 90)

            ImportCloseButton(action: dismiss).offset(x: 746, y: 28)

            HStack(spacing: 7) {
                ImportButton(title: "Continue without restarting", primary: false, hasKey: false, action: next)
                ImportButton(title: "Restart Ody", isEnabled: isAuthorized, action: restart)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(28)
        }
        .frame(width: 790, height: 630)
        .background(ImportColor.sheet)
        .task {
            FullDiskAccessAuthorizer.openSystemSettings()
            // Arc's `FullDiskAccessTimerID`. Its interval is unknown: a second is Ody's own.
            while !Task.isCancelled {
                isAuthorized = FullDiskAccessAuthorizer.isAuthorized
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

/// Ody's own drawing in the frame of Arc's screenshot of System Settings: the Full Disk Access list with Ody
/// switched on, and Arc's callout under it.
private struct FullDiskAccessIllustration: View {
    private static let faint = ImportColor.cardText.opacity(0.22)

    var body: some View {
        ZStack(alignment: .topLeading) {
            HStack(alignment: .top, spacing: 0) {
                sidebar.frame(width: 116)
                ImportColor.cardBorder.frame(width: 1)
                pane
            }
            .frame(width: 386, height: 345, alignment: .top)
            .background(ImportColor.card)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(ImportColor.cardBorder))
            .offset(x: 14, y: 10)

            // From the list's + to the callout.
            Path { path in
                path.move(to: CGPoint(x: 154.5, y: 187))
                path.addLine(to: CGPoint(x: 154.5, y: 377))
            }
            .stroke(ImportColor.accent, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1.5, 5.5]))

            Text("Click [+] and select Ody from **Applications** > **Ody**")
                .font(.system(size: 9)).foregroundStyle(ImportColor.note)
                .frame(width: 242, height: 38)
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(ImportColor.accent))
                .offset(x: 133.5, y: 377.5)
        }
        .frame(width: 414, height: 445, alignment: .topLeading)
        .contentShape(Rectangle())
        .accessibilityElement()
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel("System Settings, Privacy & Security, Full Disk Access, with Ody switched on")
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) {
                ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0.opacity(0.75)).frame(width: 7) }
            }
            .frame(height: 7).padding(.bottom, 2)
            RoundedRectangle(cornerRadius: 4).fill(Self.faint).frame(height: 14)
            placeholders([44, 58, 38, 62, 30, 52, 68, 48, 56, 40])
            Label("Privacy & Security", systemImage: "hand.raised.fill")
                .font(.system(size: 8.5, weight: .medium)).foregroundStyle(.white)
                .padding(.leading, 4).frame(maxWidth: .infinity, minHeight: 16, alignment: .leading)
                .background(ImportColor.accent, in: RoundedRectangle(cornerRadius: 4))
                .padding(.vertical, -3)
            placeholders([60, 36])
        }
        .padding(.horizontal, 6).padding(.top, 13)
    }

    private func placeholders(_ widths: [CGFloat]) -> some View {
        ForEach(widths, id: \.self) { width in
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 3).fill(Self.faint).frame(width: 10, height: 10)
                Capsule().fill(Self.faint).frame(width: width, height: 5)
            }
            .padding(.leading, 4)
        }
    }

    private var pane: some View {
        VStack(alignment: .leading, spacing: 11) {
            Label("Full Disk Access", systemImage: "chevron.left")
                .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(ImportColor.cardText)
                .frame(height: 14)
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 5) {
                    Capsule().fill(Self.faint).frame(width: 210, height: 4)
                    Capsule().fill(Self.faint).frame(width: 150, height: 4)
                }
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                ForEach([52, 74, 40] as [CGFloat], id: \.self) { width in
                    row(isOn: false) {
                        RoundedRectangle(cornerRadius: 3).fill(Self.faint).frame(width: 12, height: 12)
                        Capsule().fill(Self.faint).frame(width: width, height: 5)
                    }
                }
                row(isOn: true) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 12, height: 12)
                    Text("Ody").font(.system(size: 9.5)).foregroundStyle(ImportColor.cardText)
                }
                Text("+   −").font(.system(size: 10.5)).foregroundStyle(ImportColor.cardText)
                    .frame(maxWidth: .infinity, minHeight: 16, alignment: .leading)
                    .overlay(alignment: .top) { ImportColor.cardBorder.frame(height: 1) }
            }
            .padding(.horizontal, 8)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(ImportColor.cardBorder))
        }
        .padding(.horizontal, 12).padding(.top, 12)
    }

    private func row(isOn: Bool, @ViewBuilder label: () -> some View) -> some View {
        HStack(spacing: 6) {
            label()
            Spacer()
            Capsule().fill(isOn ? ImportColor.accent : Self.faint).frame(width: 20, height: 12)
                .overlay(alignment: isOn ? .trailing : .leading) { Circle().fill(.white).padding(1.5) }
        }
        .frame(height: 22).overlay(alignment: .top) { ImportColor.cardBorder.frame(height: 1) }
    }
}
