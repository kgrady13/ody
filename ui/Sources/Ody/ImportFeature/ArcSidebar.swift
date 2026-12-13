import DevKit
import Foundation

enum ArcImport {
    private static let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Arc")
    static let sidebar = directory.appendingPathComponent("StorableSidebar.json")
    private static let userData = directory.appendingPathComponent("User Data", isDirectory: true)
    private static var machineID: String? {
        CFPreferencesCopyAppValue("machineID" as CFString, "company.thebrowser.Browser" as CFString) as? String
    }

    struct History: Codable {
        fileprivate let key: ArcSidebar.ProfileKey
        let name: String
        let database: ChromiumHistory

        func read(through date: Date, add: @MainActor @Sendable ([ImportedHistoryPage]) async throws -> Void)
            async throws
        {
            guard key.isLocal(to: machineID), profileNames()[key.directory] == name,
                let file = ChromiumHistory.file(in: userData, profile: key.directory)
            else { throw ImportError.history }
            try await database.read(file, through: date, add: add)
        }
    }

    static var isAvailable: Bool { FileManager.default.isReadableFile(atPath: sidebar.path) }

    static func read(_ url: URL) async throws -> BrowserImport {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size <= 64 * 1024 * 1024 else {
            throw ImportError.invalid
        }
        let data = try Data(contentsOf: url)
        if url.pathExtension.lowercased() == "md" { return try ArcMarkdown.read(data) }
        var reader = ArcSidebar()
        if url.deletingLastPathComponent().standardizedFileURL.path == directory.path {
            reader.names = profileNames()
        }
        // A saved sidebar can describe a different Mac or an older owner of the same profile directory.
        if url.standardizedFileURL == sidebar.standardizedFileURL {
            reader.userData = userData
            reader.machineID = machineID
        }
        return try reader.read(data)
    }

    private static func profileNames() -> [String: String] {
        let file = directory.appendingPathComponent("User Data/Local State")
        guard let data = try? Data(contentsOf: file),
            let state = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let profile = state["profile"] as? [String: Any],
            let cache = profile["info_cache"] as? [String: [String: Any]]
        else { return [:] }
        return cache.compactMapValues { $0["name"] as? String }
    }
}

private struct ArcSidebar {
    typealias Record = [String: Any]
    typealias Item = BrowserImport.Item

    var names: [String: String] = [:]
    var userData: URL?
    var machineID: String?
    private var items: [String: Record] = [:]
    private var visited = Set<String>()
    private var result = BrowserImport()

    struct ProfileKey: Hashable, Codable {
        let directory: String
        let machine: String?

        func isLocal(to machineID: String?) -> Bool {
            if directory == "Default" { return machine == nil }
            return machine != nil && machine == machineID
        }

        init(_ value: Any?) throws {
            guard let record = value as? Record else { throw ImportError.invalid }
            if record["default"] != nil {
                directory = "Default"
                machine = nil
            } else {
                guard let custom = (record["custom"] as? Record)?["_0"] as? Record,
                    let basename = custom["directoryBasename"] as? String
                else { throw ImportError.invalid }
                directory = basename
                machine = custom["machineID"] as? String
            }
        }
    }

    // Arc encodes ordered dictionaries as alternating keys and values, including non-UUID keys.
    private func pairs(_ value: Any?) throws -> [(Any, Any)] {
        guard let array = value as? [Any], array.count.isMultiple(of: 2) else { throw ImportError.invalid }
        return stride(from: 0, to: array.count, by: 2).map { (array[$0], array[$0 + 1]) }
    }

