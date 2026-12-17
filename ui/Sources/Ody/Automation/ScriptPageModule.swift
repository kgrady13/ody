import AppKit
import DevKit
import Foundation

extension ScriptModule {
    /// Reading and acting in a tab's page over the engine's DevTools protocol server. Its prelude extends the
    /// browser module's `Tab` and `arcy`, so it loads after that module. `Tab` already has `url` and `title` fields,
    /// so the live ones are `pageURL()` and `pageTitle()`.
    static func page(_ context: AutomationContext) -> ScriptModule {
        let client = CDPClient(endpoint: { [weak context] in context?.engine.devToolsEndpoint })
        var pages: [String: CDPPage] = [:]
        func page(_ args: [Any]) async throws -> CDPPage {
            guard let live = context.page(args.optionalString(0)) else {
                throw ScriptError(
                    args.optionalString(0) == nil
                        ? "no window has a selected tab with a page"
                        : "the tab isn't loaded; call tab.load() or tab.focus() first")
            }
            guard let targetID = live.devToolsTargetID, context.engine.devToolsEndpoint != nil else {
                throw ScriptError("page control needs the Chromium engine with agent access on at launch")
            }
            context.touch(args.optionalString(0))
            live.loadIfNecessary()
            let page = pages[targetID] ?? CDPPage(client: client, targetID: targetID)
            pages[targetID] = page
            try await page.prepareViewport(
                NSApp.keyWindow?.contentView?.bounds.size ?? CGSize(width: 1280, height: 800),
                awaiting: live.url)
            return page
        }
        context.capture = { tabID in
            guard let page = try? await page(tabID.map { [$0] } ?? []),
                let shot = try? await page.send("Page.captureScreenshot", ["format": "png"]),
                let base64 = shot["data"] as? String
            else { return nil }
            return Data(base64Encoded: base64)
        }
        func int(_ value: Any?) -> Int? { (value as? NSNumber)?.intValue }
        func milliseconds(_ value: Any?, default fallback: Int) -> Duration {
            .milliseconds(max(int(value) ?? fallback, 0))
        }

        let handlers: [String: ScriptHandler] = [
            "page.snapshot": { args in
                let opts = args.object(1)
                return try await page(args).snapshot(
                    interactive: opts["interactive"] as? Bool ?? false, selector: opts["selector"] as? String,
                    maxLength: int(opts["maxLength"]) ?? 20_000)
            },
            "page.click": { args in
                let opts = args.object(2)
                try await page(args).click(
                    try args.string(1), button: opts["button"] as? String ?? "left", count: int(opts["count"]) ?? 1)
                return nil
            },
            "page.fill": { args in try await page(args).fill(try args.string(1), try args.string(2)) },
            "page.paste": { args in
                let opts = args.object(2)
                try await page(args).paste(
                    try args.string(1), html: opts["html"] as? String, into: opts["into"] as? String)
                return nil
            },
            "page.type": { args in
                try await page(args).type(try args.string(1))
                return nil
            },
            "page.press": { args in
                try await page(args).press(try args.string(1))
                return nil
            },
            "page.hover": { args in
                try await page(args).hover(try args.string(1))
                return nil
            },
            "page.select": { args in
                let values = args.count > 2 ? (args[2] as? [Any] ?? [args[2]]).map { "\($0)" } : []
                return try await page(args).select(try args.string(1), values)
            },
            "page.check": { args in
                try await page(args).check(try args.string(1), args.count > 2 ? args[2] as? Bool ?? true : true)
                return nil
            },
            "page.scroll": { args in
                let opts = args.object(1)
                try await page(args).scroll(
                    x: (opts["x"] as? NSNumber)?.doubleValue ?? 0, y: (opts["y"] as? NSNumber)?.doubleValue ?? 0,
                    to: opts["to"] as? String)
                return nil
            },
            "page.read": { args in
                let opts = args.object(1)
                return try await page(args).read(
                    selector: opts["selector"] as? String, maxLength: int(opts["maxLength"]) ?? 20_000)
            },
            "page.eval": { args in
                try await page(args).evaluate(try args.string(1), timeout: .seconds(60), repl: true)
            },
            "page.waitFor": { args in
                let opts = args.object(1)
                try await page(args).waitFor(
                    text: opts["text"] as? String, selector: opts["selector"] as? String, url: opts["url"] as? String,
                    load: opts["load"] as? Bool ?? false, timeout: milliseconds(opts["timeout"], default: 10_000))
                return nil
            },
            "page.url": { args in try await page(args).evaluate("location.href") },
            "page.title": { args in try await page(args).evaluate("document.title") },
        ]
        return ScriptModule(handlers: handlers, prelude: prelude, declarations: declarations)
    }

    private static let prelude = """
        (() => {
          const methods = {
            snapshot(opts = {}) { return __call("page.snapshot", this.id, opts) },
            click(target, opts = {}) { return __call("page.click", this.id, String(target), opts) },
            fill(target, text) { return __call("page.fill", this.id, String(target), String(text)) },
            paste(text, opts = {}) { return __call("page.paste", this.id, String(text), opts) },
            type(text) { return __call("page.type", this.id, String(text)) },
            press(key) { return __call("page.press", this.id, String(key)) },
            hover(target) { return __call("page.hover", this.id, String(target)) },
            select(target, values) {
              return __call("page.select", this.id, String(target), [].concat(values).map(String))
            },
            check(target, checked = true) { return __call("page.check", this.id, String(target), !!checked) },
            scroll(opts = {}) { return __call("page.scroll", this.id, opts) },
            read(opts = {}) { return __call("page.read", this.id, opts) },
            eval(expression) { return __call("page.eval", this.id, String(expression)) },
            waitFor(opts = {}) { return __call("page.waitFor", this.id, opts) },
            pageURL() { return __call("page.url", this.id) },
            pageTitle() { return __call("page.title", this.id) },
          }
          Object.assign(Tab.prototype, methods)
          arcy.page = Object.assign({ id: null, url: methods.pageURL, title: methods.pageTitle }, methods)
        })()
        """

