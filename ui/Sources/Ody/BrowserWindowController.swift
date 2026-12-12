import AppKit
import DevKit
import SwiftUI

@MainActor
final class BrowserWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    /// Arc's name, less the `Optional(…)` its key has around the bundle ID: the frame the last window closed at,
    /// which a window opened with none open cascades from.
    private static let frameName = "\(Bundle.main.bundleIdentifier ?? "Ody").mainWindowAutosaveFrame"

    let model: WindowModel
    /// None in a Little window, which has no sidebar to lay out.
    private let layout: WindowLayoutController?
    private let engine: any BrowserApplication
    private let store: SidebarStore
    private let didClose: (BrowserWindowController) -> Void
    private var asking = false
    private var isClosing = false
    private let filePreview = WindowPreviewPanel()
    private let extensionPopup = ExtensionPopupWindow()
    private var modalItemSwitcher: (state: ModalItemSwitcher, controller: ModalItemSwitcherWindowController)?
    private var fullscreenPage: FullscreenPage?
    private var webDialog: WebDialogWindowController?
    private var viewTimer: Task<Void, Never>?
    private var isPlacingLittleWindow = false
    /// As Arc's `BrowserWindow.windowButtons`: the title bar's own, taken before the sidebar's header makes its set,
    /// which the window would hand out in their place. They show only in full screen.
    private let windowButtons: [NSButton]
    private var littleLayout: ModalWindowLayoutController?
    private let littleMoveMenu = LittleBrowserMoveMenuWindowController()

    init(
        id: UUID, style: WindowStyle, engine: any BrowserApplication, store: SidebarStore,
        downloads: DownloadsStore, pictureInPicture: PictureInPicture, softwareUpdate: SoftwareUpdate, spaceID: UUID,
        restoring record: WindowRecord? = nil, didClose: @escaping (BrowserWindowController) -> Void
    ) {
        self.engine = engine
        self.store = store
        self.didClose = didClose
        model = WindowModel(
            id: id, style: style, engine: engine, store: store, downloads: downloads,
            pictureInPicture: pictureInPicture, softwareUpdate: softwareUpdate, spaceID: spaceID)
        // As Arc's: a window that comes back is on its Space from its first frame, so before the layout reads it.
        if let record { model.restore(record) }
        let isLittle = model.isLittle
        layout = isLittle ? nil : WindowLayoutController(model: model)
        let window: NSWindow =
            isLittle
            ? LittleBrowserWindow()
            : NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        if !isLittle { window.contentMinSize = NSSize(width: 640, height: 320) }
        // As Arc's browser windows: AppKit keeps them across a quit and hands them back by the window's ID.
        window.identifier = NSUserInterfaceItemIdentifier(id.uuidString)
        window.restorationClass = ApplicationDelegate.self
        // As Arc's: an incognito window is never handed back. A Little one is, and is refused there.
        window.isRestorable = model.sidebarContext != .incognito
        windowButtons = [.closeButton, .miniaturizeButton, .zoomButton].compactMap(window.standardWindowButton)
        windowButtons.forEach { $0.isHidden = true }
        super.init(window: window)
        window.contentViewController = layout ?? LittleWindowViewController(model: model)
        if !isLittle { window.setContentSize(NSSize(width: 1100, height: 760)) }
        window.delegate = self
        if let little = window as? LittleBrowserWindow,
            let content = little.contentViewController as? LittleWindowViewController
        {
            little.onCancel = { [weak model] in model?.little?.showsMoveMenu = false }
            little.dismiss = { [weak self] finish in
                if let self { dismissLittleWindow(finish) } else { finish() }
            }
            content.loadViewIfNeeded()
            littleLayout = ModalWindowLayoutController(window: little, card: content.card)
        }
        model.bringToFront = { [weak window, weak model] in
            if let little = window as? LittleBrowserWindow {
                little.show(on: model?.little?.session.screen, isNew: false)
            } else {
                window?.makeKeyAndOrderFront(nil)
            }
        }
        model.window = window
        model.undoManager = ArcUndoManager(window.undoManager) { [weak model] in model?.perform($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func open(
        cascadingFrom previous: NSWindow?, littleFrame: NSRect? = nil, initialAnimation: WindowInitialAnimation? = nil
    ) {
        guard let window else { return }
        engine.attachWindow(window, id: model.id)
        store.addWindow(model)
        model.ensureBrowsersCreated()
        // As Arc's: a link's window opens covering its screen, its card growing out of the pointer, and takes its
        // frame once the card has settled. One from the menu or the hot key is at its frame at once.
        var presentation: (source: NSPoint, frame: NSRect)?
        if let littleFrame {
            if case .center(let source) = model.little?.session.preferredFrame.anchor, let littleLayout {
                isPlacingLittleWindow = true
                littleLayout.apply(.screen(contentRect: littleFrame))
                presentation = (source, littleFrame)
            } else {
                placeLittleWindow(at: littleFrame)
            }
            observeLittlePresentation()
        } else if let from = previous?.frame ?? (window.setFrameUsingName(Self.frameName) ? window.frame : nil) {
            // As seen in Arc: a step on from the saved frame too.
            window.setFrameTopLeftPoint(window.cascadeTopLeft(from: NSPoint(x: from.minX, y: from.maxY)))
        } else {
            window.center()
        }
        if let little = window as? LittleBrowserWindow {
            little.show(on: model.little?.session.screen, isNew: true)
        } else {
            window.makeKeyAndOrderFront(nil)
        }
        // As Arc's `WindowViewController`: from the run loop, when the window has the frame it came back with.
        if case .shimmer = initialAnimation { DispatchQueue.main.async { window.shimmer() } }
        if let presentation, let littleLayout {
            littleLayout.apply(.screen(contentRect: presentation.frame))
            littleLayout.present(from: presentation.source) { [weak self] in
                littleLayout.apply(.intrinsic(rect: presentation.frame))
                littleLayout.endTransition()
                self?.isPlacingLittleWindow = false
            }
        }
        observeTitle()
        observeFilePreview()
        observeLittleMoveMenu()
        observeExtensionPopup()
        observeModalItemSwitcher()
        observeWebDialog()
        observeFullscreenPage()
        // As Arc's per-window timer: each minute the shown tab counts as viewed, unless the window is fully hidden.
        viewTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard let self, !Task.isCancelled else { return }
                if self.window?.occlusionState.contains(.visible) == true { model.markShownViewed() }
            }
        }
    }

    private func placeLittleWindow(at frame: NSRect) {
        isPlacingLittleWindow = true
        window?.setFrame(frame, display: true)
        isPlacingLittleWindow = false
    }

    /// As seen in Arc: the bar's window becomes the page's in one step, about the bar's centre, and takes its
    /// smallest size from then on.
    private func observeLittlePresentation() {
        let presented = withObservationTracking {
            model.little?.isPresented == true
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeLittlePresentation() }
        }
        guard let window, presented, window.minSize != LittleBrowserFrame.minSize else { return }
        if window.frame.size == LittleBrowserFrame.barSize {
            placeLittleWindow(at: LittleBrowserFrame.page(growingFrom: window.frame, on: window.screen))
        }
        window.minSize = LittleBrowserFrame.minSize
        Task { [weak model] in
            try? await Task.sleep(for: .seconds(0.3))
            model?.showLittleTipIfDue()
        }
    }

    /// As Arc's close: the window floats if it is key, and a link's puts its card back towards the point it came
    /// from; one from the menu or the hot key just goes.
    private func dismissLittleWindow(_ finish: @escaping () -> Void) {
        guard let window, let littleLayout, window.isVisible, !window.isMiniaturized,
            !window.styleMask.contains(.fullScreen)
        else { return finish() }
        if window.isKeyWindow {
            window.level = .floating
            (window as? NSPanel)?.isFloatingPanel = true
        }
        guard case .center(let source) = model.little?.session.preferredFrame.anchor else { return finish() }
        isPlacingLittleWindow = true
        if !littleLayout.isScreenSized { littleLayout.apply(.screen(contentRect: window.frame)) }
        littleLayout.dismiss(to: source, completion: finish)
    }

    /// As Arc's Peek layout controller: the frame is kept when a page window is moved or its resize ends.
    private func saveLittleFrame() {
        guard let window, model.little?.isPresented == true, !isPlacingLittleWindow,
            !window.styleMask.contains(.fullScreen)
        else { return }
        LittleBrowserFrame.save(window.frame)
    }

    /// Arc's `WindowConstants.isLittleArc`, which its restore reads to refuse a Little window.
    static let isLittleArcKey = "isLittleArc"
    /// Arc's `WindowConstants.isMiniaturized` and `isFullscreen`, which its restore reads to pick a window's entrance.
    static let isMiniaturizedKey = "isMiniaturized"
    static let isFullscreenKey = "isFullscreen"

    func window(_ window: NSWindow, willEncodeRestorableState state: NSCoder) {
        state.encode(model.isLittle, forKey: Self.isLittleArcKey)
        state.encode(window.isMiniaturized, forKey: Self.isMiniaturizedKey)
        state.encode(window.styleMask.contains(.fullScreen), forKey: Self.isFullscreenKey)
    }

    func windowDidMove(_ notification: Notification) { saveLittleFrame() }
    func windowDidEndLiveResize(_ notification: Notification) { saveLittleFrame() }

    private func observeFilePreview() {
        let shown = withObservationTracking {
            model.previewedDownload != nil || model.previewedMedia != nil
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeFilePreview() }
        }
        guard let window else { return }
        if shown {
            filePreview.show(over: window, onClose: model.closeFilePreview) { PreviewContent(model: model) }
        } else {
            filePreview.close()
        }
    }

    private func observeLittleMoveMenu() {
        let shown = withObservationTracking {
            model.little?.showsMoveMenu == true
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeLittleMoveMenu() }
        }
        guard let window else { return }
        if shown { littleMoveMenu.show(over: window, model: model) } else { littleMoveMenu.close() }
    }

    private func observeExtensionPopup() {
        let popup = withObservationTracking {
            _ = model.extensionPopup?.size
            return model.extensionPopup
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeExtensionPopup() }
        }
        guard let window, let popup else { return extensionPopup.close() }
        extensionPopup.show(popup, over: window) { [weak self] in self?.model.closeExtensionPopup() }
    }

    /// As Arc's `WindowViewController`: the switcher's window controller lives as long as the window's switcher.
    private func observeModalItemSwitcher() {
        let switcher = withObservationTracking {
            model.modalItemSwitcher
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeModalItemSwitcher() }
        }
        guard modalItemSwitcher?.state !== switcher else { return }
        modalItemSwitcher?.controller.close()
        modalItemSwitcher = nil
        guard let window, let switcher else { return }
        let controller = ModalItemSwitcherWindowController(model: model, switcher: switcher, parent: window)
        modalItemSwitcher = (switcher, controller)
        controller.beginObservingEvents()
    }

    private func observeFullscreenPage() {
        let (page, origin, presentingControls) = withObservationTracking {
            let page = model.frontPage
            return (
                page, page?.fullscreenOrigin,
                model.commandBar != nil || model.dialog != nil
                    || model.permissionRequest != nil || model.extensionRequest != nil
            )
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeFullscreenPage() }
        }
        if let current = fullscreenPage, current.page.id != page?.id || origin == nil || presentingControls {
            fullscreenPage = nil
            current.dismiss(refocus: current.page.id == page?.id && !presentingControls)
            if current.page.id != page?.id { current.page.exitFullscreen() }
        }
        guard !isClosing, let page, let origin, let content = window?.contentView else { return }
        if presentingControls { return page.exitFullscreen() }
        if let fullscreenPage {
            fullscreenPage.showHint(for: origin)
        } else {
            fullscreenPage = FullscreenPage(page: page, in: content, origin: origin)
            if fullscreenPage == nil { page.exitFullscreen() }
        }
    }

    private func observeWebDialog() {
        let dialog = withObservationTracking {
            model.webDialog
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeWebDialog() }
        }
        guard webDialog?.dialog !== dialog else { return }
        webDialog?.end()
        webDialog = nil
        guard let window, let dialog else { return }
        let controller = WebDialogWindowController(dialog: dialog)
        webDialog = controller
        controller.begin(on: window)
    }

    private func observeTitle() {
        let title = withObservationTracking {
            _ = model.peek
            return model.selectedTab.map(model.title(for:)) ?? ""
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeTitle() }
        }
        if let window, model.isLittle {
            // As Arc's: the Window menu item alone has the prefix.
            window.title = title.isEmpty ? "Little Ody" : title
            if !title.isEmpty { NSApp.changeWindowsItem(window, title: "Little Ody — \(title)", filename: false) }
        } else {
            window?.title = model.peek != nil ? model.space?.name ?? "Ody" : title.isEmpty ? "Ody" : title
        }
    }

    /// AppKit doesn't encode the window's state again once it is full screen or back out of it.
    func windowDidEnterFullScreen(_ notification: Notification) {
        windowButtons.forEach { $0.isHidden = false }
        window?.invalidateRestorableState()
    }
    func windowWillExitFullScreen(_ notification: Notification) { windowButtons.forEach { $0.isHidden = true } }
    func windowDidExitFullScreen(_ notification: Notification) { window?.invalidateRestorableState() }

    func windowDidBecomeKey(_ notification: Notification) {
        model.noteFocusedSpace()
        model.refreshLiveFolders()
        model.updateLittleDestination()
        model.showSelected()
        if model.regionCapture.hasResult { return }
        // As Arc's: DevTools that had the keyboard keep it.
        let devTools = model.page?.devTools.view
        if let devTools, (window?.firstResponder as? NSView)?.isDescendant(of: devTools) == true { return }
        // As Arc's: the find bar's field keeps the keyboard. Ody's own: so does an inline sidebar rename.
        let field = ((window?.firstResponder as? NSText)?.delegate as AnyObject?) as? NSTextField
        if field is FindInPageTextField || field is InlineRenameTextField { return }
        if model.dialog == nil { model.page?.activate() }
    }

    /// As Arc's: a Little window that is still its bar alone closes when it stops being key, whatever took the key.
    func windowDidResignKey(_ notification: Notification) {
        model.regionCapture.windowResignedKey()
        if model.little?.isPresented == false, !isClosing { window?.close() }
    }

    /// Only the last window asks, as Arc's does: another one takes the pages over.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard store.windows.count == 1 else { return true }
        guard !asking else { return false }
        asking = true
        Task {
            if await engine.askToLeave(windowID: model.id) { sender.close() }
            asking = false
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        isClosing = true
        model.portraitCapture.cancel()
        model.regionCapture.cancel()
        fullscreenPage?.dismiss(refocus: false)
        fullscreenPage = nil
        viewTimer?.cancel()
        model.dismissModalItemSwitcher()
        modalItemSwitcher?.controller.close()
        filePreview.close()
        littleMoveMenu.close()
        extensionPopup.close()
        webDialog?.end()
        if let window, !model.isLittle, !window.styleMask.contains(.fullScreen) {
            window.saveFrame(usingName: Self.frameName)
        }
        model.dropAll()
        store.removeWindow(model)
        engine.closeWindow(id: model.id)
        didClose(self)
        model.afterClose?()
    }

    @objc func goBack(_ sender: Any?) { model.goBack(model.frontPage) }
    @objc func goForward(_ sender: Any?) { model.frontPage?.goForward() }
    @objc func reload(_ sender: Any?) { model.frontPage?.reload() }
    @objc func forceReload(_ sender: Any?) { model.frontPage?.reloadBypassingCache() }
    @objc func stopLoading(_ sender: Any?) { model.frontPage?.stopLoading() }
    @objc func resetZoom(_ sender: Any?) { model.zoom(.reset) }
    @objc func zoomIn(_ sender: Any?) { model.zoom(.in) }
    @objc func zoomOut(_ sender: Any?) { model.zoom(.out) }
    @objc func capturePage(_ sender: Any?) {
        if let page = model.frontPage { model.startRegionCapture(on: page) }
    }

    @objc func capturePrettyScreenshot(_ sender: Any?) {
        if let page = model.frontPage { model.portraitCapture.capture(page: page, in: model, quick: false) }
    }

    @objc func savePageAs(_ sender: Any?) { model.frontPage?.savePage() }
    @objc func printPage(_ sender: Any?) { model.frontPage?.print() }
    @objc func viewSource(_ sender: Any?) { model.viewSource() }
    @objc func toggleDevTools(_ sender: Any?) {
        model.frontPage.map { $0.devTools.setOpen($0.devTools.display == nil) }
    }
    @objc func toggleDeveloperMode(_ sender: Any?) { model.developerMode.toggle(for: model.developerModeURL) }
    @objc func inspectElements(_ sender: Any?) { model.frontPage?.devTools.inspect() }
    @objc func javaScriptConsole(_ sender: Any?) { model.frontPage?.devTools.toggleConsole() }
    @objc func networkInspector(_ sender: Any?) { model.frontPage?.devTools.toggleNetwork() }
    /// Arc's `openInCurrentSpace:`, which a Little window answers too.
    @objc func expandPeek(_ sender: Any?) {
        if model.isLittle { model.openInLittleDestination() } else { model.expandPeek() }
    }
    @objc func showLittleMoveMenu(_ sender: Any?) { model.little?.showsMoveMenu = true }
    @objc func openLocation(_ sender: Any?) { model.openCommandBar(.currentTab) }
    @objc func newTab(_ sender: Any?) { model.openCommandBar(.newTab) }
    @objc func addSplitView(_ sender: Any?) { model.addSplitViewPane() }
    /// As seen in Arc: the same as closing the focused pane's tab.
    @objc func closeFocusedSplitViewPanel(_ sender: Any?) { model.selectedTabID.map { model.close($0) } }
    @objc func separateTabFromSplitView(_ sender: Any?) { model.selectedTabID.map(model.separateFromSplitView) }
    @objc func switchToSplitViewPane(_ sender: NSMenuItem) { model.switchToSplitViewPane(at: sender.tag - 1) }
    @objc func switchToNextSplitViewPane(_ sender: Any?) { model.switchToAdjacentSplitViewPane(offset: 1) }
    @objc func switchToPreviousSplitViewPane(_ sender: Any?) { model.switchToAdjacentSplitViewPane(offset: -1) }
    @objc func selectNextTab(_ sender: Any?) { model.selectAdjacentTab(1) }
    @objc func selectPreviousTab(_ sender: Any?) { model.selectAdjacentTab(-1) }
    @objc func cycleToNextRecentTab(_ sender: Any?) { model.highlightAdjacentRecentTab(.next) }
    @objc func cycleToPreviousRecentTab(_ sender: Any?) { model.highlightAdjacentRecentTab(.previous) }
    @objc func togglePin(_ sender: Any?) { model.togglePin() }
    @objc func focusSidebar(_ sender: Any?) {
        if let tabID = model.selectedTabID { model.expandAncestors(of: tabID) }
        layout?.revealCurrentTab()
    }
    @objc func toggleFavorite(_ sender: Any?) { model.toggleFavorite() }

    /// As Arc's Tabs ▸ New Folder… (`0x102bb03c0`): modal sheet with Create disabled while empty.
    @objc func newFolder(_ sender: Any?) {
        guard let window, model.sidebarContext == .global else { return }
        let items = model.multiSelectedItemIDs
        DialogSheet.present(on: window) { [weak model] dismiss in
            TextInputDialog(
                title: "New Folder…", text: "", placeholder: "What are you organizing?", confirmTitle: "Create",
                isValidWhenEmpty: false
            ) { title in
                dismiss()
                guard let model else { return }
                if items.isEmpty {
                    model.createFolder(in: model.selectedSpaceID, title: title)
                } else {
                    model.createFolder(wrapping: items, title: title, startEditing: false)
                }
            } onCancel: {
                dismiss()
            }
        }
    }

    /// As Arc's File ▸ New Profile: the create sheet with the window's Space ticked.
    @objc func newProfile(_ sender: Any?) {
        ProfileDialogUtils.createProfile(checking: [model.selectedSpaceID], in: model)
    }

    @objc func togglePinnedSection(_ sender: Any?) {
        if let space = model.space { model.togglePinnedSection(of: space.id) }
    }

    @objc func newSpace(_ sender: Any?) {
        model.beginSpaceCreation(after: model.selectedSpaceID)
    }

    @objc func renameSpace(_ sender: Any?) {
        if let space = model.space { TextInputDialog.renameSpace(space, in: model) }
    }

    @objc func editTheme(_ sender: Any?) {
        if let space = model.space { model.presentSpaceStyleEditor(for: space.id, from: .sidebar) }
    }

    @objc func changeProfile(_ sender: Any?) {
        if let space = model.space { ProfileDialogUtils.changeProfile(of: space, in: model) }
    }

    @objc func deleteSpace(_ sender: Any?) {
        if let space = model.space { SpaceDeletion.confirm(space, in: model) }
    }

    @objc func nextSpace(_ sender: Any?) { model.selectAdjacentSpace(1) }
    @objc func previousSpace(_ sender: Any?) { model.selectAdjacentSpace(-1) }
    @objc func focusSpace(_ sender: NSMenuItem) { model.selectSpace(at: sender.tag - 1) }

    @objc func toggleArchive(_ sender: Any?) {
        if model.showingArchive { model.exitLibrary() } else { model.viewLibrary(.archive) }
    }
    @objc func viewHistory(_ sender: Any?) { model.viewHistory() }

    @objc func toggleLibrary(_ sender: Any?) {
        if model.library != nil { model.exitLibrary() } else { model.viewLibrary() }
    }

    @objc func toggleDownloads(_ sender: Any?) {
        if model.showingDownloads { model.exitLibrary() } else { model.viewLibrary(.downloads) }
    }
    /// Not `toggleSidebar:`, which AppKit's own responders answer first, as Arc's `toggleArcSidebar:` isn't.
    @objc func toggleSidebarMode(_ sender: Any?) {
        // Ody's own: Spaces takes over the sidebar's spot, so dismiss it to reveal the result of the toggle.
        if model.library == .spaces { model.exitLibrary() }
        layout?.toggleSidebar()
    }
    @objc func restoreLastClosed(_ sender: Any?) { model.restoreLastClosed() }
    @objc func clearTabs(_ sender: Any?) { model.clearTabs() }
    @objc func copyCurrentURL(_ sender: Any?) { model.copyCurrentURLs() }
    @objc func copyCurrentURLAsMarkdown(_ sender: Any?) { model.copyCurrentURLs(asMarkdown: true) }

    /// Arc's one action for the Find items, told apart by their `NSTextFinder.Action` tags; Find and Replace and Jump
    /// to Selection do nothing, as in Arc.
    @objc(arc_performFindPanelAction:) func arcPerformFindPanelAction(_ sender: Any?) {
        switch (sender as? NSMenuItem).flatMap({ NSTextFinder.Action(rawValue: $0.tag) }) {
        case .showFindInterface?: model.beginFindInPage()
        case .nextMatch?: model.findNext(forward: true)
        case .previousMatch?: model.findNext(forward: false)
        case .setSearchString?: model.useSelectionForFind()
        default: break
        }
    }

    /// Arc's `canConsumeArrowEvents`, negated: the first responder is in AppKit text that can be edited.
    private var firstResponderEditsText: Bool {
        var view = window?.firstResponder as? NSView
        while let current = view {
            if let text = current as? NSTextView, text.isEditable { return true }
            if let field = current as? NSTextField, field.isEditable { return true }
            view = current.superview
        }
        return false
    }

    @objc func addExtension(_ sender: Any?) { model.addExtension() }
    @objc func manageExtensions(_ sender: Any?) { model.manageExtensions() }

    @objc func runExtension(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { model.runExtension(id) }
    }

    @objc func clearArchive(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "Clear the Archive?"
        alert.informativeText = "Every archived tab is removed. This can't be undone."
        alert.addButton(withTitle: "Clear")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn { model.clearArchive() }
    }

    /// The Peek when one is shown, else the multi-selection, else the selected tab, else the window.
    @objc func closeTab(_ sender: Any?) {
        let rows = model.multiSelectedTabIDs
        if model.peek != nil {
            model.closePeek()
        } else if !rows.isEmpty {
            // As seen in Arc: the rows go whatever is shown; a Favorite stays, and a split goes whole with them. Ody's
            // own: a pinned split is unloaded, as by ⌘W alone.
            let splitID = model.selectedTabID.flatMap {
                rows.contains($0) || model.state.isFavorite($0) ? nil : model.state.splitViewID(containing: $0)
            }
            let pinned = model.selectedTabID.map(model.state.isPinned) ?? false
            // The split first: a loaded row's close finishes later, and the split's would pick it to show.
            if let splitID { pinned ? model.closeSplitViewPages(splitID) : model.closeSplitView(splitID) }
            model.archiveTabs(rows)
        } else if let tabID = model.selectedTabID {
            if model.state.splitViewID(containing: tabID) != nil, model.state.isFavorite(tabID) {
                model.deselectSplitView()
            } else if model.state.isPinned(tabID), let splitID = model.state.splitViewID(containing: tabID) {
                // As seen in Arc: ⌘W on a pinned split's pane unloads the whole split.
                model.closeSplitViewPages(splitID)
            } else {
                model.close(tabID)
            }
        } else {
            window?.performClose(sender)
        }
    }

    @objc func selectTab(_ sender: NSMenuItem) {
        if let index = tabIndex(for: sender) { model.selectTab(at: index) }
    }

    private func tabIndex(for item: NSMenuItem) -> Int? {
        let count = model.selectableTabs.count
        let index = item.tag == MainMenu.lastTabTag ? count - 1 : item.tag - 1
        return index >= 0 && index < count ? index : nil
    }

    /// The window's commands wait while a dialog is up, as Arc swallows them; other windows and quit stay usable.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(showLittleMoveMenu(_:)) { return model.littleDestinationSpace != nil }
        if item.action == #selector(expandPeek(_:)), model.isLittle {
            // As seen in Arc: the Tabs menu names the Space the button does.
            item.title = "Open in \(model.littleDestinationSpace?.name ?? "")"
            return model.littleDestinationSpace != nil && model.frontPage != nil
        }
        // Arc takes Archive Tab out of the menu while a download's preview shows.
        if item.action == #selector(expandPeek(_:)) {
            // As seen in Arc: the shown Space's name, wherever Air Traffic Control sends it.
            item.title = model.peek != nil ? "Open in \(model.space?.name ?? "")" : "Expand Peek"
            return model.peek != nil
        }
        if item.action == #selector(closeTab(_:)) {
            item.isHidden = model.previewedDownload != nil || model.previewedMedia != nil
            if item.isHidden { return false }
        }
        if model.dialog != nil || model.extensionRequest != nil { return false }
        // Ody's own, as Arc's isn't traced: ⌘← and ⌘→ stay with a text field that is editing.
        let arrows = ["goBack_Alternate", "goForward_Alternate"]
        if let id = (item as? KeyBindableMenuItem)?.arcKeyBindingID, arrows.contains(id),
            window?.firstResponder is NSText
        {
            return false
        }
        // As Arc: the Create a Space panel holds back creating and editing a Space, not moving between them.
        let editsSpace = [
            #selector(newSpace(_:)), #selector(renameSpace(_:)), #selector(editTheme(_:)), #selector(changeProfile(_:)),
            #selector(newFolder(_:)),
        ]
        if model.spaceCreation != nil, let action = item.action, editsSpace.contains(action) { return false }
        // As seen in Arc: a window with a sidebar of its own has no Spaces to edit or move between and no pins, and
        // no Change Profile or New Profile at all. Favorite Tab, which Arc has in no menu, is off as Arc's command
        // bar offers none there.
        if model.sidebarContext != .global, let action = item.action {
            let hidden = [#selector(changeProfile(_:)), #selector(newProfile(_:))]
            if hidden.contains(action) {
                item.isHidden = true
                return false
            }
            let spaces = [
                #selector(newSpace(_:)), #selector(renameSpace(_:)), #selector(editTheme(_:)),
                #selector(deleteSpace(_:)), #selector(nextSpace(_:)), #selector(previousSpace(_:)),
                #selector(focusSpace(_:)), #selector(togglePin(_:)), #selector(toggleFavorite(_:)),
                #selector(togglePinnedSection(_:)), #selector(newFolder(_:)),
            ]
            if spaces.contains(action) { return false }
            // As seen in Arc: a Little window has no sidebar, Library, Archive or closed pages to bring back. Its
            // Library and Downloads items are off as Ody's own: Arc's weren't read.
            let little = [
                #selector(selectNextTab(_:)), #selector(selectPreviousTab(_:)), #selector(focusSidebar(_:)),
                #selector(clearTabs(_:)), #selector(toggleSidebarMode(_:)), #selector(toggleArchive(_:)),
                #selector(restoreLastClosed(_:)), #selector(toggleLibrary(_:)), #selector(toggleDownloads(_:)),
                #selector(selectTab(_:)),
            ]
            if model.isLittle, little.contains(action) { return false }
            // As seen in Arc: an incognito window's menus have Extensions, Library, Downloads, Archive and Clear
            // Today off; its Library still opens from the sidebar.
            let incognito = [
                #selector(addExtension(_:)), #selector(manageExtensions(_:)), #selector(toggleLibrary(_:)),
                #selector(toggleDownloads(_:)), #selector(toggleArchive(_:)), #selector(clearArchive(_:)),
                #selector(clearTabs(_:)),
            ]
            if model.sidebarContext == .incognito, incognito.contains(action) {
                let titles = [
                    #selector(toggleLibrary(_:)): "Open Library…", #selector(toggleDownloads(_:)): "View Downloads…",
                    #selector(toggleArchive(_:)): "View Archive…",
                ]
                if let title = titles[action] { item.title = title }
                return false
            }
        } else if item.action == #selector(changeProfile(_:)) || item.action == #selector(newProfile(_:)) {
            item.isHidden = false
        }
        if item.action == #selector(runExtension(_:)) {
            return model.extensionActions.contains { $0.id == item.representedObject as? String }
        }
        if item.action == #selector(togglePin(_:)) {
            guard let tabID = model.selectedTabID, !model.state.isFavorite(tabID) else { return false }
            item.title = model.state.isPinned(tabID) ? "Unpin Tab" : "Pin Tab"
            return true
        }
        if item.action == #selector(toggleDeveloperMode(_:)) {
            let url = model.developerModeURL
            item.isHidden = url == nil
            item.title =
                model.developerMode.isEnabled(for: url)
                ? "Turn off Developer Mode for this site" : "Turn on Developer Mode for this site"
            return url != nil
        }
        if item.action == #selector(toggleFavorite(_:)) {
            guard let tabID = model.selectedTabID else { return false }
            item.title = model.state.isFavorite(tabID) ? "Unfavorite Tab" : "Favorite Tab"
            return true
        }
        if item.action == #selector(togglePinnedSection(_:)) {
            let collapsed = model.space.map { model.collapsedPinnedSpaces.contains($0.id) } ?? false
            item.title = collapsed ? "Expand Pinned Tabs" : "Collapse Pinned Tabs"
            return model.space != nil && model.spaceCreation == nil
        }
        if item.action == #selector(toggleSidebarMode(_:)) {
            item.title = model.sidebarMode == .anchored ? "Hide Sidebar" : "Show Sidebar"
            return true
        }
        if item.action == #selector(focusSpace(_:)) {
            // As seen in Arc: the window's Space is ticked.
            let spaces = model.state.spaces
            item.state =
                spaces.indices.contains(item.tag - 1) && spaces[item.tag - 1].id == model.selectedSpaceID ? .on : .off
            return true
        }
        if item.action == #selector(toggleLibrary(_:)) {
            item.title = model.library != nil ? "Close Library" : "Open Library…"
            return true
        }
        if item.action == #selector(toggleDownloads(_:)) {
            item.title = model.showingDownloads ? "Hide Downloads" : "View Downloads…"
            return true
        }
        if item.action == #selector(toggleArchive(_:)) {
            item.title = model.showingArchive ? "Hide Archive" : "View Archive…"
            return true
        }
        if item.action == #selector(expandPeek(_:)) {
            // As seen in Arc: the shown Space's name, wherever Air Traffic Control sends it.
            item.title = model.peek != nil ? "Open in \(model.space?.name ?? "")" : "Expand Peek"
            return model.peek != nil
        }
        if item.action == #selector(closeTab(_:)) {
            let archives = model.selectedTabID.map { !model.state.keepsAddress($0) } ?? false
            item.title =
                model.peek != nil
                ? "Close Peek"
                : !model.multiSelectedTabIDs.isEmpty ? "Archive Tabs" : archives ? "Archive Tab" : "Close Tab"
            return true
        }
        if item.action == #selector(arcPerformFindPanelAction(_:)) {
            guard model.frontPage != nil else { return false }
            return switch NSTextFinder.Action(rawValue: item.tag) {
            case .showFindInterface?: true
            case .nextMatch?, .previousMatch?: model.isFindInPageVisible && !firstResponderEditsText
            case .setSearchString?: model.canUseSelectionForFind
            default: false
            }
        }
        return switch item.action {
        case #selector(goBack(_:)): model.canGoBack(model.frontPage)
        case #selector(goForward(_:)): model.frontPage?.canGoForward ?? false
        case #selector(stopLoading(_:)): model.frontPage?.isLoading ?? false
        case #selector(resetZoom(_:)): model.canZoom(.reset)
        case #selector(zoomIn(_:)): model.canZoom(.in)
        case #selector(zoomOut(_:)): model.canZoom(.out)
        case #selector(capturePage(_:)), #selector(capturePrettyScreenshot(_:)), #selector(savePageAs(_:)),
            #selector(printPage(_:)):
            model.frontPage != nil
        case #selector(viewSource(_:)): model.frontPage?.url != nil
        case #selector(toggleDevTools(_:)), #selector(inspectElements(_:)), #selector(javaScriptConsole(_:)),
            #selector(networkInspector(_:)):
            model.frontPage != nil
        case #selector(addSplitView(_:)): model.canAddSplitViewPane
        case #selector(closeFocusedSplitViewPanel(_:)), #selector(separateTabFromSplitView(_:)),
            #selector(switchToNextSplitViewPane(_:)), #selector(switchToPreviousSplitViewPane(_:)):
            model.presentedTabIDs.count > 1
        case #selector(switchToSplitViewPane(_:)):
            model.presentedTabIDs.count > 1 && item.tag <= model.presentedTabIDs.count
        case #selector(selectNextTab(_:)), #selector(selectPreviousTab(_:)): !model.selectableTabs.isEmpty
        case #selector(selectTab(_:)): tabIndex(for: item) != nil
        case #selector(deleteSpace(_:)): model.state.spaces.count > 1
        case #selector(restoreLastClosed(_:)): model.canRestoreLastClosed
        case #selector(clearTabs(_:)): model.canClearTabs
        // Ody's own: with no tab Arc's stays on and offers to share the Space.
        case #selector(copyCurrentURL(_:)), #selector(copyCurrentURLAsMarkdown(_:)): model.address != nil
        case #selector(clearArchive(_:)): !model.state.archive.isEmpty
        default: true
        }
    }
}
