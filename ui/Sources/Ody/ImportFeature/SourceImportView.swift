import AppKit
import DevKit
import SwiftUI

/// Arc's import sheets as measured in dark appearance. The light values are Ody's own: Arc's light sheets weren't
/// captured.
enum ImportColor {
    static let sheet = dynamic(0xFBFCFF, 0x151D30)
    static let accent = dynamic(0x4357F4, 0x3239FB)
    static let body = dynamic(0x565C72, 0x8A8E98)
    static let note = dynamic(0x565C72, 0xDBDCDF)
    static let card = dynamic(0xF1F2F7, 0x2C3244)
    static let cardBorder = dynamic(0xE4E5EA, 0x373C4D)
    static let cardText = dynamic(0x505872, 0xC8CAD3)
    static let box = dynamic(0xDCDCDC, 0xE5E5E5)
    static let rule = dynamic(0xE4E5EA, 0x373D4F)
    static let nameField = dynamic(0xFFFFFF, 0x000000)
    static let later = dynamic(0xFFFFFF, 0x302F63)
    static let laterBorder = dynamic(0xDCDCDC, 0x5C59A8)
    static let disabled = dynamic(0xE9EBFD, 0x1C1D4F)
    /// Arc's line asking to quit the browser, as captured: outside sRGB.
    static let quit = Color(nsColor: NSColor(displayP3Red: 0.843, green: 0.282, blue: 0.027, alpha: 1))
    /// The bookmark list is white in both appearances.
    static let listRule = Color(nsColor: NSColor(white: 0.9, alpha: 1))
    static let listText = Color(nsColor: NSColor(white: 0.153, alpha: 1))
    static let listAccent = Color(nsColor: NSColor(srgbRed: 0.192, green: 0.22, blue: 0.988, alpha: 1))
    /// Arc's flat tile behind Dia's icon, where the other browsers get a tint of their own icon.
    static let diaTile = Color(nsColor: NSColor(srgbRed: 0.173, green: 0.475, blue: 0.894, alpha: 1))
    /// Arc's tile behind Firefox's icon, by its mean: Arc's is a shade lighter at the top than at the bottom.
    static let firefoxTile = Color(nsColor: NSColor(srgbRed: 0.949, green: 0.639, blue: 0.792, alpha: 1))
    /// The passwords sheet's words, white in Arc's.
    static let title = dynamic(0x212429, 0xFFFFFF)
    /// Arc's `AuthFlow` colours for the passwords target, with the light and dark its asset catalogue gives.
    static let dropTarget = dynamic(0xE0E1FF, 0x191B4C)
    static let dropTargetBorder = dynamic(0x2C33E1, 0x3239FB)
    static let completed = Color(nsColor: NSColor(srgbRed: 0.773, green: 0.898, blue: 0.753, alpha: 1))
    static let completedInk = Color(nsColor: NSColor(srgbRed: 0.243, green: 0.659, blue: 0.18, alpha: 1))
    static let dropTargetError = Color(nsColor: NSColor(srgbRed: 0.788, green: 0.2, blue: 0.2, alpha: 1))
    static let help = Color(nsColor: NSColor(white: 0.518, alpha: 1))
    /// The target's key as captured in Arc's dark sheet: outside sRGB.
    static let key = dynamic(
        color(0x2C33E1), NSColor(displayP3Red: 0.522, green: 0.533, blue: 0.969, alpha: 1))
    static let stepNumber = dynamic(0x2C33E1, 0xFFFFFF)

    private static func color(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color { dynamic(color(light), color(dark)) }

    private static func dynamic(_ light: NSColor, _ dark: NSColor) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            })
    }
}

/// Arc's import sheets show its dialog buttons without the key hints.
struct ImportButton: View {
    let title: String
    var primary = true
    var isEnabled = true
    /// Return for the primary button and Escape for the other.
    var hasKey = true
    let action: () -> Void

    var body: some View {
        DialogButtonView(
            title: title, kind: primary ? .primary : hasKey ? .cancel : .auxiliary, isEnabled: isEnabled,
            fillColor: primary ? (isEnabled ? ImportColor.accent : ImportColor.disabled) : ImportColor.later,
            borderColor: primary ? .clear : ImportColor.laterBorder, showsKeyHint: false, height: 37, action: action)
    }
}

