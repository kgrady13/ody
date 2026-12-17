import AppKit
import DevKit

extension ScriptModule {
    /// Windows, Spaces and tabs as the sidebar has them. `globalWindow` is the app's pick of a global window for a
    /// Space, opening one when there is none.
    static func browser(
        _ context: AutomationContext, store: SidebarStore, globalWindow: @escaping (UUID) -> WindowModel?
    ) -> ScriptModule {
        let browser = ScriptBrowser(engine: context.engine, store: store, globalWindow: globalWindow)
        context.page = { tabID in
            guard let tabID else { return browser.frontWindow?.page }
            return UUID(uuidString: tabID).flatMap(browser.livePage)
        }
        context.tab = { tabID in
            guard let tabID else { return browser.frontWindow?.selectedTab?.id }
            return UUID(uuidString: tabID)
        }
        let handlers: [String: ScriptHandler] = [
            "browser.windows": { _ in browser.windows() },
            "browser.spaces": { _ in browser.store.state.spaces.map(browser.spaceData) },
            "browser.currentSpace": { _ in try browser.spaceData(browser.currentSpace()) },
            "browser.findSpace": { args in
                try browser.findSpace(args.string(0)).map(browser.spaceData) ?? NSNull()
            },
            "browser.switchSpace": { args in try browser.switchSpace(args.string(0)) },
            "browser.tabs": { args in try browser.tabs(space: args.object(0)["space"] as? String) },
            "browser.activeTab": { _ in browser.frontWindow?.selectedTab.map(browser.tabData) ?? NSNull() },
            "browser.tab": { args in
                UUID(uuidString: try args.string(0)).flatMap { browser.store.state.tree.tab($0) }
                    .map(browser.tabData) ?? NSNull()
            },
            "browser.open": { args in try await browser.open(args.string(0), options: args.object(1)) },
            "browser.navigate": { args in try await browser.navigate(args.string(0), to: args.string(1)) },
            "browser.back": { args in try browser.page(args.string(0)).goBack() },
            "browser.forward": { args in try browser.page(args.string(0)).goForward() },
            "browser.reload": { args in try browser.page(args.string(0)).reload() },
            "browser.close": { args in try browser.close(args.string(0)) },
            "browser.focus": { args in try await browser.focus(args.string(0)) },
            "browser.load": { args in try await browser.load(args.string(0)) },
            "browser.pin": { args in try browser.setPinned(args.string(0), true) },
            "browser.unpin": { args in try browser.setPinned(args.string(0), false) },
            "browser.moveTo": { args in try browser.move(args.string(0), to: args.string(1)) },
            "browser.history": { args in
                await browser.history(try args.string(0), limit: args.number(1).map { Int($0) } ?? 20)
            },
            "browser.sleep": { args in
                try await Task.sleep(for: .milliseconds(max(0, args.number(0) ?? 0)))
                return nil
            },
        ]
        // The tab a call acts on shows the agent at work, before the call and again once its page exists.
        let acting = ["navigate", "back", "forward", "reload", "close", "focus", "load", "pin", "unpin", "moveTo"]
        var shown = handlers
        for name in acting.map({ "browser." + $0 }) {
            guard let handler = handlers[name] else { continue }
            shown[name] = { args in
                context.touch(args.optionalString(0))
                defer { context.touch(args.optionalString(0)) }
                return try await handler(args)
            }
        }
        if let open = handlers["browser.open"] {
            shown["browser.open"] = { args in
                let tab = try await open(args)
                context.touch((tab as? [String: Any])?["id"] as? String)
                return tab
            }
        }
        return ScriptModule(handlers: shown, prelude: prelude, declarations: declarations)
    }

