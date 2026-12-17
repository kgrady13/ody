import AppKit
import Foundation
import Observation

/// An engine without a web engine: pages are placeholders. UI work runs on it without a Chromium build.
@MainActor
public final class StubBrowserApplication: BrowserApplication {
    private var contexts: [UUID: StubBrowserContext] = [:]
    private var incognitoContexts: [UUID: StubBrowserContext] = [:]
    public let adBlocker: AdBlocker
    public let incognitoDisabled = UserDefaults.standard.integer(forKey: "IncognitoModeAvailability") == 1
    public let chromiumVersion: String? = nil
    public let devToolsEndpoint: URL? = nil
    private let profilesFile: URL
    /// What Chromium's profile storage is to the live engine: the stub's profiles and names, kept across launches.
    private var profiles: [StubProfile] {
        didSet {
            try? FileManager.default.createDirectory(
                at: profilesFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(profiles).write(to: profilesFile, options: .atomic)
        }
    }

    public init(directory: URL) {
        adBlocker = AdBlocker(directory: directory, apply: { _ in true }, exclude: { _ in })
        profilesFile = directory.appendingPathComponent("StubProfiles.json")
        profiles = (try? JSONDecoder().decode([StubProfile].self, from: Data(contentsOf: profilesFile))) ?? []
    }

    public func run(ready: @escaping @MainActor () -> Void) -> Int32 {
        let application = NSApplication.shared
        ready()
        application.run()
        return 0
    }

    public func setRestoresLastSession(_ restores: Bool) {}
    public func finishedRestoringWindows() {}
    public func saveSessionsForQuit() {}

    public func terminate() {
        NSApplication.shared.reply(toApplicationShouldTerminate: true)
    }

    public func browserContext(id: UUID, type: BrowserContextType) -> any BrowserContext {
        let parent = contexts[id] ?? StubBrowserContext(id: id) { [weak self] in self?.name(id, $0) }
        contexts[id] = parent
        guard type == .incognito else { return parent }
        if let context = incognitoContexts[id] { return context }
        let context = StubBrowserContext(sharingWith: parent)
        incognitoContexts[id] = context
        return context
    }

    public func allProfiles() -> [UUID] { profiles.map(\.id) }

    public func availableImportSources() async -> [ImportSource] { StubImportSources.available }

    public func importSourceProfiles(of source: ImportSource) async -> [ImportSourceProfile] {
        StubImportSources.profiles(of: source)
    }
    public let listsEveryProfile = false

    public func userVisibleName(of profileID: UUID) -> String? { profiles.first { $0.id == profileID }?.name }

    public func createBrowserContext(id: UUID, userVisibleName: String) async -> Bool {
        guard !profiles.contains(where: { $0.id == id }) else { return false }
        profiles.append(StubProfile(id: id, name: userVisibleName))
        return true
    }

    public func deleteBrowserContext(id: UUID) -> Bool {
        guard id != BrowserProfile.initialID, profiles.contains(where: { $0.id == id }) else { return false }
        contexts[id] = nil
        incognitoContexts[id] = nil
        profiles.removeAll { $0.id == id }
        return true
    }

    private func name(_ id: UUID, _ name: String) {
        if let index = profiles.firstIndex(where: { $0.id == id }) {
            profiles[index].name = name
        } else {
            profiles.append(StubProfile(id: id, name: name))
        }
    }

    public func attachWindow(_ window: NSWindow, id: UUID) {}

    public func closeWindow(id: UUID) {}

    public func askToLeave(windowID: UUID) async -> Bool {
        await StubPage.askToLeave(windowID: windowID)
    }
}

private struct StubProfile: Codable {
    let id: UUID
    var name: String
}

@MainActor
final class StubBrowserContext: BrowserContext {
    let id: UUID
    private let name: (String) -> Void
    let stubDownloads: StubDownloads
    var downloads: any Downloads { stubDownloads }
    let preferences: any BrowserContextPreferences
    let stubExtensions: StubExtensions
    var extensions: any Extensions { stubExtensions }
    private var browsers: [UUID: WeakBrowser] = [:]
    private var bookmarks: [BookmarkTreeNode] = []