struct ImportCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 14, weight: .medium)).foregroundStyle(ImportColor.note)
                .frame(width: 16, height: 16).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
    }
}

struct ImportRadio: View {
    let isOn: Bool

    var body: some View {
        Circle().fill(.white).frame(width: 18, height: 18)
            .overlay { if isOn { Circle().fill(ImportColor.accent).frame(width: 8, height: 8) } }
            .overlay(
                Circle().strokeBorder(
                    isOn ? ImportColor.accent : Color(nsColor: NSColor(white: 0.75, alpha: 1)), lineWidth: isOn ? 2 : 1)
            )
    }
}

struct ImportCheck: View {
    let isOn: Bool
    var ring = Color(nsColor: NSColor(white: 0.75, alpha: 1))

    var body: some View {
        ZStack {
            Circle().fill(isOn ? ImportColor.listAccent : .white)
            Circle().strokeBorder(isOn ? ImportColor.listAccent : ring, lineWidth: 1.25)
            if isOn { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white) }
        }
        .frame(width: 17, height: 17)
    }
}

/// Arc's first import step: the browsers installed on this Mac, and under the chosen one its profiles, one of
/// which is ticked. Arc itself is among them here.
struct ImportSourceStep: View {
    enum Choice { case arc, profile(ImportSourceProfile) }

    let sources: [ImportSource]
    let engine: any BrowserApplication
    let hasUnfinishedHistory: Bool
    let showUnfinishedHistory: () -> Void
    let dismiss: () -> Void
    let next: (Choice) -> Void