    private static let prelude = """
        class Space {
          constructor(data) { Object.assign(this, data) }
          switchTo() { return __call("browser.switchSpace", this.id) }
          tabs() { return arcy.tabs.list({ space: this.id }) }
        }
        class Tab {
          constructor(data) { Object.assign(this, data) }
          navigate(url) { return __call("browser.navigate", this.id, String(url)) }
          back() { return __call("browser.back", this.id) }
          forward() { return __call("browser.forward", this.id) }
          reload() { return __call("browser.reload", this.id) }
          close() { return __call("browser.close", this.id) }
          focus() { return __call("browser.focus", this.id) }
          load() { return __call("browser.load", this.id) }
          pin() { return __call("browser.pin", this.id) }
          unpin() { return __call("browser.unpin", this.id) }
          moveTo(space) { return __call("browser.moveTo", this.id, String(space)) }
          async refresh() {
            const data = await __call("browser.tab", this.id)
            if (!data) throw new Error(`tab ${this.id} is gone`)
            return Object.assign(this, data)
          }
        }
        globalThis.Space = Space
        globalThis.Tab = Tab
        const __browserTab = (data) => data ? new Tab(data) : null
        const __browserSpace = (data) => data ? new Space(data) : null
        globalThis.arcy = {
          windows: () => __call("browser.windows"),
          spaces: {
            list: async () => (await __call("browser.spaces")).map(__browserSpace),
            current: async () => __browserSpace(await __call("browser.currentSpace")),
            find: async (nameOrID) => __browserSpace(await __call("browser.findSpace", String(nameOrID))),
          },
          tabs: {
            list: async (opts = {}) => (await __call("browser.tabs", opts)).map(__browserTab),
            active: async () => __browserTab(await __call("browser.activeTab")),
            get: async (id) => __browserTab(await __call("browser.tab", String(id))),
            open: async (url, opts = {}) => __browserTab(await __call("browser.open", String(url), opts)),
          },
          history: {
            search: (text, limit) => __call("browser.history", String(text), limit),
          },
          sleep: (ms) => __call("browser.sleep", ms),
        }
        """

    private static let declarations = """
        // # windows
        interface BrowserWindow { id: string; focused: boolean; spaceID: string; tabID: string | null; little: boolean }
        /** Every window, front to back. `tabID` is its selected tab. A Little Arcy window (`little`) shows a Space of
         *  its own that arcy.spaces doesn't list. */
        arcy.windows(): Promise<BrowserWindow[]>

        // # spaces
        /** `current`: shown in the frontmost window. `profile`: the Space's profile name. */
        class Space { id: string; name: string; current: boolean; profile?: string
          /** Shows this Space in the frontmost window. */
          switchTo(): Promise<void>
          /** Same as arcy.tabs.list({ space: this.id }). */
          tabs(): Promise<Tab[]> }
        /** The sidebar's Spaces, in order. */
        arcy.spaces.list(): Promise<Space[]>
        arcy.spaces.current(): Promise<Space>
        /** By ID, else by name (case-insensitive). */
        arcy.spaces.find(nameOrID: string): Promise<Space | null>

        // # tabs
        /** A snapshot of a sidebar tab: fields don't update; refresh() re-reads them. `id` stays the same across runs.
         *  `spaceID` is null for a favorite (favorites belong to a profile and show in each of its Spaces). `folder`:
         *  the nearest folder's name. `loaded`: it has a live page, which page methods need. `active`: selected in a
         *  window. */
        class Tab { id: string; title: string; url: string | null; spaceID: string | null
          kind: "favorite" | "pinned" | "unpinned"; folder?: string; loaded: boolean; active: boolean
          /** Loads url in the tab without selecting it, making its page if needed. Doesn't wait for the load. */
          navigate(url: string): Promise<void>
          /** Throw if the tab isn't loaded. */
          back(): Promise<void>; forward(): Promise<void>; reload(): Promise<void>
          /** As ⌘W: an unpinned tab goes to the archive; a pinned tab unloads its page and a favorite is deselected,
           *  both keeping their place. A page's beforeunload prompt can keep it open. */
          close(): Promise<void>
          /** Selects it, switching its window's Space if needed, and raises the window; resolves once it has a page. */
          focus(): Promise<void>
          /** Gives it a live page without selecting it, as a background tab; resolves once the page exists. */
          load(): Promise<void>
          /** pin: to the end of its Space's pinned tabs; unpin: to the top of its unpinned ones. Not for favorites. */
          pin(): Promise<void>; unpin(): Promise<void>
          /** To the top of another Space's list (a pinned tab stays pinned). Only between Spaces of one profile. */
          moveTo(space: string): Promise<void>
          refresh(): Promise<Tab> }
        /** In sidebar order. With `space` (name or ID): its profile's favorites, then the Space's pinned, then unpinned
         *  tabs. Without: every profile's favorites, then each Space's pinned and unpinned tabs. Little Arcy windows'
         *  tabs are left out of both; arcy.tabs.get finds them. */
        arcy.tabs.list(opts?: { space?: string }): Promise<Tab[]>
        /** The selected tab of the frontmost window. */
        arcy.tabs.active(): Promise<Tab | null>
        arcy.tabs.get(id: string): Promise<Tab | null>
        /** A new tab at the top of the Space's unpinned tabs (or, `pinned`, the end of its pinned ones); the frontmost
         *  window's Space unless `space` is given. Selected, raising its window, unless `background`. Resolves once
         *  its page exists, before the load finishes. */
        arcy.tabs.open(url: string, opts?: { space?: string; pinned?: boolean; background?: boolean }): Promise<Tab>

        // # history
        interface HistoryEntry { title: string; url: string; lastVisit: string | null }
        /** The current Space's profile's history, newest first, matching words of URL or title. limit: 20. */
        arcy.history.search(text: string, limit?: number): Promise<HistoryEntry[]>

        // # util
        arcy.sleep(ms: number): Promise<void>
        """
}