    private let parent: StubBrowserContext?
    var isIncognito: Bool { parent != nil }
    private let gmailMessageDate = Date.now.addingTimeInterval(-300)
    private var visits: [HistoryEntry]

    init(id: UUID, name: @escaping (String) -> Void) {
        self.id = id
        self.name = name
        parent = nil
        visits = StubAutocomplete.history.compactMap { page in
            URL(string: page.url).map { HistoryEntry(url: $0, title: page.title) }
        }
        stubDownloads = StubDownloads()
        preferences = StubPreferences()
        stubExtensions = StubExtensions(profileID: id)
    }

    /// An incognito context, on its profile's preferences and extensions. Its downloads are its own, and the stub
    /// keeps them listed after its windows have closed, where the engine drops them.
    init(sharingWith parent: StubBrowserContext) {
        id = parent.id
        name = parent.name
        self.parent = parent
        visits = []
        stubDownloads = StubDownloads()
        preferences = parent.preferences
        stubExtensions = parent.stubExtensions
    }

    func setUserVisibleName(_ name: String) { self.name(name) }

    func makePage(windowID: UUID, restoring sessionID: PageSessionID?) async -> (page: any Page, restored: Bool)? {
        if let sessionID, let page = StubPage.restore(sessionID, id: UUID(), windowID: windowID, context: self) {
            return (page, true)
        }
        return (StubPage(id: UUID(), windowID: windowID, context: self), false)
    }

    func browser(windowID: UUID, type: BrowserType) -> any Browser {
        if let browser = browsers[windowID]?.browser { return browser }
        if type == .popup { StubPage.popupWindowIDs.insert(windowID) }
        let browser = StubBrowser(windowID: windowID, context: self)
        browsers = browsers.filter { $0.value.browser != nil }
        browsers[windowID] = WeakBrowser(browser: browser)
        return browser
    }

    func makeAutocomplete() -> any Autocomplete { StubAutocomplete(preferences: preferences) }

    func didVisit(_ entry: HistoryEntry) {
        guard !isIncognito, ["https", "http"].contains(entry.url.scheme) else { return }
        visits.removeAll { $0.url == entry.url }
        visits.insert(entry, at: 0)
    }

    func importData(from source: ImportSourceProfile, categories: ImportCategories) -> AsyncStream<ImportEvent> {
        // No history or form entry is read. A missing file fails as the engine's importer would, and so does a file
        // of Safari's that macOS keeps from the app.
        let isSafari = source.browser == .safari
        let files = StubImportSources.files(of: source.browser, at: source.path)
        let found = FileManager.default.fileExists(atPath: files.history.path)
        func unreadable(_ file: URL, _ name: String) -> String? {
            guard isSafari, FileManager.default.fileExists(atPath: file.path),
                !FileManager.default.isReadableFile(atPath: file.path)
            else { return nil }
            return "Safari \(name) database is unreadable for the importer. Database path: \(file.path)"
        }
        let (noHistory, noBookmarks) =
            switch source.browser {
            case .safari:
                (
                    "Didn't find the database file to import Safari history from",
                    "Unable to find Safari bookmarks data file"
                )
            case .firefox: ("Unable to find Firefox history database", "Unable to find Firefox bookmarks database")
            case .chrome, .edge, .brave, .dia:
                ("Unable to find the history database.", "Unable to find the bookmarks file.")
            }
        return AsyncStream { continuation in
            for category in [ImportCategories.recentHistory, .notRecentHistory] where categories.contains(category) {
                continuation.yield(.categoryStarted(category))
                continuation.yield(
                    .categoryEnded(category, error: found ? unreadable(files.history, "history") : noHistory))
            }
            if categories.contains(.bookmarks) {
                continuation.yield(.categoryStarted(.bookmarks))
                let read = StubImportSources.bookmarks(of: source)
                bookmarks += read ?? []
                continuation.yield(
                    .categoryEnded(
                        .bookmarks,
                        error: read == nil ? unreadable(files.bookmarks, "bookmarks") ?? noBookmarks : nil))
            }
            if categories.contains(.autofillFormData) {
                continuation.yield(.categoryStarted(.autofillFormData))
                let hasForms = files.forms.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
                continuation.yield(
                    .categoryEnded(
                        .autofillFormData, error: hasForms ? nil : "Unable to find Firefox autofill database file"))
            }
            continuation.yield(.ended(error: nil))
            continuation.finish()
        }
    }