    private enum Card: Hashable { case arc, source(ImportSource) }
    @State private var card: Card?
    @State private var profiles: [ImportSourceProfile] = []
    @State private var profile: ImportSourceProfile?
    @State private var loading: Task<Void, Never>?
    /// Whether the app to quit runs, nil until the workspace has said.
    @State private var isRunning: Bool?

    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 62, height: 62)
                    .padding(.bottom, 1)
                Text("Import from your old browser").font(.system(size: 17, weight: .bold)).frame(height: 21)
                Group {
                    Text("Import everything you need from your old browser to hit the ground running with Ody.")
                    if let blurb { Text(blurb) }
                    if isRunning == true, case .source(let source) = card {
                        Text("Quit \(source.browser.name) to continue importing").foregroundStyle(ImportColor.quit)
                    }
                }
                .font(.system(size: 16)).lineSpacing(4).foregroundStyle(ImportColor.body)
                .frame(width: 258, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                if hasUnfinishedHistory {
                    Button("Retry unfinished history…", action: showUnfinishedHistory).buttonStyle(.link)
                }
            }
            .padding([.leading, .top], 28)

            ScrollView {
                VStack(spacing: 10) {
                    cardView(
                        .arc, name: "Arc",
                        app: NSWorkspace.shared.urlForApplication(withBundleIdentifier: ArcImport.bundleID))
                    ForEach(sources) { cardView(.source($0), name: $0.browser.name, app: $0.app) }
                }
                .frame(maxWidth: .infinity, minHeight: 230)
                .padding(.vertical, 17)
            }
            .frame(width: 258, height: 264)
            .offset(x: 294, y: 90)

            ImportCloseButton(action: dismiss).offset(x: 536, y: 28)

            HStack(spacing: 7) {
                ImportButton(title: "Maybe Later", primary: false, action: dismiss)
                ImportButton(title: "Next", isEnabled: choice != nil) { if let choice { next(choice) } }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(28)
        }
        .frame(width: 580, height: 454)
        .background(ImportColor.sheet)
        // As Arc, which looks on this step only.
        .task(id: appToQuit) {
            guard let appToQuit else { return }
            for await running in WorkspaceClient.isApplicationRunning(appToQuit) { isRunning = running }
        }
    }

    private var appToQuit: String? {
        if case .source(let source) = card { source.browser.appToQuit } else { nil }
    }

    private var choice: Choice? {
        switch card {
        case .arc: .arc
        case .source: appToQuit == nil || isRunning == false ? profile.map(Choice.profile) : nil
        case nil: nil
        }
    }

    private var blurb: String? {
        switch card {
        case .arc: "We can import your Spaces, Favorites, tabs and history from Arc."
        case .source(let source):
            switch source.browser {
            case .safari: "We can import your history, passwords, and bookmarks from Safari."
            case .firefox: "We can import your history, autocomplete data, and bookmarks from Firefox."
            case .chrome, .edge, .brave, .dia: "We can import your history and bookmarks from \(source.browser.name)."
            }
        case nil: nil
        }
    }

    @ViewBuilder private func cardView(_ value: Card, name: String, app: URL?) -> some View {
        let isOn = card == value
        let icon = app.map { NSWorkspace.shared.icon(forFile: $0.path) }
        Button {
            select(value)
        } label: {
            HStack(spacing: 0) {
                ImportRadio(isOn: isOn).padding(.leading, 15)
                Text(name.uppercased()).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ImportColor.cardText).frame(maxWidth: .infinity)
                ZStack {
                    switch value {
                    case .source(let source) where source.browser == .dia: ImportColor.diaTile
                    case .source(let source) where source.browser == .firefox: ImportColor.firefoxTile
                    default: Color(nsColor: icon?.averageColor ?? .gray).opacity(0.55)
                    }
                    if let icon { Image(nsImage: icon).resizable().frame(width: 24, height: 24) }
                }
                .frame(width: 50)
            }
            .frame(width: 175, height: 48)
            .background(ImportColor.card)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(isOn ? ImportColor.accent : ImportColor.cardBorder, lineWidth: isOn ? 2 : 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // As Arc: the chosen card is drawn larger in its place, 182 pt wide for 175.
        .scaleEffect(isOn ? 1.04 : 1)
        .accessibilityLabel(name.uppercased())
        .accessibilityAddTraits(isOn ? .isSelected : [])
        // As Arc: a browser with one profile lists none, and its card is the choice.
        if isOn, profiles.count > 1 {
            VStack(spacing: 0) {
                ForEach(Array(profiles.enumerated()), id: \.offset) { index, item in
                    if index > 0 { ImportColor.rule.frame(height: 1) }
                    Button {
                        profile = item
                    } label: {
                        HStack(spacing: 11) {
                            ImportCheck(isOn: profile == item)
                            Text(item.label)
                                .font(.system(size: 13, weight: .medium)).foregroundStyle(ImportColor.note)
                                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 15).frame(height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(profile == item ? .isSelected : [])
                }
            }
            .frame(width: 152)
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(ImportColor.box))
        }
    }

    private func select(_ value: Card) {
        guard card != value else { return }
        card = value
        profiles = []
        profile = nil
        isRunning = nil
        loading?.cancel()
        guard case .source(let source) = value else { return }
        loading = Task {
            let found = await engine.importSourceProfiles(of: source)
            guard !Task.isCancelled else { return }
            profiles = found
            profile = found.first
        }
    }
}

/// Arc's steps after the browser is chosen: the destination, the bookmark picker, and for Safari its passwords.
/// Like Arc it shows no result when everything came over. Ody's own: what failed is named before the sheet closes
/// or goes on to the passwords.
struct SourceImportView: View {
    let source: ImportSourceProfile
    let store: SidebarStore
    let engine: any BrowserApplication
    let currentSpace: () -> UUID?
    let dismiss: () -> Void
    /// Closes the sheet as `dismiss` and shows Arc's toast.
    let succeed: () -> Void
    let open: (UUID) -> Void
    @Binding var progress: String?

    private enum Step { case destination, bookmarks, failed, passwords }
    @State private var step = Step.destination
    @State private var plan: SourceImport
    /// Arc starts with no destination chosen.
    @State private var hasChosen = false
    @State private var result: SourceImport.Result?
    @State private var chosen: Set<UUID> = []
    @State private var error: String?
    @FocusState private var isNaming: Bool

    init(
        source: ImportSourceProfile, store: SidebarStore, engine: any BrowserApplication,
        currentSpace: @escaping () -> UUID?, dismiss: @escaping () -> Void, succeed: @escaping () -> Void,
        open: @escaping (UUID) -> Void, progress: Binding<String?>
    ) {
        self.source = source
        self.store = store
        self.engine = engine
        self.currentSpace = currentSpace
        self.dismiss = dismiss
        self.succeed = succeed
        self.open = open
        _progress = progress
        _plan = State(initialValue: SourceImport(source: source))
    }

    private var existing: [ProfileState] { store.importDestinations(in: engine) }
    private var name: String { source.browser.name }

    var body: some View {
        switch step {
        case .destination: destination
        case .bookmarks: bookmarks
        case .failed: failed
        case .passwords: passwords
        }
    }

    /// As Arc: Safari's import goes on to its passwords, after the picker or with none, and the others end.
    private func end() {
        if source.browser == .safari { step = .passwords } else { dismiss() }
    }

    /// As Arc, the toast follows Done and Maybe Later. Ody's own: none when something didn't come or macOS kept it
    /// from the importer, and none after ✕. Arc's toast window flashed after an import that brought nothing too;
    /// its words then weren't read.
    @ViewBuilder private var passwords: some View {
        if let result {
            SafariPasswordsView(
                importPasswords: { await result.importingPasswords(from: $0, store: store, engine: engine) },
                dismiss: dismiss, done: result.failed.isEmpty ? succeed : dismiss)
        }
    }

    private var destination: some View {
        let rows = min(existing.count, 6)
        let isNew = hasChosen && plan.destination == nil
        let problem = hasChosen ? plan.problem(existing: existing) : nil
        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Which Ody Profile should we import to?").font(.system(size: 17, weight: .bold))
                    .frame(height: 21)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(existing) { profile in
                            radioRow(profile.name, isOn: hasChosen && plan.destination == profile.id) {
                                hasChosen = true
                                plan.destination = profile.id
                            }
                            .frame(height: 46)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(width: 524, height: CGFloat(rows) * 46 + 8)
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(ImportColor.box))
                .padding(.top, 24)

                HStack(spacing: 0) {
                    radioRow(isNew ? "New Profile:" : "Create a New Profile", isOn: isNew) {
                        hasChosen = true
                        plan.destination = nil
                        isNaming = true
                    }
                    .fixedSize()
                    if isNew {
                        TextField("Personal", text: $plan.newName)
                            .textFieldStyle(.plain).font(.system(size: 14)).focused($isNaming)
                            .padding(.horizontal, 12).frame(height: 48)
                            .background(ImportColor.nameField, in: RoundedRectangle(cornerRadius: 10))
                            .padding(.leading, 1).padding(.trailing, 31)
                    }
                    Spacer(minLength: 0)
                }
                .frame(width: 524, height: 79)
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(ImportColor.box))
                .padding(.top, 8)

                HStack {
                    Group {
                        if let error {
                            Text(error).foregroundStyle(DialogColor.error)
                        } else if isNew, !plan.trimmedName.isEmpty {
                            if let problem {
                                Text(problem).foregroundStyle(DialogColor.error)
                            } else {
                                Text(
                                    "This will create a new Space and assign your **\(plan.trimmedName)** Profile to it."
                                )
                                .foregroundStyle(ImportColor.note)
                            }
                        }
                    }
                    .font(.system(size: 13.5)).lineLimit(2)
                    Spacer()
                    ImportButton(title: "Import", isEnabled: hasChosen && problem == nil) { start() }
                }
                .frame(width: 524, height: 37)
                .padding(.top, 24)
            }
            .padding(.leading, 28).padding(.top, 61)

            ImportCloseButton(action: dismiss).offset(x: 536, y: 28)
        }
        .frame(width: 580, height: 289 + CGFloat(rows) * 46, alignment: .topLeading)
        .background(ImportColor.sheet)
    }

    private func radioRow(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 24) {
                ImportRadio(isOn: isOn)
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(ImportColor.note)
                Spacer(minLength: 0)
            }
            .padding(.leading, 17).frame(maxHeight: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func start() {
        guard progress == nil else { return }
        progress = "Now importing… Sit tight!"
        error = nil
        Task {
            defer { progress = nil }
            do {
                let result = try await plan.apply(to: store, engine: engine, currentSpace: currentSpace(), show: open)
                self.result = result
                // As Arc: bookmarks the importer was kept from get the picker too, with nothing in it.
                if !result.bookmarks.isEmpty || result.unreadable.contains(.bookmarks) {
                    step = .bookmarks
                } else if result.status == .allSucceeded {
                    end()
                } else {
                    step = .failed
                }
            } catch { self.error = error.localizedDescription }
        }
    }

    @ViewBuilder private var bookmarks: some View {
        if let result {
            let all = Set(result.bookmarks.flatMap(\.ids))
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Bookmarks get an upgrade.").font(.system(size: 17, weight: .bold)).frame(height: 21)
                    Text(
                        "Choose which bookmarks to bring along. We say, keep the ones you visit every day and let go of the rest."
                    )
                    .font(.system(size: 16)).lineSpacing(4).foregroundStyle(ImportColor.body)
                    .frame(width: 367, height: 65, alignment: .topLeading)
                    ScrollView {
                        VStack(spacing: 0) {
                            // As Arc: the row is there once an import ended, over nothing too. One that Firefox's
                            // lock stopped never ends there, and its list stays bare.
                            if !all.isEmpty || source.browser != .firefox {
                                BookmarkRow(
                                    title: "Select All", isOn: !all.isEmpty && chosen == all, isSelectAll: true,
                                    hasRule: !all.isEmpty
                                ) {
                                    chosen = chosen == all ? [] : all
                                }
                            }
                            BookmarkRows(items: result.bookmarks, depth: 0, chosen: $chosen)
                        }
                        .padding(.vertical, 10)
                    }
                    .frame(width: 384, height: 364)
                    .background(.white, in: RoundedRectangle(cornerRadius: 10))
                }
                .padding(.leading, 28).padding(.top, 61)

                ImportCloseButton(action: dismiss).offset(x: 396, y: 28)

                HStack(spacing: 7) {
                    if let error {
                        Text(error).font(.system(size: 13)).foregroundStyle(DialogColor.error).lineLimit(2)
                        Spacer(minLength: 8)
                    }
                    ImportButton(title: "Maybe Later", primary: false) { finish(result, pinning: []) }
                    ImportButton(title: "Next", isEnabled: !chosen.isEmpty) { finish(result, pinning: chosen) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(28)
            }
            .frame(width: 440, height: 635)
            .background(ImportColor.sheet)
        }
    }

    private func finish(_ result: SourceImport.Result, pinning chosen: Set<UUID>) {
        guard progress == nil else { return }
        progress = "Now importing… Sit tight!"
        error = nil
        Task {
            defer { progress = nil }
            guard await result.pin(chosen, in: store, engine: engine) else {
                error = "That Profile has no Space left. Add one, then choose Next again."
                return
            }
            if result.status == .allSucceeded { end() } else { step = .failed }
        }
    }

    private func retry(_ previous: SourceImport.Result) {
        guard progress == nil else { return }
        progress = "Now importing… Sit tight!"
        Task {
            defer { progress = nil }
            let result = await previous.retrying(in: store, engine: engine)
            self.result = result
            if previous.failed.contains(.bookmarks), !result.failed.contains(.bookmarks), !result.bookmarks.isEmpty {
                chosen = []
                step = .bookmarks
            } else if result.status == .allSucceeded {
                end()
            }
        }
    }

    @ViewBuilder private var failed: some View {
        if let result {
            VStack(alignment: .leading, spacing: 18) {
                DialogIcon(systemName: "exclamationmark.triangle.fill")
                DialogText(
                    title: result.status == .allFailed
                        ? "We weren’t able to import your data. Please try again!"
                        : "Only some of your data imported. Please try again!",
                    message:
                        "Check that the \(name) Profile is still on this Mac. Try Again brings only what didn’t come over."
                )
                HStack(spacing: 7) {
                    Spacer()
                    ImportButton(title: "Done", primary: false, action: end)
                    ImportButton(title: "Try Again") { retry(result) }
                }
            }
            .padding(28)
            .frame(width: 440, alignment: .leading)
        }
    }
}