@MainActor
private final class ScriptBrowser {
    let engine: any BrowserApplication
    let store: SidebarStore
    let globalWindow: (UUID) -> WindowModel?

    init(engine: any BrowserApplication, store: SidebarStore, globalWindow: @escaping (UUID) -> WindowModel?) {
        self.engine = engine
        self.store = store
        self.globalWindow = globalWindow
    }

    var state: SidebarState { store.state }

    /// Little windows are panels, which `orderedWindows` leaves out; they go last.
    var orderedWindows: [WindowModel] {
        let models = store.windows
        let front = NSApp.orderedWindows.compactMap { window in models.first { $0.window === window } }
        return front + models.filter { model in !front.contains { $0 === model } }
    }

    var frontWindow: WindowModel? {
        store.windows.first { $0.window?.isKeyWindow == true } ?? orderedWindows.first
    }

    var frontGlobalWindow: WindowModel? { orderedWindows.first { $0.sidebarContext == .global } }

    func currentSpace() throws -> SidebarSpace {
        let id = frontGlobalWindow?.selectedSpaceID ?? store.lastFocusedSpaceID
        guard let space = id.flatMap { state.space($0) } ?? state.spaces.first else {
            throw ScriptError("there are no Spaces")
        }
        return space
    }

    func findSpace(_ nameOrID: String) -> SidebarSpace? {
        if let id = UUID(uuidString: nameOrID), let space = state.spaces.first(where: { $0.id == id }) { return space }
        return state.spaces.first { $0.name.compare(nameOrID, options: .caseInsensitive) == .orderedSame }
    }

    func space(_ nameOrID: String) throws -> SidebarSpace {
        guard let space = findSpace(nameOrID) else {
            throw ScriptError(
                "no Space \"\(nameOrID)\"; there are: " + state.spaces.map { "\"\($0.name)\"" }.joined(separator: ", "))
        }
        return space
    }

    func window(for spaceID: UUID?) throws -> WindowModel {
        let spaceID = try spaceID ?? currentSpace().id
        if let front = frontGlobalWindow, front.selectedSpaceID == spaceID { return front }
        guard let window = globalWindow(spaceID) else { throw ScriptError("no window could open") }
        return window
    }

    func tab(_ id: String) throws -> SidebarTab {
        guard let tab = UUID(uuidString: id).flatMap({ state.tree.tab($0) }) else {
            throw ScriptError("no tab \(id); it may have been closed")
        }
        return tab
    }

    func livePage(_ tabID: UUID) -> (any Page)? {
        store.windows.lazy.compactMap { $0.pages[tabID] }.first
    }

    func page(_ id: String) throws -> any Page {
        guard let page = livePage(try tab(id).id) else { throw ScriptError("the tab isn't loaded; call tab.load()") }
        return page
    }

    /// Pages are made asynchronously; scripts expect page methods to work once these calls resolve.
    func awaitPage(_ tabID: UUID) async throws {
        for _ in 0..<200 where livePage(tabID) == nil {
            guard state.tree.tab(tabID) != nil else { throw ScriptError("the tab closed before its page loaded") }
            try await Task.sleep(for: .milliseconds(50))
        }
        if livePage(tabID) == nil { throw ScriptError("the tab's page wasn't ready after 10 s") }
    }

    func windows() -> [[String: Any]] {
        let key = frontWindow
        return orderedWindows.map { window in
            [
                "id": window.id.uuidString, "focused": window === key, "spaceID": window.selectedSpaceID.uuidString,
                "tabID": window.selectedTabID?.uuidString ?? NSNull(), "little": window.isLittle,
            ]
        }
    }

    func spaceData(_ space: SidebarSpace) -> [String: Any] {
        var data: [String: Any] = [
            "id": space.id.uuidString, "name": space.name,
            "current": space.id == (try? currentSpace().id),
        ]
        if let profile = engine.userVisibleName(of: space.profileID), !profile.isEmpty { data["profile"] = profile }
        return data
    }

