import DevKit
import Foundation

extension ImportSource.Browser {
    var name: String {
        switch self {
        case .chrome: "Chrome"
        case .firefox: "Firefox"
        case .safari: "Safari"
        case .edge: "Edge"
        case .brave: "Brave"
        case .dia: "Dia"
        }
    }

    /// As Arc: the bundle identifier of the app that has to be quit before its import, if it has.
    var appToQuit: String? {
        switch self {
        case .safari: "com.apple.Safari"
        case .firefox: "org.mozilla.firefox"
        case .chrome, .edge, .brave, .dia: nil
        }
    }
}

extension ImportSourceProfile {
    /// As Arc's rows: a Chromium-family profile with its account, a Firefox one as "Profile (‹name›)".
    var label: String {
        browser == .firefox ? "Profile (\(name))" : accountName.isEmpty ? name : "\(name) (\(accountName))"
    }
}

/// One profile of another browser on its way into an Ody profile, as Arc's `ImportProfile`.
struct SourceImport {
    /// As Arc's `ImportCategoriesStatus`.
    enum Status { case allSucceeded, someSucceeded, allFailed }

    struct Result {
        let source: ImportSourceProfile
        let destination: UUID
        let space: UUID
        /// The categories still to come over.
        var failed: ImportCategories
        /// Those of them the importer was kept from: a file of Safari's by macOS, a Firefox profile by Firefox
        /// running. Ody's own: such history stays pending, so the first sheet's retry can bring it once the app has
        /// Full Disk Access or Firefox is quit.
        var unreadable: ImportCategories = []
        /// The engine's folder for this import, named after its source, and the source's root folders in it.
        var folder = ""
        var bookmarks: [BrowserImport.Item] = []

        /// As Arc, which shows no error for what the importer was kept from: that alone is no failure.
        var status: Status {
            failed.subtracting(unreadable).isEmpty
                ? .allSucceeded : failed == source.supportedCategories ? .allFailed : .someSucceeded
        }
    }

    let source: ImportSourceProfile
    var destination: UUID?
    var newName = ""

    var trimmedName: String { newName.trimmingCharacters(in: .whitespacesAndNewlines) }

    func problem(existing: [ProfileState]) -> String? {
        if let destination {
            return existing.contains { $0.id == destination } ? nil : "Choose an available Profile."
        }
        let name = trimmedName
        guard !name.isEmpty, name.count <= 500, !name.contains(where: \.isNewline), !ProfileName.reserved.contains(name)
        else { return "Enter a valid name for the new Profile." }
        return existing.contains { $0.name == name } ? "Give the new Profile a unique name." : nil
    }

    /// As Arc: a new Profile gets a new Space, which `show` brings up at once, and an existing one gets its bookmarks
    /// in the Space the window shows. Ody's own, where Arc was not observed: if that Space is on another Profile,
    /// they go to the destination's first Space.
    @MainActor
    func apply(
        to store: SidebarStore, engine: any BrowserApplication, currentSpace: UUID?, show: (UUID) -> Void
    ) async throws -> Result {
        guard store.canImport else { throw ImportError.save }
        guard problem(existing: store.importDestinations(in: engine)) == nil else { throw ImportError.destination }
        let id = destination ?? UUID()
        try store.importProfiles.reserve(destination == nil ? [id] : [])
        let history = source.supportedCategories.intersection([.recentHistory, .notRecentHistory])
        // The engine gives Firefox's only profile no name.
        let name = source.name.isEmpty ? source.browser.name : source.name
        let job =
            history.isEmpty ? nil : ImportHistory.Job(profile: source, destination: id, name: name, categories: history)
        let space: UUID
        do {
            if destination == nil {
                guard await engine.createBrowserContext(id: id, userVisibleName: trimmedName) else {
                    throw ImportError.profile
                }
            }
            var state = store.state
            let spaces = state.spaces.filter { $0.profileID == id }
            if let existing = spaces.first(where: { $0.id == currentSpace }) ?? spaces.first {
                space = existing.id
                do { if let job { try store.importHistory.add(job) } } catch { throw ImportError.save }
            } else {
                if state.profile(id) == nil { state.addProfile(id) }
                space = state.addSpace(name: "Space \(state.spaces.count + 1)", profileID: id).id
                try store.commitImport(state, history: job.map { [$0] } ?? [], firstSpace: space)
            }
            if destination == nil {
                SiteSearchMigrations.seed(engine.browserContext(id: id))
                store.didCreateProfile(id)
                show(space)
            }
        } catch {
            if !store.quitting {
                do { try store.importProfiles.rollback(keeping: store.state) } catch { throw ImportError.cleanup }
            }
            throw error
        }

        return await Result(source: source, destination: id, space: space, failed: source.supportedCategories)
            .importing(job: job, store: store, engine: engine)
    }
}