private struct BookmarkRows: View {
    let items: [BrowserImport.Item]
    let depth: Int
    var ancestors: [UUID] = []
    /// As Arc's list: no rule under its last row.
    var endsList = true
    @Binding var chosen: Set<UUID>

    var body: some View {
        ForEach(items) { item in
            let isLast = endsList && item.id == items.last?.id
            switch item.kind {
            case .tab(let tab):
                BookmarkRow(
                    title: tab.displayTitle, isOn: chosen.contains(item.id), indent: CGFloat(depth) * 12,
                    hasRule: !isLast
                ) {
                    toggle(item)
                }
                .help(tab.url?.absoluteString ?? "")
            case .folder(let folder):
                BookmarkFolderRows(
                    item: item, title: folder.displayTitle, depth: depth, ancestors: ancestors, endsList: isLast,
                    chosen: $chosen
                ) { toggle(item) }
            case .splitView, .container: EmptyView()
            }
        }
    }

    /// As Arc: a folder's box ticks the rows under it, and ticking them one by one leaves the folder's own box
    /// unticked. Ody's own, unseen in Arc: unticking a row unticks the folders above it, so what shows ticked is
    /// what gets pinned.
    private func toggle(_ item: BrowserImport.Item) {
        if chosen.contains(item.id) {
            chosen.subtract(item.ids + ancestors)
        } else {
            chosen.formUnion(item.ids)
        }
    }
}