    private static let declarations = """
        // # page
        /** Reading and acting in a loaded tab's page. arcy.page has the same methods for the frontmost window's
         *  selected tab. A `target` is a ref from this tab's latest snapshot ("@e3") or a CSS selector matching
         *  exactly one element in the top document. Pointer actions scroll the target into view and throw if it is
         *  hidden, disabled, covered by another element or outside the viewport; they retry for 1.5 s first. */
        class Tab {
          /** The accessibility tree as indented `- role "name" [ref=e1] [checked] [value="…"]` lines, with
           *  same-process iframes. Refs go to actionable elements and named headings, images and cells; each
           *  snapshot replaces the tab's refs, so snapshot again after the page changes. interactive: only actionable
           *  elements, as a flat list. selector: only that element's subtree. maxLength: 20000 characters. */
          snapshot(opts?: { interactive?: boolean; selector?: string; maxLength?: number }): Promise<string>
          /** count: 2 for a double click. A hidden checkbox or radio is clicked through its label. */
          click(target: string, opts?: { button?: "left" | "right" | "middle"; count?: number }): Promise<void>
          /** Replaces a text field's or contenteditable's contents with text, firing input and change; "" clears.
           *  Also sets date, time, color and range inputs. Resolves to what the field then holds (a formatting field
           *  may change it); throws if the text didn't take, as in editors that draw their own text. */
          fill(target: string, text: string): Promise<string>
          /** A real paste of text (and html, for rich editors) into the focused element, or into's element after
           *  focusing it; the clipboard gets its contents back. In Google Sheets, select the top-left cell and paste
           *  rows of tab-separated values to fill a block in one step. */
          paste(text: string, opts?: { html?: string; into?: string }): Promise<void>
          /** Types into the focused element key by key, firing key events; newline is Enter. */
          type(text: string): Promise<void>
          /** One key or chord, as KeyboardEvent.key names joined by +: "Enter", "Tab", "Escape", "ArrowDown",
           *  "Shift+Tab", "Meta+a" (select all), "Meta+Shift+z". */
          press(key: string): Promise<void>
          hover(target: string): Promise<void>
          /** Picks a <select>'s options by value or label, firing input and change; resolves to the values picked. */
          select(target: string, values: string | string[]): Promise<string[]>
          /** Clicks a checkbox, radio or switch if it isn't already in that state; throws if the click didn't take. */
          check(target: string, checked?: boolean): Promise<void>
          /** By x/y pixels, the scrollable box at the viewport's center or else the page; or to: centers a target. */
          scroll(opts: { x?: number; y?: number; to?: string }): Promise<void>
          /** The page's readable text as light Markdown (# headings, - items, [text](url) links, | table rows):
           *  <main> or <article> when there is one, else the body without nav, aside and footer; or the selector's
           *  element. maxLength: 20000 characters. Cheaper than a snapshot for reading. */
          read(opts?: { selector?: string; maxLength?: number }): Promise<string>
          /** Evaluates JavaScript in the page, as a console does (top-level await works), and resolves to its
           *  JSON-serializable value. Throws what the page throws. */
          eval(expression: string): Promise<any>
          /** Polls until every condition given holds: text in the page's visible text, a visible element matching
           *  selector, url containing the substring, load: the document finished loading. timeout: 10000 ms, then
           *  throws naming what's missing. */
          waitFor(opts: { text?: string; selector?: string; url?: string; load?: boolean; timeout?: number }): Promise<void>
          /** Live from the page, where the url and title fields are the sidebar's as last read. */
          pageURL(): Promise<string>; pageTitle(): Promise<string> }
        /** The page methods above, for the frontmost window's selected tab; url() and title() alias pageURL() and
         *  pageTitle(). */
        arcy.page: { snapshot, click, fill, paste, type, press, hover, select, check, scroll, read, eval, waitFor,
          pageURL, pageTitle, url, title }

        // # editors
        // Rich editors such as Google Sheets, Docs and Figma draw their own text, so fill() can't reach their cells.
        // Keys and pastes work in a background tab; there's no need to select it first.
        // Sheets: move to a cell through the Name Box, then type or paste and confirm:
        //   await t.fill('#t-name-box', 'B2'); await t.press('Enter')
        //   await t.paste(['109268', '501100'].join('\n'))   // one value per row; \t between columns
        // A paste fills a whole block in one step, which is faster and surer than typing cell by cell.
        // Read back what you wrote before reporting it done. The sheet's CSV is the surest read:
        //   await t.eval("fetch(location.pathname.split('/edit')[0] + '/export?format=csv&gid=' +
        //     (location.hash.split('gid=')[1] || 0)).then(r => r.text())")
        // Long jobs: pass execute's timeout (up to 900 s) and console.log as you go; a timed-out run still
        // returns its log and names the call it was stuck on.
        """
}