    func tabData(_ tab: SidebarTab) -> [String: Any] {
        let page = livePage(tab.id)
        let liveTitle = page?.title.isEmpty == false ? page?.title : nil
        var data: [String: Any] = [
            "id": tab.id.uuidString,
            "title": tab.customTitle ?? liveTitle ?? tab.displayTitle,
            "url": (page?.url ?? tab.url)?.absoluteString ?? NSNull(),
            "spaceID": state.space(containing: tab.id)?.id.uuidString ?? NSNull(),
            "kind": state.isFavorite(tab.id) ? "favorite" : state.isPinned(tab.id) ? "pinned" : "unpinned",
            "loaded": page != nil,
            "active": store.windows.contains { $0.selectedTabID == tab.id },
        ]
        if let folder = state.folderAncestors(of: tab.id).first.flatMap({ state.tree.folder($0) }) {
            data["folder"] = folder.displayTitle
        }
        return data
    }

    func tabs(space nameOrID: String?) throws -> [[String: Any]] {
        if let nameOrID {
            let space = try space(nameOrID)
            return state.selectableTabs(in: space.id).map(tabData)
        }
        let favorites = state.profiles.flatMap { state.tree.tabs(under: $0.favoritesRootID) }
        return (favorites + state.spaces.flatMap { state.tabs(in: $0.id) }).map(tabData)
    }

    func switchSpace(_ nameOrID: String) throws {
        let space = try space(nameOrID)
        guard let window = frontGlobalWindow ?? globalWindow(space.id) else {
            throw ScriptError("no window could open")
        }
        window.exitLibrary()
        window.selectSpace(space.id)
    }

    func open(_ address: String, options: [String: Any]) async throws -> [String: Any] {
        guard let url = URL(string: address), url.scheme != nil else {
            throw ScriptError("\"\(address)\" isn't an absolute URL; include the scheme, as https://")
        }
        let spaceID = try (options["space"] as? String).map { try space($0).id } ?? currentSpace().id
        let window = try window(for: spaceID)
        let tabID = window.openBackgroundTab(url, in: spaceID, pinned: options["pinned"] as? Bool ?? false)
        if options["background"] as? Bool != true { window.show(tabID) }
        try await awaitPage(tabID)
        return tabData(try tab(tabID.uuidString))
    }

    func navigate(_ id: String, to address: String) async throws {
        guard let url = URL(string: address), url.scheme != nil else {
            throw ScriptError("\"\(address)\" isn't an absolute URL; include the scheme, as https://")
        }
        let tab = try tab(id)
        try window(holding: tab.id).loadInBackground(tab.id, url: url)
        try await awaitPage(tab.id)
    }

    func load(_ id: String) async throws {
        let tab = try tab(id)
        try window(holding: tab.id).loadInBackground(tab.id)
        try await awaitPage(tab.id)
    }

    func focus(_ id: String) async throws {
        let tab = try tab(id)
        try window(holding: tab.id).show(tab.id)
        try await awaitPage(tab.id)
    }

    func close(_ id: String) throws {
        let tab = try tab(id)
        try window(holding: tab.id).close(tab.id)
    }

    /// The window with the tab's page or selection, else a global one on its Space; a favorite's falls back to the
    /// frontmost.
    private func window(holding tabID: UUID) throws -> WindowModel {
        if let window = store.windows.first(where: { $0.pages[tabID] != nil || $0.selectedTabID == tabID }) {
            return window
        }
        return try window(for: state.space(containing: tabID).map(\.id).flatMap { state.isGlobal($0) ? $0 : nil })
    }

    func setPinned(_ id: String, _ pinned: Bool) throws {
        let tab = try tab(id)
        guard !state.isFavorite(tab.id) else { throw ScriptError("a favorite can't be pinned or unpinned") }
        if state.isPinned(tab.id) != pinned { store.edit { $0.togglePin(tab.id) } }
    }

    /// Arcy's own: a move across profiles asks the user first in the UI, so scripts are kept to one profile.
    func move(_ id: String, to nameOrID: String) throws {
        let tab = try tab(id)
        let space = try space(nameOrID)
        guard let from = state.space(containing: tab.id) else { throw ScriptError("a favorite can't move to a Space") }
        guard from.id != space.id else { return }
        guard from.profileID == space.profileID else {
            throw ScriptError(
                "\"\(space.name)\" is in another profile; tabs can only move between Spaces of one profile")
        }
        let itemID = state.splitViewID(containing: tab.id) ?? tab.id
        try window(holding: tab.id).moveItems([itemID], toSpace: space.id)
    }

    func history(_ text: String, limit: Int) async -> [[String: Any]] {
        let profileID = (try? currentSpace().profileID) ?? SidebarProfile.defaultID
        let entries = await engine.browserContext(id: profileID).history(matching: text, maxResults: max(1, limit))
        let formatter = ISO8601DateFormatter()
        return entries.map { entry in
            [
                "title": entry.title, "url": entry.url.absoluteString,
                "lastVisit": entry.visitTime.map { formatter.string(from: $0) } ?? NSNull(),
            ]
        }
    }
}