/// As seen in Arc, a folder of the first level is open. Ody's own: a folder's name opens and closes it, where
/// Arc's picker ends at the second level, with a folder there as one closed row.
private struct BookmarkFolderRows: View {
    let item: BrowserImport.Item
    let title: String
    let depth: Int
    let ancestors: [UUID]
    let endsList: Bool
    @Binding var chosen: Set<UUID>
    let toggle: () -> Void
    @State private var isOpen: Bool

    init(
        item: BrowserImport.Item, title: String, depth: Int, ancestors: [UUID], endsList: Bool,
        chosen: Binding<Set<UUID>>, toggle: @escaping () -> Void
    ) {
        self.item = item
        self.title = title
        self.depth = depth
        self.ancestors = ancestors
        self.endsList = endsList
        _chosen = chosen
        self.toggle = toggle
        _isOpen = State(initialValue: depth == 0)
    }

    var body: some View {
        let showsRows = isOpen && !item.children.isEmpty
        BookmarkRow(
            title: title, isOn: chosen.contains(item.id), indent: CGFloat(depth) * 10,
            hasRule: !endsList || showsRows, isOpen: isOpen, open: { isOpen.toggle() }, toggle: toggle)
        if showsRows {
            BookmarkRows(
                items: item.children, depth: depth + 1, ancestors: ancestors + [item.id], endsList: endsList,
                chosen: $chosen)
        }
    }
}

