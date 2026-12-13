import DevKit
import SwiftUI

/// The steps of Arc's import from another browser after the browser is chosen: its profile, the destination, then
/// the bookmark picker and the result.
struct SourceImportView: View {
    let source: ImportSource
    let store: SidebarStore
    let engine: any BrowserApplication
    let currentSpace: () -> UUID?
    let back: () -> Void
    let dismiss: () -> Void
    let open: (UUID) -> Void
    @Binding var progress: String?
    @Binding var error: String?

    private enum Step { case loading, profile, destination, bookmarks, done }
    @State private var step = Step.loading
    @State private var profiles: [ImportSourceProfile] = []
    @State private var plan: SourceImport?
    @State private var result: SourceImport.Result?
    @State private var chosen: Set<UUID> = []

    private var existing: [ProfileState] { store.importDestinations(in: engine) }
    private var name: String { source.browser.name }

    var body: some View {
        switch step {
        case .loading:
            ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                .task {
                    profiles = await engine.importSourceProfiles(of: source)
                    if profiles.count == 1 { plan = SourceImport(source: profiles[0], existing: existing) }
                    step = profiles.count == 1 ? .destination : .profile
                }
        case .profile: profile
        case .destination: destination
        case .bookmarks: bookmarks
        case .done: done
        }
    }

    @ViewBuilder private var profile: some View {
        if profiles.isEmpty {
            DialogText(
                title: "Nothing to import from \(name)",
                message: "Ody couldn’t find a \(name) Profile with history or bookmarks on this Mac.")
        } else {
            DialogText(
                title: "Which \(name) Profile should we import?",
                message: "Each Profile has its own history and bookmarks. You can import another one later.")
            Picker("Profile", selection: Binding(get: { plan?.source }, set: { choose($0) })) {
                ForEach(profiles, id: \.self) { profile in
                    Text(profile.accountName.isEmpty ? profile.name : "\(profile.name) (\(profile.accountName))")
                        .tag(Optional(profile))
                }
            }
            .pickerStyle(.radioGroup).labelsHidden()
        }
        HStack {
            DialogButtonView(title: "Back", kind: .cancel, action: back)
            Spacer()
            if !profiles.isEmpty {
                DialogButtonView(title: "Next", kind: .primary, isEnabled: plan != nil) { step = .destination }
            }
        }
    }

    private func choose(_ profile: ImportSourceProfile?) {
        plan = profile.map { SourceImport(source: $0, existing: existing) }
    }