    func importedBookmarksTree() async -> [BookmarkTreeNode] { bookmarks }

    func clearBookmarks() { bookmarks = [] }

    func importPasswords(from file: URL) async -> PasswordsImportResult {
        // Nothing is stored. The answer is the engine importer's, by its limits and the column names it knows.
        guard !isIncognito else { return .profileUnavailable }
        guard let data = try? Data(contentsOf: file) else { return .unreadable }
        guard data.count <= 1000 * 1024 else { return .tooLarge }
        let rows = Self.csvRows(String(decoding: data, as: UTF8.self))
        guard let header = rows.first?.map({ $0.lowercased() }),
            let site = header.firstIndex(where: ["url", "website", "origin", "hostname", "login_uri"].contains),
            header.contains(where: ["username", "user", "login", "account", "login_username"].contains),
            let password = header.firstIndex(where: ["password", "login_password"].contains)
        else { return .notPasswords }
        guard rows.count <= 3001 else { return .tooMany }
        let hasLogin = rows.dropFirst().contains { row in
            row.count > max(site, password) && URL(string: row[site])?.host != nil && !row[password].isEmpty
        }
        return hasLogin ? .imported : .nothingImported
    }

    /// A quoted field keeps its commas and line breaks, and a doubled quote in one is a quote.
    private static func csvRows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var previous: Character?
        func endField() {
            row.append(field.trimmingCharacters(in: .whitespaces))
            field = ""
        }
        func endRow() {
            endField()
            if row != [""] { rows.append(row) }
            row = []
        }
        for character in text {
            switch character {
            case "\"":
                if !quoted, previous == "\"" { field.append(character) }
                quoted.toggle()
            case "," where !quoted: endField()
            case _ where character.isNewline && !quoted: endRow()
            default: field.append(character)
            }
            previous = character
        }
        endRow()
        return rows
    }

    func history(matching text: String, maxResults: Int) async -> [HistoryEntry] {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }
        let found = (parent?.visits ?? visits).lazy.filter { page in
            let text = (page.url.absoluteString + " " + page.title).lowercased()
            return words.allSatisfy { text.contains($0) }
        }
        return Array(found.prefix(max(0, maxResults)))
    }

    func loadDocument(at url: URL) async -> ProfileDocument? {
        if url.host == "mail.google.com", url.pathComponents.starts(with: ["/", "mail", "u"]),
            url.pathComponents.dropFirst(4).starts(with: ["feed", "atom"])
        {
            let account = url.pathComponents[3]
            let social = url.lastPathComponent == "^sq_ig_i_social"
            let promotions = url.lastPathComponent == "^sq_ig_i_promo"
            let titles =
                social
                ? ["Community update"]
                : promotions
                    ? ["Weekly offers"]
                    : ["Project notes", "Community update", "Weekly offers"]
            let stamp = gmailMessageDate.ISO8601Format()
            let entries = titles.enumerated().map { index, title in
                """
                <entry><id>\(title)</id><title>\(title)</title><summary>Mail for inbox \(account)</summary>
                <issued>\(stamp)</issued><author><name>Ody Example</name></author>
                <link href="https://mail.google.com/mail/u/\(account)/#inbox/\(index)"/></entry>
                """
            }.joined()
            let xml = "<feed xmlns=\"http://purl.org/atom/ns#\">" + entries + "</feed>"
            return ProfileDocument(url: url, status: 200, body: Data(xml.utf8))
        }
        guard url.host == "github.com", ["/pulls/authored", "/pulls/reviews"].contains(url.path) else { return nil }
        let direct = #"{"repoNameWithOwner":"example/project","number":2,"title":"Review the new layout"}"#
        let team = #"{"repoNameWithOwner":"example/team","number":3,"title":"Review team changes"}"#
        let rows: String
        if url.path == "/pulls/authored" {
            rows = #"{"repoNameWithOwner":"example/project","number":1,"title":"Update the sidebar"}"#
        } else if url.query?.contains("team-review-requested-user:") == true {
            rows = team
        } else if url.query?.contains("user-review-requested:") == true {
            rows = direct
        } else {
            rows = direct + "," + team
        }
        let html = """
            <html><head><meta name="octolytics-actor-login" content="example"></head>
            <body><script type="application/json">{"payload":{"pullsDashboardSurfaceContentRoute":{
            "results":[\(rows)],
            "pageInfo":{"totalPages":1}}}}</script></body></html>
            """
        return ProfileDocument(url: url, status: 200, body: Data(html.utf8))
    }

    func favicon(forPageAt url: URL) async -> NSImage? { StubPage.icon(for: url) }

    func changedSiteSettings(for url: URL) -> [SiteSetting]? {
        guard let host = url.host() else { return [] }
        return SiteSettingType.allCases.compactMap { type in
            StubPage.siteSettings["\(host) \(type)"].map { SiteSetting(type: type, value: $0) }
        }
    }

    func setSiteSetting(_ type: SiteSettingType, to value: SiteSettingValue, for url: URL) {
        guard let host = url.host() else { return }
        StubPage.siteSettings["\(host) \(type)"] = value == .default ? nil : value
    }
}

