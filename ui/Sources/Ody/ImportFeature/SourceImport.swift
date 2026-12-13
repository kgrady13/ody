import DevKit
import Foundation

extension ImportSource.Browser {
    var name: String {
        switch self {
        case .chrome: "Chrome"
        case .edge: "Edge"
        case .brave: "Brave"
        }
    }

    /// The folder ArcCore's importer names for a source's bookmarks, which is the pinned folder's title too.
    var bookmarksFolder: String { "Imported From \(name)" }
}

/// One profile of another browser on its way into an Ody profile, as Arc's `ImportProfile`.
struct SourceImport {
    /// As Arc's `ImportCategoriesStatus`.
    enum Status { case allSucceeded, someSucceeded, allFailed }

    struct Result {
        let source: ImportSourceProfile
        let destination: UUID
        let space: UUID
        let status: Status
        var bookmarks: [BrowserImport.Item] = []
    }

    let source: ImportSourceProfile
    var destination: UUID?
    var newName = ""

    var trimmedName: String { newName.trimmingCharacters(in: .whitespacesAndNewlines) }

    init(source: ImportSourceProfile, existing: [ProfileState]) {
        self.source = source
        let names = Set(existing.map(\.name)).union(ProfileName.reserved)
        let base = String(source.name.prefix(480))
        var name = base
        var suffix = 2
        while names.contains(name) {
            name = "\(base) (\(suffix))"
            suffix += 1
        }
        newName = name
    }

    func problem(existing: [ProfileState]) -> String? {
        if let destination {
            return existing.contains { $0.id == destination } ? nil : "Choose an available Profile."
        }
        let name = trimmedName
        guard !name.isEmpty, name.count <= 500, !name.contains(where: \.isNewline), !ProfileName.reserved.contains(name)
        else { return "Enter a valid name for the new Profile." }
        return existing.contains { $0.name == name } ? "Give the new Profile a unique name." : nil
    }

    /// As Arc: a new Profile gets a new Space. Ody's own, where Arc's choice is unknown: an existing Profile keeps
    /// its Spaces, and the bookmarks go to `currentSpace` if it is one of them, else to its first.
    @MainActor
    func apply(to store: SidebarStore, engine: any BrowserApplication, currentSpace: UUID?) async throws -> Result {
        guard store.canImport else { throw ImportError.save }
        guard problem(existing: store.importDestinations(in: engine)) == nil else { throw ImportError.destination }
        let id = destination ?? UUID()
        try store.importProfiles.reserve(destination == nil ? [id] : [])
        let history = source.supportedCategories.intersection([.recentHistory, .notRecentHistory])
        let job =
            history.isEmpty
            ? nil : ImportHistory.Job(profile: source, destination: id, name: source.name, categories: history)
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
            }
        } catch {
            if !store.quitting {
                do { try store.importProfiles.rollback(keeping: store.state) } catch { throw ImportError.cleanup }
            }
            throw error
        }

        let context = engine.browserContext(id: id)
        // The bookmark store only stages an import, so what an earlier one left is not this one's.
        if source.supportedCategories.contains(.bookmarks) { context.clearBookmarks() }
        let finished = await store.importHistory.run(
            source.supportedCategories, from: source, to: id, job: job, engine: engine)
        var result = Result(
            source: source, destination: id, space: space,
            status: finished == source.supportedCategories
                ? .allSucceeded : finished.isEmpty ? .allFailed : .someSucceeded)
        if finished.contains(.bookmarks) {
            result.bookmarks = await context.importedBookmarksTree()
                // The engine puts what was outside the bookmarks bar in a folder of its own.
                .flatMap { $0.isFolder && $0.title == source.browser.bookmarksFolder ? $0.children : [$0] }
                .compactMap(BrowserImport.Item.init(bookmark:))
        }
        return result
    }
}

extension SourceImport.Result {
    /// The chosen bookmarks as a pinned folder at the top of the Space, as Arc, with the icons the import brought.
    /// The engine drops a bookmark's icon with the bookmark, so they are read before its store is emptied.
    @MainActor
    func pin(_ chosen: Set<UUID>, in store: SidebarStore, engine: any BrowserApplication) async {
        let context = engine.browserContext(id: destination)
        let items = bookmarks.compactMap { $0.keeping(chosen) }
        if !items.isEmpty {
            store.edit { state in
                guard let root = state.space(space)?.pinnedRootID else { return }
                let folder = SidebarFolder(id: UUID(), title: source.browser.bookmarksFolder)
                state.tree.insert(SidebarItem(id: folder.id, kind: .folder(folder)), into: root, at: 0)
                for item in items { item.append(to: folder.id, in: &state.tree) }
            }
            for tab in items.flatMap(\.tabs) {
                guard let url = tab.url, let icon = await context.favicon(forPageAt: url) else { continue }
                store.setSavedFavicon(tab.id, icon)
            }
        }
        context.clearBookmarks()
    }
}

extension BrowserImport.Item {
    init?(bookmark: BookmarkTreeNode) {
        if bookmark.isFolder {
            let folder = SidebarFolder(id: UUID(), title: bookmark.title)
            self.init(
                id: folder.id, kind: .folder(folder), children: bookmark.children.compactMap(Self.init(bookmark:)))
        } else if let url = bookmark.url, let tab = Self.tab(url.absoluteString, title: bookmark.title) {
            self = tab
        } else {
            return nil
        }
    }

    var ids: [UUID] { [id] + children.flatMap(\.ids) }

    var tabs: [SidebarTab] {
        if case .tab(let tab) = kind { return [tab] }
        return children.flatMap(\.tabs)
    }

    /// The item with the chosen ones under it, nil when nothing of it is left.
    func keeping(_ chosen: Set<UUID>) -> Self? {
        guard case .folder = kind else { return chosen.contains(id) ? self : nil }
        let kept = children.compactMap { $0.keeping(chosen) }
        guard !kept.isEmpty || (children.isEmpty && chosen.contains(id)) else { return nil }
        var item = self
        item.children = kept
        return item
    }
}