extension SourceImport.Result {
    @MainActor
    fileprivate func importing(
        job: ImportHistory.Job?, store: SidebarStore, engine: any BrowserApplication
    ) async -> Self {
        let context = engine.browserContext(id: destination)
        // As Arc: the engine's bookmark store is emptied before an import, and keeps it after.
        if failed.contains(.bookmarks) { context.clearBookmarks() }
        let (finished, unreadable) = await store.importHistory.run(
            failed, from: source, to: destination, job: job, engine: engine)
        var result = self
        result.failed.subtract(finished)
        result.unreadable = unreadable
        if finished.contains(.bookmarks), let folder = await context.importedBookmarksTree().first(where: \.isFolder) {
            result.folder = folder.title
            result.bookmarks = folder.children.flatMap { BrowserImport.Item.bookmarks($0, depth: 1) }
        }
        return result
    }

    /// Ody's own: a second go brings only what failed, since the engine would add history that came a second time.
    @MainActor
    func retrying(in store: SidebarStore, engine: any BrowserApplication) async -> Self {
        guard store.canImport, store.importDestinations(in: engine).contains(where: { $0.id == destination }) else {
            return self
        }
        let job = store.importHistory.pending.first { $0.profile == source && $0.destination == destination }
        return await importing(job: job, store: store, engine: engine)
    }

    /// Ody's own: none for a Profile deleted in another window under the sheet, which the engine would make anew.
    @MainActor
    func importingPasswords(
        from file: URL, store: SidebarStore, engine: any BrowserApplication
    ) async -> PasswordsImportResult {
        guard store.canImport, store.importDestinations(in: engine).contains(where: { $0.id == destination }) else {
            return .profileUnavailable
        }
        return await engine.browserContext(id: destination).importPasswords(from: file)
    }

    /// As Arc: the ticked bookmarks in a pinned folder at the top of the Space, titled as the engine's folder. They
    /// get the icons the import brought.
    /// False when no Space of the destination is left to hold them: other windows stay usable under the picker.
    @MainActor
    func pin(_ chosen: Set<UUID>, in store: SidebarStore, engine: any BrowserApplication) async -> Bool {
        let items = BrowserImport.Item.pinned(bookmarks, chosen: chosen)
        guard !items.isEmpty else { return true }
        let spaces = store.state.spaces.filter { $0.profileID == destination }
        guard let root = (spaces.first { $0.id == space } ?? spaces.first)?.pinnedRootID else { return false }
        store.edit { state in
            let pinned = SidebarFolder(id: UUID(), title: folder)
            state.tree.insert(SidebarItem(id: pinned.id, kind: .folder(pinned)), into: root, at: 0)
            for item in items { item.append(to: pinned.id, in: &state.tree) }
        }
        let context = engine.browserContext(id: destination)
        for tab in items.flatMap(\.tabs) {
            guard let url = tab.url, let icon = await context.favicon(forPageAt: url) else { continue }
            store.setSavedFavicon(tab.id, icon)
        }
        return true
    }
}

extension BrowserImport.Item {
    /// As the Arc import: a folder past the sidebar's depth gives way to what it holds. `depth` counts the pinned
    /// folder above it.
    static func bookmarks(_ node: BookmarkTreeNode, depth: Int) -> [Self] {
        guard node.isFolder else {
            return node.url.flatMap { tab($0.absoluteString, title: node.title) }.map { [$0] } ?? []
        }
        let children = node.children.flatMap { bookmarks($0, depth: depth + 1) }
        guard depth < SidebarState.maxFolderDepth else { return children }
        let folder = SidebarFolder(id: UUID(), title: node.title)
        return [Self(id: folder.id, kind: .folder(folder), children: children)]
    }

    var ids: [UUID] { [id] + children.flatMap(\.ids) }

    var tabs: [SidebarTab] {
        if case .tab(let tab) = kind { return [tab] }
        return children.flatMap(\.tabs)
    }

    /// Arc's rule for what a tick pins: a ticked row whole and at its own level, a source's root folder too, then
    /// what is ticked inside each unticked folder, lifted to that folder's level.
    static func pinned(_ items: [Self], chosen: Set<UUID>) -> [Self] {
        items.filter { chosen.contains($0.id) }
            + items.filter { !chosen.contains($0.id) }.flatMap { pinned($0.children, chosen: chosen) }
    }
}
