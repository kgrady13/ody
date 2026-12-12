import Foundation

// A Markdown export doesn't identify shared Profiles. Keep each Space separate until the user chooses a destination.
enum ArcMarkdown {
    static func read(_ data: Data) throws -> BrowserImport {
        guard let text = String(data: data, encoding: .utf8) else { throw ImportError.noLinks }
        var result = BrowserImport()
        var name = "Imported from Arc"
        var section = SidebarItem.Container.pinned
        var favorites: [BrowserImport.Item] = []
        var pinned: [BrowserImport.Item] = []
        var unpinned: [BrowserImport.Item] = []

        func finishSpace() {
            guard !favorites.isEmpty || !pinned.isEmpty || !unpinned.isEmpty else { return }
            let profile = BrowserImport.Profile(name: name, favorites: favorites)
            result.profiles.append(profile)
            result.spaces.append(
                .init(
                    id: "arc-md:\(result.spaces.count):\(name)", profile: profile.id,
                    name: name, pinned: pinned, unpinned: unpinned))
            favorites = []
            pinned = []
            unpinned = []
        }

        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                let level = trimmed.prefix { $0 == "#" }.count
                let heading = trimmed.dropFirst(level).trimmingCharacters(in: .whitespaces)
                if level == 1, !heading.isEmpty {
                    finishSpace()
                    name = heading
                    section = .pinned
                } else if level == 2 {
                    switch heading.lowercased() {
                    case "favorites": section = .favorites
                    case "pinned", "pinned tabs", "folders": section = .pinned
                    case "unpinned", "unpinned tabs", "today", "today tabs", "tabs", "other tabs": section = .unpinned
                    default: break
                    }
                }
                continue
            }
            guard trimmed.contains("](") else { continue }
            let markdown = try AttributedString(markdown: trimmed, options: .init(interpretedSyntax: .inlineOnly))
            for (url, range) in markdown.runs[\.link] {
                guard let url else { continue }
                let title = String(markdown[range].characters)
                guard let item = BrowserImport.Item.tab(url.absoluteString, title: title, customTitle: title) else {
                    result.skipped += 1
                    continue
                }
                switch section {
                case .favorites: favorites.append(item)
                case .pinned: pinned.append(item)
                case .unpinned: unpinned.append(item)
                }
            }
        }
        finishSpace()
        guard !result.spaces.isEmpty else { throw ImportError.noLinks }
        return result
    }
}
