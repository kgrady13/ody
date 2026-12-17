import AppKit
import Darwin
import DevKit
import Foundation

/// The live engine: Chromium through OdyCore inside the app bundle's framework. Chromium's run loop drives AppKit.
@MainActor
public final class ChromiumBrowserApplication: BrowserApplication {
    private let main: CoreMain
    private let arguments: [String]
    private var engine: CoreEngine?
    private var contexts: [ContextKey: ChromiumBrowserContext] = [:]
    /// As ADK's `deletedProfiles`: Chromium still lists a profile until it has unloaded it.
    private var deletedProfiles: Set<UUID> = []
    private let dataDirectory: URL
    public let incognitoDisabled = UserDefaults.standard.integer(forKey: "IncognitoModeAvailability") == 1
    public let chromiumVersion =
        Bundle.main.privateFrameworksURL.flatMap {
            Bundle(url: $0.appendingPathComponent("Chromium Framework.framework"))
        }?
        .object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    public lazy var adBlocker = AdBlocker(
        directory: dataDirectory,
        apply: { [weak self] texts in
            guard let engine = self?.engine else { return false }
            return await withCheckedContinuation { continuation in
                engine.setBlockLists(texts) { continuation.resume(returning: $0) }
            }
        },
        exclude: { [weak self] hosts in self?.engine?.setAdBlockExcludedHosts(hosts) }
    )

    /// Loads the framework from the app bundle, or nil when the bundle has none. Call it before the process starts a
    /// second thread: PartitionAlloc installs its allocator when the framework loads.
    /// `remoteDebugging` starts Chromium's DevTools protocol server on a free localhost port.
    public static func bundled(userDataDirectory: URL, remoteDebugging: Bool = false) -> ChromiumBrowserApplication? {
        guard
            let frameworks = Bundle.main.privateFrameworksURL,
            case let path = frameworks.appendingPathComponent("Chromium Framework.framework/Chromium Framework").path,
            FileManager.default.fileExists(atPath: path)
        else { return nil }
        guard let library = dlopen(path, RTLD_LAZY | RTLD_LOCAL | RTLD_FIRST) else {
            FileHandle.standardError.write(Data("ody: dlopen \(path): \(String(cString: dlerror()))\n".utf8))
            return nil
        }
        guard let symbol = dlsym(library, "ODYCoreMain") else {
            FileHandle.standardError.write(Data("ody: the framework has no ODYCoreMain\n".utf8))
            return nil
        }
        return ChromiumBrowserApplication(
            main: unsafeBitCast(symbol, to: CoreMain.self), userDataDirectory: userDataDirectory,
            remoteDebugging: remoteDebugging)
    }

    private init(main: CoreMain, userDataDirectory: URL, remoteDebugging: Bool) {
        self.main = main
        dataDirectory = userDataDirectory.deletingLastPathComponent()
        devToolsPort = remoteDebugging ? Self.freePort() : nil
        arguments =
            CommandLine.arguments + ["--user-data-dir=\(userDataDirectory.path)"]
            + (devToolsPort.map { ["--remote-debugging-port=\($0)"] } ?? [])
    }

    /// Chosen here: Chromium doesn't always leave `DevToolsActivePort` behind to read it back from.
    private let devToolsPort: Int?

    public var devToolsEndpoint: URL? {
        devToolsPort.flatMap { URL(string: "http://127.0.0.1:\($0)") }
    }

