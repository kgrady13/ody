import DevKit
import Foundation

struct BrowserImport {
    struct Item: Identifiable {
        let id: UUID
        let kind: SidebarItem.Kind
        var children: [Item] = []

        static func tab(
            _ address: String, title: String, customTitle: String? = nil, icon: String? = nil,
            muteStatus: SidebarTab.MuteStatus? = nil
        ) -> Item? {
            guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased()),
                url.host?.isEmpty == false, url.user == nil, url.password == nil
            else { return nil }
            let tab = SidebarTab(
                id: UUID(), title: title, url: url, customTitle: customTitle, icon: icon, muteStatus: muteStatus)
            return Item(id: tab.id, kind: .tab(tab))
        }

        var tabCount: Int {
            if case .tab = kind { return 1 }
            return children.reduce(0) { $0 + $1.tabCount }
        }

        func append(to parent: UUID, in tree: inout SidebarTree) {
            tree.append(SidebarItem(id: id, kind: kind), to: parent)
            for child in children { child.append(to: id, in: &tree) }
        }
    }

    struct Profile: Identifiable {
        let id = UUID()
        let name: String
        var favorites: [Item] = []
        var history: ArcImport.History?
        var destination: UUID?
        var newName = ""

        var trimmedName: String { newName.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    struct Space: Identifiable {
        let id: String
        let profile: UUID
        let name: String
        var icon: String?
        var theme: WindowTheme?
        var pinned: [Item] = []
        var unpinned: [Item] = []
    }

    var profiles: [Profile] = []
    var spaces: [Space] = []
    var skipped = 0
    var hasLiveFolders = false
    var selected: Set<String> = []
    var includeFavorites = true
    var includeUnpinned = true
    var includeHistory = true

    var selectedSpaces: [Space] { spaces.filter { selected.contains($0.id) } }
    var selectedProfiles: [Profile] {
        let ids = Set(selectedSpaces.map(\.profile))
        return profiles.filter { ids.contains($0.id) }
    }

    var tabCount: Int {
        var total = 0
        for space in selectedSpaces {
            for item in space.pinned { total += item.tabCount }
            if includeUnpinned { for item in space.unpinned { total += item.tabCount } }
        }
        if includeFavorites {
            for profile in selectedProfiles { for item in profile.favorites { total += item.tabCount } }
        }
        return total
    }

    mutating func prepare(existing: [ProfileState], imported: Set<String>) {
        selected = Set(spaces.map(\.id)).subtracting(imported)
        var names = Set(existing.map(\.name)).union(ProfileName.reserved)
        for index in profiles.indices {
            let base = String(profiles[index].name.prefix(480))
            var name = base
            var suffix = 2
            while !names.insert(name).inserted {
                name = "\(base) (\(suffix))"
                suffix += 1
            }
            profiles[index].newName = name
        }
    }

    func problem(existing: [ProfileState]) -> String? {
        var names = Set(existing.map(\.name))
        var destinations = Set<UUID>()
        for profile in selectedProfiles {
            if let destination = profile.destination {
                guard existing.contains(where: { $0.id == destination }) else { return "Choose an available Profile." }
                guard destinations.insert(destination).inserted else {
                    return "Choose a separate destination for each Profile."
                }
            } else {
                let name = profile.trimmedName
                guard !name.isEmpty, name.count <= 500, !name.contains(where: \.isNewline),
                    !ProfileName.reserved.contains(name)
                else {
                    return "Enter a valid name for each new Profile."
                }
                guard names.insert(name).inserted else { return "Give each new Profile a unique name." }
            }
        }
        return nil
    }

    struct Result {
        var firstSpace: UUID?
        var history: [ImportHistory.Job] = []
        var addedPages: Int?

        // History belongs to the engine. Only start after the sidebar commits, and retry just the failed profiles.
        @MainActor
        func importingHistory(to store: SidebarStore, engine: any BrowserApplication) async -> Self {
            var result = self
            result.history = []
            for job in history {
                do {
                    guard store.canImport, store.importHistory.pending.contains(where: { $0.id == job.id }),
                        store.importDestinations(in: engine).contains(where: { $0.id == job.destination })
                    else { throw ImportError.history }
                    try await job.source.read(through: job.requestedAt) { pages in
                        guard store.canImport, store.state.profile(job.destination) != nil,
                            let count = await engine.browserContext(id: job.destination).importHistory(pages)
                        else { throw ImportError.history }
                        result.addedPages = (result.addedPages ?? 0) + count
                    }
                    try store.importHistory.remove([job])
                    if result.addedPages == nil { result.addedPages = 0 }
                } catch {
                    result.history.append(job)
                }
            }
            return result
        }
    }

    @MainActor
    func apply(to store: SidebarStore, engine: any BrowserApplication) async throws -> Result {
        guard store.canImport else { throw ImportError.save }
        guard !selectedSpaces.isEmpty, problem(existing: store.importDestinations(in: engine)) == nil else {
            throw ImportError.destination
        }
        let destinations = selectedProfiles.map { (source: $0, id: $0.destination ?? UUID()) }
        let newProfiles = destinations.filter { $0.source.destination == nil }
        try store.importProfiles.reserve(newProfiles.map(\.id))
        do {
            for (profile, id) in newProfiles {
                guard await engine.createBrowserContext(id: id, userVisibleName: profile.trimmedName) else {
                    throw ImportError.profile
                }
            }
            var state = store.state
            var available = Set(engine.allProfiles() + [SidebarProfile.defaultID])
            if !engine.listsEveryProfile { available.formUnion(state.profiles.map(\.id)) }
            var mapping: [UUID: UUID] = [:]
            for (profile, id) in destinations {
                guard available.contains(id) else { throw ImportError.destination }
                mapping[profile.id] = id
                // Restoring a sidebar leaves its newer Profiles in the engine without a Favorites root.
                let destination = state.profile(id) ?? state.addProfile(id)
                if includeFavorites {
                    for item in profile.favorites { item.append(to: destination.favoritesRootID, in: &state.tree) }
                }
            }
            let firstIndex = state.spaces.count
            for source in selectedSpaces {
                guard let id = mapping[source.profile] else { throw ImportError.destination }
                let space = state.addSpace(
                    name: source.name, profileID: id, icon: source.icon, theme: source.theme,
                    importedFrom: source.id)
                if let root = space.pinnedRootID {
                    for item in source.pinned { item.append(to: root, in: &state.tree) }
                }
                if includeUnpinned {
                    for item in source.unpinned { item.append(to: space.unpinnedRootID, in: &state.tree) }
                }
            }
            let firstSpace = state.spaces[firstIndex].id
            var result = Result(firstSpace: firstSpace)
            if includeHistory {
                for (profile, id) in destinations {
                    if let source = profile.history {
                        result.history.append(.init(source: source, destination: id, name: profile.name))
                    }
                }
            }
            try store.commitImport(state, history: result.history, firstSpace: firstSpace)
            for (_, id) in newProfiles { SiteSearchMigrations.seed(engine.browserContext(id: id)) }
            if let id = newProfiles.last?.id { store.didCreateProfile(id) }
            return result
        } catch {
            if !store.quitting {
                do {
                    try store.importProfiles.rollback(keeping: store.state)
                } catch {
                    throw ImportError.cleanup
                }
            }
            throw error
        }
    }
}

enum ImportError: LocalizedError {
    case invalid, version, noLinks, destination, profile, save, cleanup, history

    var errorDescription: String? {
        switch self {
        case .invalid: "This sidebar is incomplete or damaged. Try a different Arc backup."
        case .version: "Ody can’t read this version of the Arc sidebar yet."
        case .noLinks: "No web links found. Choose Arc Data Export.md or a saved Arc sidebar."
        case .destination: "The destination changed. Review your Profile choices and try again."
        case .profile: "Ody couldn’t create a Profile. Your sidebar hasn’t changed."
        case .save: "Ody couldn’t save the import. Your sidebar hasn’t changed."
        case .cleanup: "Ody couldn’t finish cleaning up the last import. Restart Ody to try again."
        case .history: "Ody couldn’t import browsing history."
        }
    }
}
