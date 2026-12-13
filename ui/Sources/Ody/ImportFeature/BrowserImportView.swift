import DevKit
import SwiftUI
import UniformTypeIdentifiers

struct BrowserImportView: View {
    let store: SidebarStore
    let engine: any BrowserApplication
    let currentSpace: () -> UUID?
    let dismiss: () -> Void
    let open: (UUID) -> Void

    private enum Step { case browser, other(ImportSource), source, spaces, review, done(BrowserImport.Result) }
    @State private var step = Step.browser
    /// Nil until the engine has listed them.
    @State private var sources: [ImportSource]?
    /// Nil for Arc.
    @State private var chosen: ImportSource?
    @State private var plan = BrowserImport()
    @State private var choosingFile = false
    @State private var markdown = false
    @State private var progress: String?
    @State private var error: String?

    private var existing: [ProfileState] { store.importDestinations(in: engine) }
    private var imported: Set<String> { Set(store.state.spaces.compactMap(\.importedFrom)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            switch step {
            case .browser: browser
            case .other(let other):
                SourceImportView(
                    source: other, store: store, engine: engine, currentSpace: currentSpace,
                    back: { step = .browser }, dismiss: dismiss, open: open, progress: $progress, error: $error)
            case .source: source
            case .spaces: spaces
            case .review: review
            case .done(let result): done(result)
            }
            if let error {
                Text(error).foregroundStyle(DialogColor.error).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(32)
        .frame(width: 560, alignment: .leading)
        .foregroundStyle(DialogColor.title)
        .tint(DialogColor.primary)
        .disabled(progress != nil)
        .overlay {
            if let progress {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(progress).font(.headline)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DialogColor.sheet.opacity(0.96))
            }
        }
        .fileImporter(
            isPresented: $choosingFile, allowedContentTypes: [.json, UTType(filenameExtension: "md") ?? .plainText]
        ) { response in
            switch response {
            case .success(let url): load(url)
            case .failure(let failure): error = failure.localizedDescription
            }
        }
    }

    /// Arc's first step: the browsers installed on this Mac, here with Arc itself among them.
    @ViewBuilder private var browser: some View {
        if let sources {
            pendingHistory
            DialogText(
                title: "Import from your old browser",
                message: "Import everything you need from your old browser to hit the ground running with Ody.")
            HStack(spacing: 12) {
                browserCard(
                    "Arc", app: NSWorkspace.shared.urlForApplication(withBundleIdentifier: ArcImport.bundleID), nil)
                ForEach(sources) { browserCard($0.browser.name, app: $0.app, $0) }
            }
            HStack {
                DialogButtonView(title: "Maybe Later", kind: .cancel, action: dismiss)
                Spacer()
                DialogButtonView(title: "Next", kind: .primary) {
                    error = nil
                    step = chosen.map(Step.other) ?? .source
                }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                .task {
                    let found = await engine.availableImportSources()
                    sources = found
                    if found.isEmpty { step = .source } else if !ArcImport.isAvailable { chosen = found.first }
                }
        }
    }

    private func browserCard(_ name: String, app: URL?, _ source: ImportSource?) -> some View {
        let selected = chosen == source
        return Button {
            chosen = source
        } label: {
            VStack(spacing: 8) {
                if let app {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 48, height: 48)
                } else {
                    DialogIcon(systemName: "sidebar.left")
                }
                Text(name.uppercased()).font(.caption.weight(.semibold))
                    .foregroundStyle(selected ? DialogColor.title : DialogColor.body)
            }
            .frame(width: 112, height: 104)
            .background(selected ? DialogColor.picker : DialogColor.field, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(selected ? DialogColor.primary : DialogColor.fieldBorder, lineWidth: selected ? 2 : 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var pendingHistory: some View {
        let pending = store.importHistory.pending
        if !pending.isEmpty {
            let destinations = existing
            VStack(alignment: .leading, spacing: 8) {
                Text("Unfinished history import").font(.headline)
                Text("Retry history without adding Spaces or Favorites again.")
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(pending) { job in
                            let destination = destinations.first { $0.id == job.destination }
                            let mapping = "\(job.name) → \(destination?.name ?? "Unavailable Profile")"
                            Text(mapping).lineLimit(1).help(mapping)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: min(80, CGFloat(pending.count) * 21))
                HStack {
                    Button("Retry History") { commit(retrying: .init(history: pending)) }
                    Button("Remove from List") {
                        do {
                            try store.importHistory.remove(pending)
                            error = nil
                        } catch { self.error = "Ody couldn’t clear the pending history import." }
                    }.help("Forget these retries and keep everything already imported.")
                }
            }
            Divider()
        }
    }

    @ViewBuilder private var source: some View {
        if sources?.isEmpty != false { pendingHistory }
        HStack(spacing: 10) {
            if let arc = NSWorkspace.shared.urlForApplication(withBundleIdentifier: ArcImport.bundleID) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: arc.path)).resizable().frame(width: 56, height: 56)
            } else {
                DialogIcon(systemName: "sidebar.left")
            }
            Image(systemName: "arrow.right").font(.title2).foregroundStyle(DialogColor.note)
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
        }
        DialogText(
            title: "Bring your Arc sidebar to Ody",
            message:
                "Keep your Spaces, Favorites, folders and tabs together. You’ll get to review everything before Ody adds it."
        )
        VStack(alignment: .leading, spacing: 6) {
            if ArcImport.isAvailable {
                Label("Arc found on this Mac", systemImage: "checkmark.circle.fill")
                    .font(.headline).foregroundStyle(DialogColor.primary)
                Text("Continue with your local sidebar or choose a saved copy.")
            } else {
                Text("Choose StorableSidebar.json, a dated Arc sidebar backup, or Arc Data Export.md.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(DialogColor.picker, in: RoundedRectangle(cornerRadius: 12))
        Text(
            "Ody leaves Arc unchanged. Local profiles can include browsing history. Passwords, extensions and sign-ins stay in Arc."
        )
        .foregroundStyle(DialogColor.body).fixedSize(horizontal: false, vertical: true)
        HStack {
            if sources?.isEmpty == false {
                DialogButtonView(title: "Back", kind: .cancel) {
                    error = nil; step = .browser
                }
            } else {
                DialogButtonView(title: "Maybe Later", kind: .cancel, action: dismiss)
            }
            Spacer()
            if ArcImport.isAvailable {
                DialogButtonView(title: "Choose File…", kind: .auxiliary) { choosingFile = true }
                DialogButtonView(title: "Continue", kind: .primary) { load(ArcImport.sidebar) }
            } else {
                DialogButtonView(title: "Choose File…", kind: .primary) { choosingFile = true }
            }
        }
    }

    private func load(_ url: URL) {
        guard progress == nil else { return }
        error = nil
        progress = "Reading your sidebar…"
        Task {
            defer { progress = nil }
            do {
                var result = try await ArcImport.read(url)
                result.prepare(existing: existing, imported: imported)
                plan = result
                markdown = url.pathExtension.lowercased() == "md"
                step = .spaces
            } catch { self.error = error.localizedDescription }
        }
    }

    @ViewBuilder private var spaces: some View {
        HStack {
            Text("Choose your Spaces").font(.title2.bold())
            Spacer()
            Button(plan.selected.count == plan.spaces.count ? "Deselect All" : "Select All") {
                plan.selected = plan.selected.count == plan.spaces.count ? [] : Set(plan.spaces.map(\.id))
            }
            .buttonStyle(.link)
        }
        Text(
            markdown
                ? "This export contains links only. Each Space starts with a separate Profile and folders are flattened."
                : "Spaces in the same Profile share Favorites and sign-ins. Expand a Space to preview its tabs."
        )
        .foregroundStyle(DialogColor.body).fixedSize(horizontal: false, vertical: true)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(plan.profiles) { profile in
                    VStack(alignment: .leading, spacing: 9) {
                        Label(profile.name, systemImage: "person.crop.circle").font(.headline)
                        if plan.includeFavorites, !profile.favorites.isEmpty {
                            DisclosureGroup("Favorites") { ImportTree(items: profile.favorites) }.padding(.leading, 22)
                        }
                        ForEach(plan.spaces.filter { $0.profile == profile.id }) { space in
                            spaceRow(space)
                        }
                    }
                }
            }
            .padding(14)
        }
        .frame(height: 240)
        .background(DialogColor.field, in: RoundedRectangle(cornerRadius: 10))
        HStack(spacing: 22) {
            if plan.profiles.contains(where: { !$0.favorites.isEmpty }) {
                Toggle("Favorites", isOn: $plan.includeFavorites)
            }
            if plan.spaces.contains(where: { !$0.unpinned.isEmpty }) {
                Toggle("Unpinned tabs", isOn: $plan.includeUnpinned)
            }
            if plan.profiles.contains(where: { $0.history != nil }) {
                Toggle("Browsing history", isOn: $plan.includeHistory)
            }
        }
        if plan.includeHistory, plan.selectedProfiles.contains(where: { $0.history != nil }) {
            Text(
                "Ody adds up to 90 days of history for the entire Profile, including unselected Spaces. Importing a Profile’s history again adds its visits a second time. Restoring the sidebar won’t undo it."
            )
            .font(.callout).foregroundStyle(DialogColor.body).fixedSize(horizontal: false, vertical: true)
        }
        HStack {
            DialogButtonView(title: "Back", kind: .cancel) { step = .source }
            Spacer()
            Text(summary).foregroundStyle(DialogColor.body)
            DialogButtonView(title: "Next", kind: .primary, isEnabled: !plan.selected.isEmpty) { step = .review }
        }
    }

    private func spaceRow(_ space: BrowserImport.Space) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Toggle(
                space.name,
                isOn: Binding(
                    get: { plan.selected.contains(space.id) },
                    set: { selected in
                        if selected { plan.selected.insert(space.id) } else { plan.selected.remove(space.id) }
                    })
            ).labelsHidden()
            DisclosureGroup {
                ImportTree(items: space.pinned)
                if plan.includeUnpinned, !space.unpinned.isEmpty {
                    Text("Unpinned tabs").font(.caption).foregroundStyle(DialogColor.note)
                    ImportTree(items: space.unpinned)
                }
            } label: {
                HStack {
                    SpaceIconGlyph(icon: space.icon ?? "square.stack.3d.up.fill")
                        .frame(width: 24, height: 24)
                        .background(
                            (space.theme ?? .default).primaryColorPalette.midTone.color.opacity(0.38),
                            in: RoundedRectangle(cornerRadius: 6))
                    Text(space.name).lineLimit(1)
                    Spacer()
                    if imported.contains(space.id) {
                        Text("Already imported").font(.caption).foregroundStyle(DialogColor.body)
                    }
                }
            }
        }
    }

    private var summary: String {
        let count = plan.selected.count
        let tabs = plan.tabCount
        return "\(count) \(count == 1 ? "Space" : "Spaces") · \(tabs) \(tabs == 1 ? "tab" : "tabs")"
    }

    @ViewBuilder private var review: some View {
        DialogText(
            title: "Review your import",
            message: "Choose where each Profile goes. Ody adds new Spaces and keeps your existing tabs and Favorites.")
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ForEach($plan.profiles) { $profile in
                    let spaces = plan.selectedSpaces.filter { $0.profile == profile.id }
                    if !spaces.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(profile.name).font(.headline).lineLimit(1)
                                Spacer()
                                Picker("Destination", selection: $profile.destination) {
                                    Text("New Profile").tag(nil as UUID?)
                                    ForEach(existing) { Text($0.name).tag(Optional($0.id)) }
                                }.labelsHidden().frame(width: 205)
                            }
                            Text(spaces.map(\.name).joined(separator: ", ")).foregroundStyle(DialogColor.body)
                            if plan.includeHistory, profile.history != nil {
                                Label("Includes browsing history for this Profile", systemImage: "clock")
                                    .font(.callout).foregroundStyle(DialogColor.body)
                            }
                            if profile.destination == nil {
                                DialogTextField(placeholder: "New Profile name", text: $profile.newName)
                            }
                        }
                    }
                }
            }.padding(2)
        }.frame(height: 190)
        VStack(alignment: .leading, spacing: 6) {
            Text(summary).font(.headline)
            Text("You’ll need to sign in again in new Profiles.")
            if plan.hasLiveFolders { Text("Live Folders will become regular folders.") }
            if plan.skipped > 0 {
                Text(
                    "The source contains \(plan.skipped) unsupported \(plan.skipped == 1 ? "item" : "items"). Ody will skip them."
                )
            }
            if !plan.selected.isDisjoint(with: imported) {
                Text("Importing again creates duplicate Spaces and can duplicate Favorites.").foregroundStyle(.orange)
            }
            if let problem = plan.problem(existing: existing) { Text(problem).foregroundStyle(DialogColor.error) }
        }
        .foregroundStyle(DialogColor.body)
        HStack {
            DialogButtonView(title: "Back", kind: .cancel) {
                error = nil; step = .spaces
            }
            Spacer()
            DialogButtonView(title: "Import", kind: .primary, isEnabled: plan.problem(existing: existing) == nil) {
                commit()
            }
        }
    }

    private func commit(retrying previous: BrowserImport.Result? = nil) {
        guard progress == nil else { return }
        progress = previous == nil ? "Importing your sidebar…" : "Importing browsing history…"
        error = nil
        Task {
            defer { progress = nil }
            do {
                let result: BrowserImport.Result
                if let previous {
                    result = previous
                } else {
                    result = try await plan.apply(to: store, engine: engine)
                }
                if !result.history.isEmpty { progress = "Importing browsing history…" }
                step = .done(await result.importingHistory(to: store, engine: engine))
            } catch { self.error = error.localizedDescription }
        }
    }

    @ViewBuilder private func done(_ result: BrowserImport.Result) -> some View {
        DialogIcon(systemName: result.history.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
        if result.firstSpace != nil {
            DialogText(
                title: "Your sidebar is ready",
                message:
                    "\(summary) imported. You can restore your previous sidebar from Help → Restore Data. Created Profiles will remain in Ody."
            )
        } else {
            DialogText(title: "Browsing history", message: "Your Spaces and Favorites haven’t changed.")
        }
        if result.addedHistory { Text("Browsing history imported.") }
        if !result.history.isEmpty {
            Text(
                "Ody couldn’t import all history for \(result.history.map(\.name).joined(separator: ", ")). Quit the browser it came from and check that the original Profiles are available."
            )
            .foregroundStyle(DialogColor.error).fixedSize(horizontal: false, vertical: true)
            Button("Retry History") { commit(retrying: result) }
            Text("To retry later, choose Ody → Import from Another Browser…").foregroundStyle(DialogColor.body)
        }
        HStack {
            DialogButtonView(title: "Done", kind: .cancel, action: dismiss)
            Spacer()
            if let firstSpace = result.firstSpace {
                DialogButtonView(title: "Open First Space", kind: .primary) {
                    dismiss(); open(firstSpace)
                }
            }
        }
    }
}

private struct ImportTree: View {
    let items: [BrowserImport.Item]

    var body: some View {
        ForEach(items) { item in
            switch item.kind {
            case .tab(let tab):
                Label(tab.displayTitle, systemImage: "globe").lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading).help(tab.url?.absoluteString ?? "")
            case .folder(let folder):
                DisclosureGroup(folder.displayTitle) { ImportTree(items: item.children) }
            case .splitView(let split):
                DisclosureGroup(split.title ?? "Split View") { ImportTree(items: item.children) }
            case .container: EmptyView()
            }
        }
        .font(.callout)
        .foregroundStyle(DialogColor.body)
    }
}