    @ViewBuilder private var destination: some View {
        if let plan {
            DialogText(
                title: "Which Ody Profile should we import to?",
                message: "We can import your \(categories(plan.source)) from \(name).")
            Picker(
                "Destination",
                selection: Binding(get: { plan.destination }, set: { self.plan?.destination = $0 })
            ) {
                ForEach(existing) { Text($0.name).tag(Optional($0.id)) }
                Text("Create a New Profile").tag(nil as UUID?)
            }
            .pickerStyle(.radioGroup).labelsHidden()
            if plan.destination == nil {
                DialogTextField(
                    placeholder: "New Profile name",
                    text: Binding(get: { plan.newName }, set: { self.plan?.newName = $0 }))
                if !plan.trimmedName.isEmpty {
                    Text("This will create a new Space and assign your \(plan.trimmedName) Profile to it.")
                        .foregroundStyle(DialogColor.body).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !plan.source.supportedCategories.isDisjoint(with: [.recentHistory, .notRecentHistory]) {
                Text(
                    "Ody adds up to 90 days of history. Importing a Profile’s history again adds its visits a second time."
                )
                .font(.callout).foregroundStyle(DialogColor.body).fixedSize(horizontal: false, vertical: true)
            }
            if let problem = plan.problem(existing: existing) { Text(problem).foregroundStyle(DialogColor.error) }
            HStack {
                DialogButtonView(title: "Back", kind: .cancel) {
                    error = nil
                    if profiles.count == 1 { back() } else { step = .profile }
                }
                Spacer()
                DialogButtonView(title: "Import", kind: .primary, isEnabled: plan.problem(existing: existing) == nil) {
                    start(plan)
                }
            }
        }
    }

    private func categories(_ profile: ImportSourceProfile) -> String {
        let history = !profile.supportedCategories.isDisjoint(with: [.recentHistory, .notRecentHistory])
        let bookmarks = profile.supportedCategories.contains(.bookmarks)
        return history && bookmarks ? "history and bookmarks" : history ? "history" : "bookmarks"
    }

    private func start(_ plan: SourceImport) {
        guard progress == nil else { return }
        progress = "Now importing… Sit tight!"
        error = nil
        Task {
            defer { progress = nil }
            do {
                let result = try await plan.apply(to: store, engine: engine, currentSpace: currentSpace())
                self.result = result
                step = result.bookmarks.isEmpty ? .done : .bookmarks
            } catch { self.error = error.localizedDescription }
        }
    }

    @ViewBuilder private var bookmarks: some View {
        if let result {
            let all = Set(result.bookmarks.flatMap(\.ids))
            HStack(alignment: .firstTextBaseline) {
                Text("Bookmarks get an upgrade.").font(.title2.bold())
                Spacer()
                Button(chosen == all ? "Deselect All" : "Select All") { chosen = chosen == all ? [] : all }
                    .buttonStyle(.link)
            }
            Text(
                "Choose which bookmarks to bring along. We say, keep the ones you visit every day and let go of the rest."
            )
            .foregroundStyle(DialogColor.body).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) { BookmarkRows(items: result.bookmarks, chosen: $chosen) }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            .frame(height: 260)
            .background(DialogColor.field, in: RoundedRectangle(cornerRadius: 10))
            HStack {
                DialogButtonView(title: "Maybe Later", kind: .cancel) { finish(result, pinning: []) }
                Spacer()
                DialogButtonView(title: "Next", kind: .primary) { finish(result, pinning: chosen) }
            }
        }
    }

    private func finish(_ result: SourceImport.Result, pinning chosen: Set<UUID>) {
        guard progress == nil else { return }
        progress = "Now importing… Sit tight!"
        Task {
            await result.pin(chosen, in: store, engine: engine)
            progress = nil
            step = .done
        }
    }

    @ViewBuilder private var done: some View {
        if let result {
            DialogIcon(
                systemName: result.status == .allSucceeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            switch result.status {
            case .allSucceeded:
                DialogText(title: "Success! We imported all of your stuff", message: "Your \(name) data is in Ody.")
            case .someSucceeded:
                DialogText(
                    title: "Only some of your data imported. Please try again!",
                    message: "To retry, choose Ody → Import from Another Browser…")
            case .allFailed:
                DialogText(
                    title: "We weren’t able to import your data. Please try again!",
                    message: "Check that the \(name) Profile is still on this Mac.")
            }
            HStack {
                DialogButtonView(title: "Done", kind: .cancel, action: dismiss)
                Spacer()
                DialogButtonView(title: "Open Space", kind: .primary) {
                    dismiss(); open(result.space)
                }
            }
        }
    }
}

private struct BookmarkRows: View {
    let items: [BrowserImport.Item]
    @Binding var chosen: Set<UUID>

    var body: some View {
        ForEach(items) { item in
            switch item.kind {
            case .tab(let tab):
                BookmarkToggle(item: item, title: tab.displayTitle, chosen: $chosen)
                    .padding(.leading, 18).help(tab.url?.absoluteString ?? "")
            case .folder(let folder):
                BookmarkFolderRows(item: item, title: folder.displayTitle, chosen: $chosen)
            case .splitView, .container: EmptyView()
            }
        }
        .font(.callout)
    }
}

private struct BookmarkFolderRows: View {
    let item: BrowserImport.Item
    let title: String
    @Binding var chosen: Set<UUID>
    @State private var expanded = false

    var body: some View {
        HStack(spacing: 4) {
            Button {
                expanded.toggle()
            } label: {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .rotationEffect(.degrees(expanded ? 90 : 0)).frame(width: 14, height: 14)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(expanded ? "Collapse \(title)" : "Expand \(title)")
            BookmarkToggle(item: item, title: title, chosen: $chosen)
        }
        if expanded {
            VStack(alignment: .leading, spacing: 6) { BookmarkRows(items: item.children, chosen: $chosen) }
                .padding(.leading, 18)
        }
    }
}

/// A folder is chosen with everything under it, and reads as chosen only while all of that is.
private struct BookmarkToggle: View {
    let item: BrowserImport.Item
    let title: String
    @Binding var chosen: Set<UUID>

    var body: some View {
        let ids = Set(item.ids)
        Toggle(
            title,
            isOn: Binding(
                get: { ids.isSubset(of: chosen) },
                set: { if $0 { chosen.formUnion(ids) } else { chosen.subtract(ids) } })
        )
        .lineLimit(1)
    }
}