private struct BookmarkRow: View {
    let title: String
    let isOn: Bool
    var isSelectAll = false
    var indent: CGFloat = 0
    var hasRule = true
    /// Nil for a bookmark.
    var isOpen: Bool?
    var open: (() -> Void)?
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button(action: toggle) {
                ImportCheck(isOn: isOn, ring: ImportColor.listAccent).padding(.leading, 17).padding(.bottom, 12)
                    .frame(width: 44.5, height: 40, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(isOn ? "1" : "0")
            .accessibilityAddTraits(.isToggle)
            Button(action: open ?? toggle) {
                HStack(spacing: 6) {
                    if let isOpen {
                        Image(systemName: isOpen ? "folder" : "folder.fill")
                            .font(.system(size: 14)).foregroundStyle(ImportColor.listAccent).frame(width: 19)
                    }
                    Text(title)
                        .font(.system(size: 15, weight: isSelectAll ? .semibold : .regular))
                        .foregroundStyle(isSelectAll ? ImportColor.listAccent : ImportColor.listText)
                        .lineLimit(2).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                // As Arc's rows: what a row holds sits 6 pt above its middle.
                .padding(.top, 4).padding(.bottom, 16).frame(minHeight: 40).contentShape(Rectangle())
                .overlay(alignment: .bottom) { if hasRule { ImportColor.listRule.frame(height: 1) } }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isOpen == true ? "Collapse \(title)" : "Expand \(title)")
            .accessibilityHidden(isOpen == nil)
            .padding(.leading, indent).padding(.trailing, 16)
        }
    }
}

extension NSImage {
    /// The icon's mean colour, for the tile Arc tints behind a browser's icon.
    fileprivate var averageColor: NSColor? {
        guard
            let pixel = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 4, bitsPerPixel: 32),
            let context = NSGraphicsContext(bitmapImageRep: pixel)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        draw(in: NSRect(x: 0, y: 0, width: 1, height: 1))
        NSGraphicsContext.restoreGraphicsState()
        return pixel.colorAt(x: 0, y: 0)?.withAlphaComponent(1)
    }
}