    private static func freePort() -> Int? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, length) == 0 && getsockname(fd, $0, &length) == 0
            }
        }
        return bound ? Int(UInt16(bigEndian: address.sin_port)) : nil
    }

    public func run(ready: @escaping @MainActor () -> Void) -> Int32 {
        let start = Start(application: self, ready: ready)
        let context = Unmanaged.passRetained(start).toOpaque()
        defer { Unmanaged<Start>.fromOpaque(context).release() }
        var argv: [UnsafePointer<CChar>?] = arguments.map { UnsafePointer(strdup($0)) } + [nil]
        let callback: CoreReadyCallback = { context, engine in
            let start = Unmanaged<Start>.fromOpaque(context!).takeUnretainedValue()
            let object = Unmanaged<AnyObject>.fromOpaque(engine).takeUnretainedValue()
            MainActor.assumeIsolated { start.engineDidStart(object) }
        }
        return argv.withUnsafeMutableBufferPointer { argv in
            main(Int32(arguments.count), argv.baseAddress!, callback, context)
        }
    }

    public func setRestoresLastSession(_ restores: Bool) { engine?.setRestoresLastSession(restores) }
    public func finishedRestoringWindows() { engine?.finishedRestoringWindows() }
    public func saveSessionsForQuit() { engine?.saveSessionsForQuit() }

    public func terminate() {
        guard let engine else { return NSApplication.shared.reply(toApplicationShouldTerminate: true) }
        engine.shutDownForQuit({ NSApplication.shared.reply(toApplicationShouldTerminate: true) })
    }

    public func browserContext(id: UUID, type: BrowserContextType) -> any BrowserContext {
        let key = ContextKey(id: id, type: type)
        if let context = contexts[key] { return context }
        let context = ChromiumBrowserContext(
            id: id,
            profile: { [weak self] in
                self?.engine?.profile(identifier: id.uuidString, incognito: type == .incognito)
            })
        contexts[key] = context
        return context
    }

    private struct ContextKey: Hashable {
        let id: UUID
        let type: BrowserContextType
    }

    public let listsEveryProfile = true

    public func allProfiles() -> [UUID] {
        attributes.compactMap { UUID(uuidString: $0.identifier) }.filter { !deletedProfiles.contains($0) }
    }

    public func userVisibleName(of profileID: UUID) -> String? {
        attributes.first { UUID(uuidString: $0.identifier) == profileID }?.name
    }

    private var attributes: [CoreProfileAttributes] {
        engine?.availableProfileAttributes().map { unsafeBitCast($0, to: CoreProfileAttributes.self) } ?? []
    }

    public func availableImportSources() async -> [ImportSource] {
        guard let engine else { return [] }
        return await withCheckedContinuation { continuation in
            engine.availableImportSources { sources in
                let sources = MainActor.assumeIsolated {
                    sources.compactMap { object -> ImportSource? in
                        let source = unsafeBitCast(object, to: CoreImportSource.self)
                        return ImportSource.Browser(rawValue: source.type).map {
                            ImportSource(id: source.sourceID, browser: $0, app: URL(fileURLWithPath: source.appPath))
                        }
                    }
                }
                continuation.resume(returning: sources)
            }
        }
    }

    public func importSourceProfiles(of source: ImportSource) async -> [ImportSourceProfile] {
        guard let engine else { return [] }
        return await withCheckedContinuation { continuation in
            engine.loadImportSourceProfiles(source.id) { profiles in
                let profiles = MainActor.assumeIsolated {
                    profiles.compactMap { object -> ImportSourceProfile? in
                        let profile = unsafeBitCast(object, to: CoreImportSourceProfile.self)
                        return ImportSource.Browser(rawValue: profile.type).map {
                            ImportSourceProfile(
                                name: profile.name, accountName: profile.profileName, browser: $0,
                                path: URL(fileURLWithPath: profile.sourcePath, isDirectory: true),
                                supportedCategories: ImportCategories(rawValue: profile.supportedCategories))
                        }
                    }
                }
                continuation.resume(returning: profiles)
            }
        }
    }

    public func createBrowserContext(id: UUID, userVisibleName: String) async -> Bool {
        guard let engine else { return false }
        return await withCheckedContinuation { continuation in
            engine.createProfile(identifier: id.uuidString, name: userVisibleName) {
                continuation.resume(returning: $0)
            }
        }
    }

    public func deleteBrowserContext(id: UUID) -> Bool {
        guard id != BrowserProfile.initialID, let engine else { return false }
        contexts = contexts.filter { $0.key.id != id }
        guard engine.deleteProfile(identifier: id.uuidString) else { return false }
        deletedProfiles.insert(id)
        return true
    }

    public func attachWindow(_ window: NSWindow, id: UUID) {
        engine?.attach(window, identifier: id.uuidString)
    }

    public func closeWindow(id: UUID) {
        engine?.closeWindow(identifier: id.uuidString)
    }

    public func askToLeave(windowID: UUID) async -> Bool {
        guard let engine else { return true }
        return await withCheckedContinuation { continuation in
            engine.askToLeaveWindow(identifier: windowID.uuidString) { continuation.resume(returning: $0) }
        }
    }

    @MainActor
    private final class Start {
        let application: ChromiumBrowserApplication
        let ready: @MainActor () -> Void

        init(application: ChromiumBrowserApplication, ready: @escaping @MainActor () -> Void) {
            self.application = application
            self.ready = ready
        }

        func engineDidStart(_ engine: AnyObject) {
            application.engine = unsafeBitCast(engine, to: CoreEngine.self)
            ready()
        }
    }
}