    mutating func read(_ data: Data) throws -> BrowserImport {
        guard let file = try? JSONSerialization.jsonObject(with: data) as? Record,
            let sidebar = file["sidebar"] as? Record
        else { throw ImportError.invalid }
        guard file["version"] as? Int == 1 else { throw ImportError.version }
        let containers = try pairs(sidebar["containers"])
        guard let global = containers.first(where: { ($0.0 as? Record)?["global"] != nil })?.1 as? Record else {
            throw ImportError.invalid
        }
        for (key, value) in try pairs(global["items"]) {
            guard let id = key as? String, let record = value as? Record, record["id"] as? String == id,
                items.updateValue(record, forKey: id) == nil
            else { throw ImportError.invalid }
        }
        var favorites: [ProfileKey: String] = [:]
        for (key, value) in try pairs(global["topAppsContainerIDs"] ?? []) {
            guard let id = value as? String else { throw ImportError.invalid }
            favorites[try ProfileKey(key)] = id
        }
        var profiles: [ProfileKey: UUID] = [:]
        var ids = Set<String>()
        for (key, value) in try pairs(global["spaces"]) {
            guard let id = key as? String, let record = value as? Record, record["id"] as? String == id,
                ids.insert(id).inserted
            else { throw ImportError.invalid }
            let key = try ProfileKey(record["profile"])
            let profileID: UUID
            if let existing = profiles[key] {
                profileID = existing
            } else {
                let name = names[key.directory]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                var profile = BrowserImport.Profile(name: name.isEmpty ? "Arc Profile \(profiles.count + 1)" : name)
                if let userData, key.isLocal(to: machineID), let label = names[key.directory],
                    let file = ChromiumHistory.file(in: userData, profile: key.directory),
                    let database = try? ChromiumHistory(file)
                {
                    profile.history = ArcImport.History(key: key, name: label, database: database)
                }
                if let root = favorites[key] { profile.favorites = try children(of: root, section: .favorites) }
                profileID = profile.id
                profiles[key] = profileID
                result.profiles.append(profile)
            }
            let info = record["customInfo"] as? Record
            let title = record["title"] as? String ?? ""
            var space = BrowserImport.Space(
                id: "arc:" + id, profile: profileID,
                name: title.isEmpty ? "Space \(result.spaces.count + 1)" : title, icon: icon(info), theme: theme(info))
            var seen = Set<SidebarItem.Container>()
            for (tag, value) in try pairs(record["newContainerIDs"] ?? record["containerIDs"]) {
                guard let name = tag as? String ?? (tag as? Record)?.keys.first,
                    let section = SidebarItem.Container(rawValue: name), section != .favorites,
                    let root = value as? String, seen.insert(section).inserted
                else { throw ImportError.invalid }
                let entries = try children(of: root, section: section)
                if section == .pinned { space.pinned = entries } else { space.unpinned = entries }
            }
            guard seen.contains(.pinned) else { throw ImportError.invalid }
            result.spaces.append(space)
        }
        guard !result.spaces.isEmpty else { throw ImportError.invalid }
        return result
    }

    private mutating func children(of root: String, section: SidebarItem.Container) throws -> [Item] {
        guard let record = items[root], (record["data"] as? Record)?["itemContainer"] != nil,
            let ids = record["childrenIds"] as? [String], visited.insert(root).inserted
        else { throw ImportError.invalid }
        return try ids.flatMap { try entries($0, parent: root, section: section, depth: 0) }
    }

    private mutating func entries(_ id: String, parent: String, section: SidebarItem.Container, depth: Int) throws
        -> [Item]
    {
        guard depth <= SidebarState.maxFolderDepth + 1, visited.insert(id).inserted,
            let record = items[id], record["parentID"] as? String == parent,
            let data = record["data"] as? Record, let ids = record["childrenIds"] as? [String]
        else {
            throw ImportError.invalid
        }
        let title = record["title"] as? String
        if let tab = data["tab"] as? Record {
            guard ids.isEmpty else { throw ImportError.invalid }
            if let address = tab["savedURL"] as? String,
                let item = Item.tab(
                    address, title: tab["savedTitle"] as? String ?? "", customTitle: title,
                    icon: icon(tab["customInfo"] as? Record),
                    muteStatus: (tab["savedMuteStatus"] as? String).flatMap(SidebarTab.MuteStatus.init))
            {
                return [item]
            }
            result.skipped += 1
            return []
        }
        let children = try ids.flatMap { try entries($0, parent: id, section: section, depth: depth + 1) }
        if let list = data["list"] as? Record, section == .pinned, depth < SidebarState.maxFolderDepth {
            if list["automaticLiveFolderData"] is Record { result.hasLiveFolders = true }
            let folder = SidebarFolder(id: UUID(), title: title ?? "", icon: icon(list["customInfo"] as? Record))
            return [Item(id: folder.id, kind: .folder(folder), children: children)]
        }
        if let split = data["splitView"] as? Record,
            (2...SidebarSplitViewData.maxNumberSplit).contains(children.count),
            children.allSatisfy({ if case .tab = $0.kind { true } else { false } })
        {
            var layout = SidebarSplitViewData()
            layout.title = title
            layout.icon = icon(split["customInfo"] as? Record)
            if split["layoutOrientation"] as? String == "vertical" { layout.layoutOrientation = .vertical }
            if ids.count == children.count, let widths = try? pairs(split["itemWidthFactors"]) {
                for (key, value) in widths {
                    guard let key = key as? String, let index = ids.firstIndex(of: key),
                        let width = value as? Double, width > 0, width < 1
                    else { continue }
                    layout.itemWidthFactors[children[index].id] = width
                }
            }
            return [Item(id: UUID(), kind: .splitView(layout), children: children)]
        }
        result.skipped += 1
        return children
    }

    private func icon(_ info: Record?) -> String? {
        let type = info?["iconType"] as? Record
        return type?["icon"] as? String ?? type?["emoji_v2"] as? String
    }

    private func theme(_ info: Record?) -> WindowTheme? {
        guard let theme = info?["windowTheme"] as? Record, let data = try? JSONSerialization.data(withJSONObject: theme)
        else { return nil }
        return try? JSONDecoder().decode(WindowTheme.self, from: data)
    }
}
