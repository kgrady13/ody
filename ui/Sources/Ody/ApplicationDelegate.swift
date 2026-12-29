import AppKit
import DevKit

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSWindowRestoration {
    private let engine: any BrowserApplication
    private let store: SidebarStore
    private let downloads: DownloadsStore
    private let pictureInPicture: PictureInPicture
    private var windows: [BrowserWindowController] = []
    private var mainMenu: MainMenu?
    private weak var importWindow: NSWindow?
    private lazy var restoreData = RestoreDataController(store: store) { Self.relaunch() }
    private lazy var settings = SettingsWindowController(
        engine: engine, store: store, openSettings: { [weak self] in self?.openSettings($0, in: $1) },
        openHelp: { [weak self] in self?.openHelp($0) }, createProfile: { [weak self] in self?.createProfile() },
        frontProfile: { [weak self] in self?.frontWindows.first?.space?.profileID })
    private var globalHotkey: GlobalHotkeyManager?
    private let softwareUpdate = SoftwareUpdate(client: .live()) { ApplicationDelegate.relaunch() }
    private let spaceNamesWithMissingProfiles: [String]
    private var askingToQuit = false
    private var automation: AutomationServer?
    private var agentAccessObserver: (any NSObjectProtocol)?
    private var isLaunching = true
    private var pendingLinks: [URL] = []
    /// The windows AppKit asked back before the app was ready for them.
    private var pendingRestorations:
        [(id: UUID, animation: WindowInitialAnimation?, completion: (NSWindow?, (any Error)?) -> Void)] = []
    private static var current: ApplicationDelegate?
    /// Ody's own: the first launch with AppKit's restoration has no saved state yet, so `windows.json`'s windows open
    /// once the way they did before.
    static let restoresWindowsThroughAppKitKey = "restoresWindowsThroughAppKit"

    static func start(engine: any BrowserApplication) {
        let delegate = ApplicationDelegate(engine: engine)
        current = delegate
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        application.delegate = delegate
        let menu = MainMenu()
        delegate.mainMenu = menu
        menu.install(in: application, store: delegate.store)
    }

    private init(engine: any BrowserApplication) {
        self.engine = engine
        store = SidebarStore(directory: AppEngine.dataDirectory, engine: engine)
        spaceNamesWithMissingProfiles = store.resetMissingProfiles(in: engine)
        store.handProfileNames(to: engine)
        downloads = DownloadsStore(engine: engine, sidebar: store)
        pictureInPicture = PictureInPicture(store: store)
        super.init()
        store.didCreateProfile = { [weak self] in self?.settings.profileCreated($0) }
        store.showShortcut = { [weak self] in self?.settings.showShortcuts(selecting: $0) }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        AppAppearance.restore()
        AppIcon.restore()
        RestoreWindowsPreference.registerAtLaunch()
        LittleBrowserPreferences.register()
        engine.setRestoresLastSession(RestoreWindowsPreference.restoresLastSession)
    }

    /// As Arc's `AppDelegate`: AppKit hands back each window it kept, and the window comes back from its record in
    /// `windows.json` once the app is ready. A window with no record isn't restored.
    static func restoreWindow(
        withIdentifier identifier: NSUserInterfaceItemIdentifier, state: NSCoder,
        completionHandler: @escaping (NSWindow?, (any Error)?) -> Void
    ) {
        guard let current, let id = UUID(uuidString: identifier.rawValue) else { return completionHandler(nil, nil) }
        // As Arc's: a Little window comes back only on the relaunch after an automatic update, which Ody hasn't.
        guard !state.decodeBool(forKey: BrowserWindowController.isLittleArcKey) else {
            NSLog("Ody: Little Ody window %@ will not be restored.", id.uuidString)
            return completionHandler(nil, nil)
        }
        NSApplication.shared.extendStateRestoration()
        current.pendingRestorations.append((id, initialAnimation(restoring: state), completionHandler))
    }

    /// As Arc's: a window that comes back shimmers, unless it was minimised or full screen or its state doesn't say.
    private static func initialAnimation(restoring state: NSCoder) -> WindowInitialAnimation? {
        let keys = [BrowserWindowController.isMiniaturizedKey, BrowserWindowController.isFullscreenKey]
        return keys.allSatisfy { state.containsValue(forKey: $0) && !state.decodeBool(forKey: $0) } ? .shimmer : nil
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task {
            await engine.adBlocker.start()
            finishLaunching()
        }
    }

    private func finishLaunching() {
        isLaunching = false
        SiteSearchMigrations.seedOnce(in: engine)
        let saved = store.savedWindows
        let restoring = pendingRestorations
        pendingRestorations.removeAll()
        for (id, animation, completion) in restoring {
            let window = saved.first { $0.id == id }.flatMap {
                openWindow(restoring: $0, initialAnimation: animation).window
            }
            completion(window, nil)
            NSApplication.shared.completeStateRestoration()
        }
        let defaults = UserDefaults.standard
        if windows.isEmpty {
            let standard = saved.filter { $0.style.sidebarContext != nil }
            if defaults.bool(forKey: Self.restoresWindowsThroughAppKitKey) || standard.isEmpty {
                openWindow(empty: true).showFirst()
            } else {
                standard.forEach { openWindow(restoring: $0) }
            }
        }
        defaults.set(true, forKey: Self.restoresWindowsThroughAppKitKey)
        engine.finishedRestoringWindows()
        softwareUpdate.setUp()
        let offerImport = pendingLinks.isEmpty && !store.hasSavedSidebar && ArcImport.isAvailable
        openExternalLinks(pendingLinks)
        pendingLinks.removeAll()
        store.startAutoArchive()
        store.startLittleAutoArchive()
        globalHotkey = GlobalHotkeyManager(keyBindings: store.keyBindings) { [weak self] in
            self?.createOrFocusLittleWindow(.globalHotkey, profileID: nil)
        }
        startAutomation()
        NSApplication.shared.activate(ignoringOtherApps: true)
        // From the run loop, so the pages go on working under the alert: they run on the main queue.
        if !spaceNamesWithMissingProfiles.isEmpty {
            perform(#selector(warnAboutMissingProfiles), with: nil, afterDelay: 1)
        } else if offerImport {
            importBrowserData(nil)
        }
    }

    /// Follows Settings ▸ Advanced as it changes.
    private func startAutomation() {
        let context = AutomationContext(engine: engine)
        let browser = ScriptModule.browser(context, store: store) { [weak self] in self?.globalWindow(for: $0) }
        automation = AutomationServer(
            socketURL: AgentAccess.socketURL, context: context, modules: [browser, .page(context)])
        updateAutomation()
        agentAccessObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.updateAutomation() } }
    }

    private func updateAutomation() {
        guard let automation, !store.quitting, AgentAccess.isAllowed != automation.isRunning else { return }
        if AgentAccess.isAllowed { automation.start() } else { automation.stop() }
    }

    /// Arc's alert, with its words and its second's wait after the windows are back.
    @objc private func warnAboutMissingProfiles() {
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Ody"
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Missing Profile!"
        alert.informativeText = """
            Looks like one or more of your Profiles is missing from this computer. \(name) has reverted to using \
            your Default profile for space(s):

            \(spaceNamesWithMissingProfiles.joined(separator: ", "))
            """
        alert.runModal()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let links = urls.filter { ["http", "https"].contains($0.scheme?.lowercased()) && $0.host != nil }
        if isLaunching { pendingLinks.append(contentsOf: links) } else { openExternalLinks(links) }
    }

    /// As seen in Arc: in the last key window, switched to the routed Space, Most Recent being the one it shows; with
    /// none open, in a new one with no command bar. A link routed to Little Arc, or with no route while its switch
    /// is on, opens in a Little window, on the profile its host was last switched to there.
    private func openExternalLinks(_ links: [URL]) {
        let (little, routed) = (
            links.filter(store.routesToLittleWindow), links.filter { !store.routesToLittleWindow($0) }
        )
        for url in little {
            createOrFocusLittleWindow(
                .externalLink(url), profileID: LittleBrowserPreferences.preferredProfile(for: url))
        }
        guard !routed.isEmpty else { return }
        // As seen in Arc: never a Blank or incognito window, even a key one.
        let front = frontWindows.first { $0.sidebarContext == .global } ?? openWindow(empty: true)
        for url in routed {
            front.openRoutedLink(url, in: store.routedSpace(for: url, recent: front.selectedSpaceID))
        }
        front.bringToFront()
    }

    /// As Arc's `handleReopen`: with no window open, a new one with nothing selected and the command bar open.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !isLaunching && !hasVisibleWindows && windows.isEmpty { openWindow() }
        return true
    }

    /// As Arc's, whose two Little rows wait on a flag it turns on remotely.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle: "New Window", action: #selector(createNewWindow), keyEquivalent: "")
        if !engine.incognitoDisabled {
            menu.addItem(
                withTitle: "New Incognito Window", action: #selector(createNewIncognitoWindow), keyEquivalent: "")
        }
        menu.addItem(withTitle: "Show Little Ody Windows", action: #selector(showAllLittleWindows), keyEquivalent: "")
        menu.addItem(withTitle: "Close Little Ody Windows", action: #selector(closeAllLittleWindows), keyEquivalent: "")
        return menu
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// As Arc: running downloads are asked about first, then the pages; a page whose `beforeunload` handler stays
    /// cancels the quit.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        softwareUpdate.applicationWasAskedToQuit()
        Task {
            guard await confirmsCancellingDownloads() else { return sender.reply(toApplicationShouldTerminate: false) }
            for window in windows {
                guard await engine.askToLeave(windowID: window.model.id) else {
                    return sender.reply(toApplicationShouldTerminate: false)
                }
            }
            store.quitting = true
            engine.saveSessionsForQuit()
            store.saveSessionRestorationAndFreeze()
            for window in windows { window.model.archivePeeks() }
            store.saveAndFreeze()
            automation?.stop()
            engine.terminate()
        }
        return .terminateLater
    }

    /// Arc's words and keys: Return closes, Esc keeps browsing. Arc draws its own panel over the key window; a
    /// sheet there is Ody's, as for its quit warning. Closing lets the engine cancel them and delete their partial
    /// files, Ody's own: Arc's stay behind.
    private func confirmsCancellingDownloads() async -> Bool {
        guard !downloads.running.isEmpty else { return true }
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Ody"
        let alert = NSAlert()
        alert.messageText = "Downloads in progress"
        alert.informativeText = "There are downloads in progress. Closing the application will cancel them."
        alert.addButton(withTitle: "Close \(name)")
        alert.addButton(withTitle: "Keep browsing").keyEquivalent = "\u{1b}"
        guard let window = NSApplication.shared.keyWindow ?? NSApplication.shared.mainWindow else {
            return alert.runModal() == .alertFirstButtonReturn
        }
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }

    @objc func newWindow(_ sender: Any?) { openWindow() }

    /// As Arc's `onCreateNewBlankWindow`: a window on a sidebar of its own, one Space on the last focused profile;
    /// the command bar opens, as for any new window.
    @objc func blankWindow(_ sender: Any?) {
        openWindow(style: .standard(sidebarContext: .standalone), profileID: lastFocusedProfileID)
    }

    /// Ody's own: the app comes forward, which the Dock doesn't do for a row of its menu.
    @objc func createNewWindow() {
        openWindow()
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    @objc func createNewIncognitoWindow() {
        newIncognitoWindow(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    /// As Arc's `onShowAllLittleArcWindows`: on the main screen.
    @objc func showAllLittleWindows() {
        for case let little as LittleBrowserWindow in windows.map(\.window) { little.show(on: nil, isNew: false) }
    }

    /// Ody's own: as by each one's close button. What Arc's `onCloseAllLittleArcWindows` does to a window is unknown.
    @objc func closeAllLittleWindows() {
        for window in windows where window.model.isLittle { window.window?.performClose(nil) }
    }

    /// Arc's `newLittleBrowserWindow:`.
    @objc func newLittleBrowserWindow(_ sender: Any?) { createOrFocusLittleWindow(.mainMenu, profileID: nil) }

    /// As Arc's `createOrFocusLittleBrowserWindow`. A link goes to the Little window that was opened on that very
    /// address, as a new page in front; anything else makes a window, on the profile given or, as Arc's
    /// `lastUsedProfileFromStandardWindow`, the one of the last key window that is neither incognito nor Little, else
    /// the engine's first. A link's window opens on its page, the others on the command bar alone.
    @discardableResult
    private func createOrFocusLittleWindow(
        _ entryPoint: LittleBrowserEntryPoint, profileID: UUID?, page: (page: any Page, url: URL)? = nil
    ) -> WindowModel {
        let session = LittleBrowserSession(entryPoint: entryPoint)
        if let url = entryPoint.url, let open = frontLittleWindows.first(where: { $0.reusesLittleWindow(for: url) }) {
            open.openLittleLink(url)
            // As Arc's `updateSession`: the window takes the new session, and its tip is looked at again.
            open.little?.session = session
            open.showLittleTipIfDue()
            open.bringToFront()
            return open
        }
        let standard = frontWindows.first { $0.sidebarContext == .global || $0.sidebarContext == .standalone }
        let profileID =
            profileID.flatMap { store.state.profile($0)?.id } ?? standard?.space?.profileID
            ?? engine.allProfiles().first ?? SidebarProfile.defaultID
        let opensPage = entryPoint.url != nil || page != nil
        let model = openWindow(
            style: .little(
                LittleBrowserState(
                    session: session, profile: profileID,
                    shouldShowProfileIndicators: store.state.hasMultipleProfilesInUse,
                    modalState: opensPage ? .presented : .initial)),
            profileID: profileID, empty: opensPage)
        if let page {
            model.adoptLittlePage(page.page, url: page.url)
        } else if let url = entryPoint.url {
            model.newTab(url)
        }
        return model
    }

    /// As Arc's: the Space the front-most standard window of the profile shows, else the profile's first.
    private func littleDestination(for profileID: UUID) -> UUID? {
        frontWindows.first { $0.sidebarContext == .global && $0.space?.profileID == profileID }?.selectedSpaceID
            ?? store.state.spaces.first { $0.profileID == profileID }?.id
    }

    private var lastFocusedSpaceID: UUID {
        (store.state.spaces.first { $0.id == store.lastFocusedSpaceID } ?? store.state.spaces[0]).id
    }

    /// As Arc's `WindowsData.lastFocusedProfile`: the Space's profile of the frontmost window that isn't incognito,
    /// else the default one.
    private var lastFocusedProfileID: UUID {
        frontWindows.first { $0.sidebarContext != .incognito }?.space?.profileID ?? SidebarProfile.defaultID
    }

    /// As Arc's `newIncognitoWindow:`: a window on the incognito context of the last focused profile, as Arc's
    /// `createWindow` takes it for the incognito style, with its own sidebar kept in memory; the command bar opens,
    /// as for any new window.
    @objc func newIncognitoWindow(_ sender: Any?) {
        guard !engine.incognitoDisabled else {
            return NSLog("Ody: attempted to create an incognito window but incognito is disabled.")
        }
        openWindow(style: .standard(sidebarContext: .incognito), profileID: lastFocusedProfileID)
    }

    /// As Arc's `onOpenLinkInIncognitoWindow`: a new tab at the top of the newest incognito window, whatever its
    /// profile, which comes forward, else of a new one with no command bar.
    private func openLinkInIncognitoWindow(_ url: URL, profileID: UUID) {
        guard !engine.incognitoDisabled else { return }
        let model =
            windows.last { $0.model.sidebarContext == .incognito }?.model
            ?? openWindow(style: .standard(sidebarContext: .incognito), profileID: profileID, empty: true)
        model.bringToFront()
        model.newTab(url)
    }

    /// As Arc's `createTabInNewWindow(url:isIncognito:)`, as seen in Arc: an incognito window's link opens a new
    /// incognito window; a global window's, from inside a Peek, a global one on its Space; and a Blank Window's a
    /// global one on the last key global window's Space. At the top of its tabs, selected, with no command bar,
    /// cascaded from the source. With no global window open, the first Space is Ody's own.
    private func openURLInNewWindow(_ url: URL, from source: WindowModel) {
        if source.sidebarContext == .incognito {
            openWindow(
                from: source, style: .standard(sidebarContext: .incognito), profileID: source.shownProfileID,
                empty: true
            ).newTab(url)
        } else {
            let global = source.sidebarContext == .global ? source : frontWindows.first { $0.sidebarContext == .global }
            openWindow(from: source, on: global?.selectedSpaceID ?? store.state.spaces[0].id, empty: true).newTab(url)
        }
    }

    /// AppKit's About panel with the engine's line under the version, as Arc's window words it, and no copyright.
    @objc func showAbout(_ sender: Any?) {
        let info = Bundle.main.infoDictionary ?? [:]
        var version =
            "\(info["CFBundleShortVersionString"] as? String ?? "") (\(info["CFBundleVersion"] as? String ?? ""))"
        if let chromium = engine.chromiumVersion { version += "\nChromium Engine Version \(chromium)" }
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationVersion: version, .version: "", NSApplication.AboutPanelOptionKey(rawValue: "Copyright"): "",
        ])
    }
    /// Arc's name for it, by which macOS 26 gives the menu item its gear.
    @objc func showPreferences(_ sender: Any?) { settings.showWindow(nil) }
    /// As Arc's: http, then https. macOS asks before it changes either.
    @objc func setAsDefaultBrowser(_ sender: Any?) {
        Task {
            for scheme in ["http", "https"] {
                try? await NSWorkspace.shared.setDefaultApplication(
                    at: Bundle.main.bundleURL, toOpenURLsWithScheme: scheme)
            }
        }
    }
    /// As Arc's reducer: an update that is ready asks to restart, in Arc's words. Arc draws its own panel over the
    /// key window; a sheet there is Ody's, as for its quit warning.
    @objc func checkForUpdates(_ sender: Any?) {
        guard softwareUpdate.availableUpdate != nil else { return softwareUpdate.checkForUpdates() }
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Ody"
        let alert = NSAlert()
        alert.messageText = "\(name) is ready to update!"
        alert.informativeText = "Restart required."
        alert.addButton(withTitle: "Restart")
        alert.addButton(withTitle: "Cancel")
        guard let window = NSApplication.shared.keyWindow ?? NSApplication.shared.mainWindow else {
            if alert.runModal() == .alertFirstButtonReturn { softwareUpdate.performUpdate() }
            return
        }
        alert.beginSheetModal(for: window) { [softwareUpdate] response in
            if response == .alertFirstButtonReturn { MainActor.assumeIsolated { softwareUpdate.performUpdate() } }
        }
    }
    func showSettingsPane(_ pane: SettingsPane, showAirTrafficControl: Bool = false) {
        settings.showPane(pane, showAirTrafficControl: showAirTrafficControl)
    }
    func openChromiumSettings(_ page: ChromiumSettings, in profileID: UUID) { openSettings(page, in: profileID) }
    @objc func toggleToolbar(_ sender: Any?) { PageToolbar.isShown.toggle() }
    @objc func toggleGlassMode(_ sender: Any?) { GlassMode.isOn.toggle() }
    @objc func setAutomaticAppearance(_ sender: Any?) { AppAppearance.set(nil) }
    @objc func setLightAppearance(_ sender: Any?) { AppAppearance.set(.aqua) }
    @objc func setDarkAppearance(_ sender: Any?) { AppAppearance.set(.darkAqua) }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let appearances: [Selector: NSAppearance.Name?] = [
            #selector(setAutomaticAppearance(_:)): nil, #selector(setLightAppearance(_:)): .aqua,
            #selector(setDarkAppearance(_:)): .darkAqua,
        ]
        if let action = item.action, let name = appearances[action] {
            item.state = AppAppearance.current == name ? .on : .off
            // As Arc: not while Settings is key.
            return !(NSApplication.shared.keyWindow?.windowController is SettingsWindowController)
        }
        if item.action == #selector(blankWindow(_:)) || item.action == #selector(newIncognitoWindow(_:)) {
            // As Arc: not while Settings is key, and incognito not while it is disabled.
            guard !(NSApplication.shared.keyWindow?.windowController is SettingsWindowController) else { return false }
            return item.action == #selector(blankWindow(_:))
                || !engine.incognitoDisabled
        }
        if item.action == #selector(checkForUpdates(_:)) {
            item.title = softwareUpdate.checkForUpdatesMenuTitle
            return softwareUpdate.checkForUpdatesMenuItemEnabled
        }
        if item.action == #selector(showAllLittleWindows) || item.action == #selector(closeAllLittleWindows) {
            return windows.contains { $0.model.isLittle }
        }
        if item.action == #selector(toggleGlassMode(_:)) {
            item.state = GlassMode.isOn ? .on : .off
            return GlassMode.isAvailable
        }
        if item.action == #selector(toggleToolbar(_:)) {
            item.title = PageToolbar.isShown ? "Hide Toolbar" : "Show Toolbar"
            // As seen in Arc: not while the window shows a split, which has no window toolbar.
            let controller = NSApplication.shared.keyWindow?.windowController as? BrowserWindowController
            return (controller?.model.presentedTabIDs.count ?? 0) < 2
        }
        return true
    }

    /// As Arc: ⌘Q and Quit ask first while the warning is on, before any page is asked; quitting from the Dock or
    /// at logout doesn't.
    @objc func quit(_ sender: Any?) {
        // As Arc's `userQuitApp:`: a key Little window that is its bar alone closes first.
        if let key = windows.first(where: { $0.window?.isKeyWindow == true }), key.model.little?.isPresented == false {
            key.window?.close()
        }
        guard QuitWarning.isOn else { return terminateFromRunLoop() }
        guard !askingToQuit else { return }
        askingToQuit = true
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Ody"
        let alert = NSAlert()
        alert.messageText = "Quit \(name)?"
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Quit, and don't ask again")
        let answer: @MainActor (NSApplication.ModalResponse) -> Void = { [weak self] response in
            self?.askingToQuit = false
            guard response != .alertSecondButtonReturn else { return }
            if response == .alertThirdButtonReturn { QuitWarning.isOn = false }
            self?.terminateFromRunLoop()
        }
        if let window = NSApplication.shared.keyWindow ?? NSApplication.shared.mainWindow {
            alert.beginSheetModal(for: window) { response in MainActor.assumeIsolated { answer(response) } }
        } else {
            answer(alert.runModal())
        }
    }
    /// Quitting waits on pages' prompts, which run on the main queue, so it starts from the run loop: never inside
    /// the engine's task that delivered ⌘Q from a focused page, nor under a sheet that is still closing.
    private func terminateFromRunLoop() {
        NSApplication.shared.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
    }

    @objc func importBrowserData(_ sender: Any?) {
        if let importWindow {
            importWindow.makeKeyAndOrderFront(nil)
            return
        }
        let model = frontWindows.first { $0.sidebarContext == .global } ?? openWindow(empty: true)
        guard let window = model.window, window.attachedSheet == nil else { return }
        model.bringToFront()
        importWindow = window
        // AppKit doesn't quit under a sheet, so the import's restart closes it first.
        var relaunches = false
        var succeeded = false
        let ended = { [weak self, weak model] in
            self?.importWindow = nil
            if relaunches { Self.relaunch() }
            if succeeded { model?.present(.importSucceeded, at: .window) }
        }
        DialogSheet.present(on: window, onDismiss: ended) { dismiss in
            BrowserImportView(
                store: store, engine: engine, currentSpace: { [weak model] in model?.selectedSpaceID },
                dismiss: dismiss,
                succeed: {
                    succeeded = true
                    dismiss()
                },
                relaunch: {
                    relaunches = true
                    dismiss()
                }
            ) { [weak model] id in
                model?.closeCommandBar()
                model?.exitLibrary()
                model?.selectSpace(id)
            }
        }
    }

    @objc func restoreData(_ sender: Any?) { restoreData.show() }
    @objc func simulateSoftwareUpdate(_ sender: Any?) { softwareUpdate.simulateUpdateAvailable() }

    /// As Arc's help links in Settings: a new tab in the frontmost global window's Space, which comes forward while
    /// Settings stays open; as seen in Arc, a window with a sidebar of its own is passed over. A new window when none
    /// is open is Ody's own.
    private func openHelp(_ url: URL) {
        let model = frontWindows.first { $0.sidebarContext == .global } ?? openWindow()
        model.bringToFront()
        model.newTab(url)
    }

    /// As Arc: Settings closes, except for Advanced's More Settings…, then the page opens as a new tab at the top of a Space of the profile, in a window
    /// showing one, else in the frontmost window, which moves to one, and never a window with a sidebar of its own,
    /// as Arc's `openURLInStandardWindow` picks. A profile without a Space gets no page. Which of its Spaces, and a
    /// new window when none is open, are Ody's own.
    private func openSettings(_ page: ChromiumSettings, in profileID: UUID) {
        if page != .settings { settings.close() }
        guard let space = store.state.spaces.first(where: { $0.profileID == profileID }) else { return }
        let windows = frontWindows.filter { $0.sidebarContext == .global }
        let model = windows.first { $0.space?.profileID == profileID } ?? windows.first ?? openWindow(on: space.id)
        if model.space?.profileID != profileID { model.selectSpace(space.id) }
        model.bringToFront()
        model.newTab(page.url)
    }

    /// As Arc's + in Settings: the create sheet goes on the last key browser window, which comes forward, a Blank or
    /// incognito one too, as seen in Arc. With no browser window there is none.
    private func createProfile() {
        guard let model = frontWindows.first else { return }
        model.bringToFront()
        ProfileDialogUtils.createProfile(in: model)
    }

    /// As Arc's `moveItemsToGlobalDestination`, in the windows' front-to-back order: the first global window on the
    /// Space, else the first global one, else a new one on the Space with nothing selected and no command bar.
    private func globalWindow(for spaceID: UUID) -> WindowModel {
        let global = frontWindows.filter { $0.sidebarContext == .global }
        return global.first { $0.selectedSpaceID == spaceID } ?? global.first ?? openWindow(on: spaceID, empty: true)
    }

    private var frontWindows: [WindowModel] {
        NSApplication.shared.orderedWindows.compactMap { window in windows.first { $0.window === window }?.model }
    }

    /// Front to back, by window number: `orderedWindows` has no panels, which Little windows are.
    private var frontLittleWindows: [WindowModel] {
        (NSWindow.windowNumbers(options: []) ?? []).compactMap { number in
            windows.first { $0.window?.windowNumber == number.intValue && $0.model.isLittle }?.model
        }
    }

    /// Quits and opens the bundle again once this process is gone, with the engine and data directory it was
    /// given, as Arc does after a restore.
    private static func relaunch() {
        var open = ["open", "-n", Bundle.main.bundlePath]
        for key in ["DATA_DIRECTORY", "ENGINE"] {
            if let value = AppEngine.environment(key) { open += ["--env", "ODY_\(key)=\(value)"] }
        }
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments =
            [
                "-c",
                "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.1; done; exec \"$@\"",
                "sh",
            ]
            + open
        try? shell.run()
        NSApplication.shared.terminate(nil)
    }

    /// A new window opens on the key window's Space, or on the one asked for, else on the last focused one, as
    /// Arc's. A restored one brings its own selection. One opened for a tab of `source` opens beside it on its Space
    /// and selects the tab, as Arc's Open Link in New Window does. A window with a sidebar of its own opens on its
    /// container's Space, made here unless a restored record finds it; one whose container is gone comes back
    /// global.
    @discardableResult
    private func openWindow(
        restoring record: WindowRecord? = nil, selecting tabID: UUID? = nil, from source: WindowModel? = nil,
        on spaceID: UUID? = nil, style: WindowStyle = .standard(sidebarContext: .global), profileID: UUID? = nil,
        empty: Bool = false, initialAnimation: WindowInitialAnimation? = nil
    ) -> WindowModel {
        let key = windows.first { $0.window?.isKeyWindow == true } ?? windows.last
        let id = record?.id ?? UUID()
        var style = record?.style ?? style
        var spaceID = spaceID
        if let container = style.container(of: id) {
            if let space = store.state.containers[container] {
                spaceID = space.id
            } else if record == nil {
                var space: SidebarSpace?
                store.edit { space = $0.addContainer(container, profileID: profileID ?? SidebarProfile.defaultID) }
                spaceID = space?.id
            } else {
                style = .standard(sidebarContext: .global)
            }
        }
        let openerSpaceID = (source ?? key?.model).flatMap {
            $0.sidebarContext == .global ? $0.selectedSpaceID : nil
        }
        let controller = BrowserWindowController(
            id: id, style: style, engine: engine, store: store, downloads: downloads,
            pictureInPicture: pictureInPicture, softwareUpdate: softwareUpdate,
            spaceID: spaceID ?? openerSpaceID ?? lastFocusedSpaceID, restoring: record
        ) { [weak self] closed in
            self?.windows.removeAll { $0 === closed }
        }
        controller.model.openWindow = { [weak self, weak model = controller.model] tabID in
            self?.openWindow(selecting: tabID, from: model)
        }
        controller.model.globalWindow = { [weak self] spaceID in self?.globalWindow(for: spaceID) }
        controller.model.openLinkInIncognitoWindow = { [weak self] url, profileID in
            self?.openLinkInIncognitoWindow(url, profileID: profileID)
        }
        controller.model.openURLInNewWindow = { [weak self, weak model = controller.model] url in
            if let model { self?.openURLInNewWindow(url, from: model) }
        }
        controller.model.openLittleWindow = { [weak self] entryPoint, profileID, page in
            self?.createOrFocusLittleWindow(entryPoint, profileID: profileID, page: page)
        }
        controller.model.littleDestination = { [weak self] profileID in self?.littleDestination(for: profileID) }
        // As seen in Arc: from the key window.
        let previous = (windows.first { $0.model === source } ?? key)?.window
        let little = controller.model.little
        let littleFrame = little.map { little in
            LittleBrowserFrame.first(
                for: little.session, after: windows.last { $0.model.little?.isPresented == true }?.window)
        }
        windows.append(controller)
        controller.open(cascadingFrom: previous, littleFrame: littleFrame, initialAnimation: initialAnimation)
        controller.model.updateLittleDestination()
        if record == nil {
            if let opener = source ?? key?.model { controller.model.inheritCollapsedPinnedSpaces(from: opener) }
            if let tabID {
                controller.model.select(tabID)
            } else if !empty {
                controller.model.openCommandBar(.newTab)
            }
        }
        return controller.model
    }
}