private struct WeakBrowser {
    weak var browser: StubBrowser?
}

@MainActor
@Observable
final class StubPreferences: BrowserContextPreferences {
    var downloadDirectory = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
    var asksWhereToSaveDownloads = false
    /// As a profile Arc makes: its popular site searches from the start.
    private(set) var searchEngines =
        [
            SearchEngine(name: "Google", keyword: "google.com", url: "https://www.google.com/search?q={searchTerms}"),
            SearchEngine(name: "DuckDuckGo", keyword: "duckduckgo.com", url: "https://duckduckgo.com/?q={searchTerms}"),
            SearchEngine(
                name: "Microsoft Bing", keyword: "bing.com", url: "https://www.bing.com/search?q={searchTerms}"),
        ] + SearchEngine.enginesToAutoActivate.map(\.engine)
    private(set) var defaultSearchEngine: SearchEngine?
    var includesSearchSuggestions = true

    init() { defaultSearchEngine = searchEngines.first }

    func setDefaultSearchEngine(_ engine: SearchEngine) { defaultSearchEngine = engine }

    func addSearchEngine(_ engine: SearchEngine) {
        if !searchEngines.contains(where: { $0.keyword == engine.keyword }) { searchEngines.append(engine) }
    }
}

/// What you typed, some remembered pages and one suggestion, in Chromium's order: the first 8 as its combined result,
/// all of them as the providers' own.
@MainActor
@Observable
final class StubAutocomplete: Autocomplete {
    private(set) var matches: [AutocompleteMatch] = []
    private(set) var additionalMatches: [AutocompleteMatch] = []
    private(set) var input: AutocompleteInput?
    private(set) var isDone = true
    @ObservationIgnored private let preferences: any BrowserContextPreferences
    @ObservationIgnored private var deleted: Set<String> = []

    static let history: [(title: String, url: String, visits: Int)] =
        [
            ("Apple", "https://www.apple.com/", 12),
            ("Google", "https://www.google.com/", 9),
            ("Wikipedia, the free encyclopedia", "https://en.wikipedia.org/wiki/Main_Page", 7),
            ("GitHub", "https://github.com/", 30),
            ("Hacker News", "https://news.ycombinator.com/", 4),
            ("Example Domain", "https://example.com/", 1),
        ] + (1...12).map { ("Field Notes \($0)", "https://notes.example/\($0)", $0) }

    init(preferences: any BrowserContextPreferences) { self.preferences = preferences }