@MainActor
final class ChromiumBrowserContext: BrowserContext {
    let id: UUID
    private let profile: @MainActor () -> CoreProfile?
    private lazy var chromiumDownloads = ChromiumDownloads(core: profile()?.downloads)
    var downloads: any Downloads { chromiumDownloads }
    private lazy var chromiumPreferences = ChromiumPreferences(core: profile()?.preferences)
    var preferences: any BrowserContextPreferences { chromiumPreferences }
    private lazy var chromiumExtensions = ChromiumExtensions(core: profile()?.extensions, profileID: id)
    var extensions: any Extensions { chromiumExtensions }
    /// Weakly, as ADK's `browsers`: the window that asked holds its browser.
    private var browsers: [UUID: WeakBrowser] = [:]

    init(id: UUID, profile: @escaping @MainActor () -> CoreProfile?) {
        self.id = id
        self.profile = profile
    }

    func makePage(windowID: UUID, restoring sessionID: PageSessionID?) async -> (page: any Page, restored: Bool)? {
        guard let profile = profile() else { return nil }
        let delegate = PageDelegate()
        let created = CreatedPage()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            profile.createPage(
                inWindow: windowID.uuidString, restoringSessionID: sessionID?.rawValue ?? -1, delegate: delegate
            ) { page, restored in
                MainActor.assumeIsolated {
                    created.page = page
                    created.restored = restored
                }
                continuation.resume()
            }
        }
        guard let page = created.page else { return nil }
        return (ChromiumPage(id: UUID(), page: page, delegate: delegate), created.restored)
    }

    func makeAutocomplete() -> any Autocomplete {
        ChromiumAutocomplete(core: profile()?.makeAutocomplete())
    }

    func setUserVisibleName(_ name: String) { profile()?.setUserVisibleName(name) }

    func browser(windowID: UUID, type: BrowserType) -> any Browser {
        if let browser = browsers[windowID]?.browser { return browser }
        let browser = ChromiumBrowser(profile: profile(), windowID: windowID, type: type)
        browsers = browsers.filter { $0.value.browser != nil }
        browsers[windowID] = WeakBrowser(browser: browser)
        return browser
    }

    func changedSiteSettings(for url: URL) -> [SiteSetting]? {
        profile()?.changedSiteSettings(for: url)?.compactMap { object in
            let setting = unsafeBitCast(object, to: CoreSiteSetting.self)
            guard let type = SiteSettingType(rawValue: setting.type) else { return nil }
            return SiteSetting(type: type, value: SiteSettingValue(rawValue: setting.value) ?? .default)
        }
    }

    func setSiteSetting(_ type: SiteSettingType, to value: SiteSettingValue, for url: URL) {
        profile()?.setSiteSetting(type.rawValue, to: value.rawValue, for: url)
    }

    func importData(from source: ImportSourceProfile, categories: ImportCategories) -> AsyncStream<ImportEvent> {
        AsyncStream { continuation in
            guard let profile = profile() else {
                continuation.yield(.ended(error: "The profile is unavailable."))
                return continuation.finish()
            }
            profile.importFromProfile(
                atPath: source.path.path, sourceType: source.browser.rawValue, categories: categories.rawValue,
                delegate: ImportDelegate(continuation))
        }
    }

    func importedBookmarksTree() async -> [BookmarkTreeNode] {
        guard let profile = profile() else { return [] }
        return await withCheckedContinuation { continuation in
            profile.importedBookmarksTree { nodes in
                continuation.resume(returning: MainActor.assumeIsolated { nodes.map(BookmarkTreeNode.init(core:)) })
            }
        }
    }

    func clearBookmarks() {
        profile()?.clearBookmarks()
    }

    func importPasswords(from file: URL) async -> PasswordsImportResult {
        guard let profile = profile() else { return .profileUnavailable }
        return await withCheckedContinuation { continuation in
            profile.importPasswords(file.path) {
                continuation.resume(returning: PasswordsImportResult(rawValue: $0) ?? .unreadable)
            }
        }
    }

    func history(matching text: String, maxResults: Int) async -> [HistoryEntry] {
        guard let profile = profile() else { return [] }
        return await withCheckedContinuation { continuation in
            profile.queryHistory(searchText: text, maxResults: maxResults) { entries in
                let entries = MainActor.assumeIsolated {
                    entries.compactMap { object -> HistoryEntry? in
                        let entry = unsafeBitCast(object, to: CoreHistoryEntry.self)
                        return URL(string: entry.url).map {
                            HistoryEntry(url: $0, title: entry.title, visitTime: entry.visitTime)
                        }
                    }
                }
                continuation.resume(returning: entries)
            }
        }
    }

    func loadDocument(at url: URL) async -> ProfileDocument? {
        guard let profile = profile() else { return nil }
        return await withCheckedContinuation { continuation in
            profile.loadDocument(at: url) { finalURL, status, body in
                guard let url = URL(string: finalURL), status > 0 else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: ProfileDocument(url: url, status: status, body: body ?? Data()))
            }
        }
    }

    func favicon(forPageAt url: URL) async -> NSImage? {
        guard let profile = profile() else { return nil }
        let icon = FoundIcon()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            profile.favicon(forPageURL: url.absoluteString) { image in
                MainActor.assumeIsolated { icon.image = image }
                continuation.resume()
            }
        }
        return icon.image
    }
}

private struct WeakBrowser {
    weak var browser: ChromiumBrowser?
}

extension BookmarkTreeNode {
    @MainActor
    fileprivate init(core object: NSObject) {
        let node = unsafeBitCast(object, to: CoreBookmarkTreeNode.self)
        self.init(
            title: node.title, url: node.url.flatMap(URL.init(string:)), isFolder: node.isFolder,
            children: node.children.map(BookmarkTreeNode.init(core:)))
    }
}

@MainActor
private final class ImportDelegate: NSObject, CoreImportDelegate {
    private let events: AsyncStream<ImportEvent>.Continuation

    init(_ events: AsyncStream<ImportEvent>.Continuation) {
        self.events = events
    }

    func didImportCategoryStart(_ category: Int) {
        events.yield(.categoryStarted(ImportCategories(rawValue: category)))
    }

    func didImportCategoryEnd(_ category: Int, error: String?) {
        events.yield(.categoryEnded(ImportCategories(rawValue: category), error: error))
    }

    func didImportEnd(_ error: String?) {
        events.yield(.ended(error: error))
        events.finish()
    }
}

@MainActor
private final class FoundIcon {
    var image: NSImage?
}

@MainActor
private final class CreatedPage {
    var page: CorePage?
    var restored = false
}
