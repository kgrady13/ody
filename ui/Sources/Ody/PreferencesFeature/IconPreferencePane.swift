import SwiftUI

/// As Arc's Icon pane: one list of radio rows, each with its tile and name, and "Current icon" under the one in use.
struct IconPreferencePane: View {
    @State private var current = AppIcon.current

    var body: some View {
        ScrollView {
            PreferencesPaneSection(fill: PaneColor.list) {
                ForEach(AppIcon.allCases) { icon in
                    if icon != AppIcon.allCases.first { PreferenceRowDivider().padding(.leading, 46) }
                    row(icon)
                }
            }
            .padding(.horizontal, 64)
            .padding(.vertical, 20)
        }
    }

    private func row(_ icon: AppIcon) -> some View {
        Button {
            AppIcon.apply(icon)
            current = icon
        } label: {
            HStack(spacing: 14) {
                Image(systemName: icon == current ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(icon == current ? Color.accentColor : .secondary)
                    .frame(width: 22)
                if let image = icon.image {
                    Image(nsImage: image).resizable().frame(width: 56, height: 56)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(icon.title).font(.system(size: 13, weight: .semibold))
                    if icon == current {
                        Text("CURRENT ICON").font(.system(size: 9, weight: .semibold)).foregroundStyle(
                            Color.accentColor)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