    func start(_ input: AutocompleteInput) {
        if input != self.input { self.input = input }
        let text = input.text.trimmingCharacters(in: .whitespaces)
        var result: [AutocompleteMatch] = []
        func add(
            _ kind: AutocompleteMatch.Kind, _ contents: String, _ description: String = "", url: URL?,
            relevance: Int, inline: String = "", deletable: Bool = false, visits: Int? = nil
        ) {
            result.append(
                AutocompleteMatch(
                    id: result.count, kind: kind, contents: contents, description: description, url: url,
                    fillIntoEdit: url?.absoluteString ?? contents, inlineAutocompletion: inline,
                    relevance: relevance, allowedToBeDefault: result.isEmpty, isDeletable: deletable,
                    typedCount: visits.map { _ in 0 }, visitCount: visits,
                    lastVisited: visits.map { Date(timeIntervalSinceNow: -86_400 / Double($0)) }))
        }
        guard !text.isEmpty else { return update([]) }
        if let keyword = input.keyword {
            let engine = preferences.searchEngines.first { $0.keyword == keyword }
            add(.searchOtherEngine, text, url: engine.flatMap { search(text, in: $0.url) }, relevance: 1300)
            return update(result)
        }
        let lowered = text.lowercased()
        let remembered = Self.history.filter {
            !deleted.contains($0.url)
                && ($0.title.lowercased().contains(lowered) || $0.url.lowercased().contains(lowered))
        }
        let typedURL = Self.url(from: text)
        if let typedURL { add(.urlWhatYouTyped, text, url: typedURL, relevance: 1400) }
        if let first = remembered.first, !input.preventsInlineAutocomplete,
            let host = URL(string: first.url)?.host(), host.hasPrefix(lowered)
        {
            add(
                .historyURL, first.url, first.title, url: URL(string: first.url), relevance: 1410,
                inline: String(host.dropFirst(lowered.count)), deletable: true, visits: first.visits)
        }
        add(.searchWhatYouTyped, text, url: search(text), relevance: typedURL == nil ? 1300 : 1200)
        for page in remembered where !result.contains(where: { $0.url?.absoluteString == page.url }) {
            add(
                .historyTitle, page.url, page.title, url: URL(string: page.url), relevance: 900, deletable: true,
                visits: page.visits)
        }
        if preferences.includesSearchSuggestions {
            add(.searchSuggest, "\(text) news", url: search("\(text) news"), relevance: 600)
        }
        update(result)
    }

    func stop() {}

    func delete(_ match: AutocompleteMatch) {
        guard match.isDeletable, let url = match.url?.absoluteString else { return }
        deleted.insert(url)
        update(additionalMatches.filter { $0.url?.absoluteString != url })
    }

    private func update(_ result: [AutocompleteMatch]) {
        func match(_ match: AutocompleteMatch, id: Int, rank: Int?) -> AutocompleteMatch {
            AutocompleteMatch(
                id: id, kind: match.kind, contents: match.contents, description: match.description, url: match.url,
                fillIntoEdit: match.fillIntoEdit, inlineAutocompletion: match.inlineAutocompletion,
                relevance: match.relevance, allowedToBeDefault: rank == 1, isDeletable: match.isDeletable,
                chromiumRank: rank, typedCount: match.typedCount, visitCount: match.visitCount,
                lastVisited: match.lastVisited)
        }
        let combined = result.prefix(8).enumerated().map { match($1, id: $0, rank: $0 + 1) }
        let additional = result.enumerated().map { match($1, id: combined.count + $0, rank: nil) }
        if combined != matches { matches = combined }
        if additional != additionalMatches { additionalMatches = additional }
    }

    private func search(_ text: String, in template: String? = nil) -> URL? {
        let template =
            template ?? preferences.defaultSearchEngine?.url ?? "https://www.google.com/search?q={searchTerms}"
        let terms = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
        return URL(string: template.replacingOccurrences(of: "{searchTerms}", with: terms))
    }

    private static func url(from text: String) -> URL? {
        if let url = URL(string: text), url.scheme != nil, url.host() != nil || url.scheme == "file" { return url }
        guard !text.contains(" "), text.contains(".") else { return nil }
        return URL(string: "https://\(text)")
    }
}
