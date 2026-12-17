import AppKit
import Foundation

/// Page control of one tab's target: accessibility snapshots with refs, and input acting on refs or selectors,
/// after Vercel Labs' agent-browser.
@MainActor
final class CDPPage {
    let client: CDPClient
    let targetID: String
    /// The latest snapshot's refs, "e1" on, to backend DOM node IDs; each snapshot replaces them.
    private var refs: [String: Int] = [:]
    private var emulatesViewport = false
    private var emulatesFocus = false

    init(client: CDPClient, targetID: String) {
        self.client = client
        self.targetID = targetID
    }

    func send(_ method: String, _ params: [String: Any] = [:], timeout: Duration = .seconds(30)) async throws
        -> [String:
        Any]
    {
        try await client.send(method, params, target: targetID, timeout: timeout)
    }

    /// Arcy's own: a background tab's page has no size, so nothing in it lays out, hit-tests or reads. It gets the
    /// window's size until the tab shows.
    /// `awaiting` is the page's URL in the app: a page restored from the last session shows a blank document, or
    /// none, until that loads, and a script means to act on what loads.
    func prepareViewport(_ size: CGSize, awaiting url: URL?) async throws {
        let blank = url == nil || url?.absoluteString == "about:blank"
        var state: [Any]?
        for attempt in 1...150 {
            do {
                state =
                    try await evaluate(
                        "[document.visibilityState, innerWidth, location.href, document.readyState]",
                        timeout: .seconds(2)) as? [Any]
                if blank || attempt == 150
                    || (state?[2] as? String != "about:blank" && state?[3] as? String != "loading")
                {
                    break
                }
                try await Task.sleep(for: .milliseconds(200))
            } catch let error as ScriptError where attempt < 15 && error.message.contains("got no answer") {}
        }
        let visible = state?.first as? String == "visible"
        if visible, emulatesViewport {
            _ = try await send("Emulation.clearDeviceMetricsOverride")
            emulatesViewport = false
        } else if !visible, !emulatesViewport, (state?[1] as? NSNumber)?.intValue == 0 {
            _ = try await send(
                "Emulation.setDeviceMetricsOverride",
                ["width": Int(size.width), "height": Int(size.height), "deviceScaleFactor": 0, "mobile": false])
            emulatesViewport = true
        }
        // Keys reach only a focused page, and a tab that was shown and then left keeps its size but loses focus.
        if visible == emulatesFocus {
            _ = try await send("Emulation.setFocusEmulationEnabled", ["enabled": !visible])
            emulatesFocus = !visible
        }
    }

    // MARK: Script

    func evaluate(_ expression: String, timeout: Duration = .seconds(30), repl: Bool = false) async throws -> Any? {
        let result = try await send(
            "Runtime.evaluate",
            [
                "expression": expression, "awaitPromise": true, "returnByValue": true, "userGesture": true,
                "replMode": repl,
            ], timeout: timeout)
        try Self.check(result)
        return (result["result"] as? [String: Any])?["value"]
    }

    func call(_ function: String, _ arguments: Any...) throws -> String {
        let json = try arguments.map {
            String(decoding: try JSONSerialization.data(withJSONObject: $0, options: .fragmentsAllowed), as: UTF8.self)
        }
        return "(\(function))(\(json.joined(separator: ",")))"
    }

    private func callOn(_ node: Int, _ function: String, _ arguments: [Any] = []) async throws -> Any? {
        let object: [String: Any]
        do {
            object = try await send("DOM.resolveNode", ["backendNodeId": node])
        } catch is CDPProtocolError {
            throw ScriptError("is no longer in the page")
        }
        guard let objectID = (object["object"] as? [String: Any])?["objectId"] as? String else {
            throw ScriptError("is no longer in the page")
        }
        defer { Task { _ = try? await send("Runtime.releaseObject", ["objectId": objectID]) } }
        let result = try await send(
            "Runtime.callFunctionOn",
            [
                "objectId": objectID, "functionDeclaration": function,
                "arguments": arguments.map { ["value": $0] }, "returnByValue": true, "awaitPromise": true,
                "userGesture": true,
            ])
        try Self.check(result)
        return (result["result"] as? [String: Any])?["value"]
    }

    private static func check(_ result: [String: Any]) throws {
        guard let details = result["exceptionDetails"] as? [String: Any] else { return }
        let exception = details["exception"] as? [String: Any]
        let message =
            exception?["description"] as? String ?? (exception?["value"]).map { "\($0)" } ?? details["text"] as? String
            ?? "threw"
        // A stack trace names only the protocol's own wrapper.
        let first = message.components(separatedBy: "\n    at ").first ?? message
        throw ScriptError(first.hasPrefix("Error: ") ? String(first.dropFirst(7)) : first)
    }

    // MARK: Targets

    /// A ref ("@e3" or "e3") from the latest snapshot, or a CSS selector that matches exactly one element.
    private static func isRef(_ target: String) -> Bool { target.wholeMatch(of: /@?e\d+/) != nil }

    func node(_ target: String) async throws -> Int {
        if Self.isRef(target) {
            let ref = target.hasPrefix("@") ? String(target.dropFirst()) : target
            guard let node = refs[ref] else {
                throw ScriptError("\(target) isn't a ref of this tab's latest snapshot; take a snapshot first")
            }
            return node
        }
        let result = try await send(
            "Runtime.evaluate", ["expression": try call(CDPScripts.querySelector, target), "returnByValue": false])
        try Self.check(result)
        let value = result["result"] as? [String: Any] ?? [:]
        if let count = value["value"] as? Int {
            throw ScriptError(
                count == 0
                    ? "no element matches \(target)"
                    : "\(count) elements match \(target); use a ref from snapshot() or a more specific selector")
        }
        guard let objectID = value["objectId"] as? String else { throw ScriptError("no element matches \(target)") }
        defer { Task { _ = try? await send("Runtime.releaseObject", ["objectId": objectID]) } }
        let described = try await send("DOM.describeNode", ["objectId": objectID])
        guard let node = (described["node"] as? [String: Any])?["backendNodeId"] as? Int else {
            throw ScriptError("no element matches \(target)")
        }
        return node
    }

    /// Runs the actionability checks, retrying while they fail for up to `patience`, as Playwright waits for an
    /// element that's still animating in or under a fading overlay; answers the point to act at for pointer actions.
    private func actionable(_ target: String, _ action: String, patience: Duration = .milliseconds(1500)) async throws
        -> (node: Int, x: Double, y: Double)
    {
        let node = try await node(target)
        let deadline = ContinuousClock.now + patience
        while true {
            let answer: [String: Any]
            do {
                answer = try await callOn(node, CDPScripts.actionable, [action]) as? [String: Any] ?? [:]
            } catch let error as ScriptError {
                let hint = Self.isRef(target) ? "; take a new snapshot" : ""
                throw ScriptError("can't \(action) \(target): it \(error.message)\(hint)")
            }
            if let error = answer["error"] as? String {
                if answer["fatal"] as? Bool == true || ContinuousClock.now >= deadline {
                    throw ScriptError("can't \(action) \(target): it \(error)")
                }
                try await Task.sleep(for: .milliseconds(100))
                continue
            }
            _ = try? await callOn(node, CDPScripts.highlight)
            return (node, (answer["x"] as? Double) ?? 0, (answer["y"] as? Double) ?? 0)
        }
    }

    // MARK: Input

    private func mouse(
        _ type: String, _ x: Double, _ y: Double, button: String = "none", clickCount: Int = 0, modifiers: Int = 0
    ) async throws {
        let buttons = ["left": 1, "right": 2, "middle": 4][button] ?? 0
        _ = try await send(
            "Input.dispatchMouseEvent",
            [
                "type": type, "x": x, "y": y, "button": button, "buttons": type == "mouseReleased" ? 0 : buttons,
                "clickCount": clickCount, "modifiers": modifiers,
            ])
    }

    func click(_ target: String, button: String, count: Int) async throws {
        guard ["left", "right", "middle"].contains(button) else {
            throw ScriptError("button must be \"left\", \"right\" or \"middle\"")
        }
        let point = try await actionable(target, "click")
        try await mouse("mouseMoved", point.x, point.y)
        for click in 1...max(count, 1) {
            try await mouse("mousePressed", point.x, point.y, button: button, clickCount: click)
            try await mouse("mouseReleased", point.x, point.y, button: button, clickCount: click)
        }
    }

    func hover(_ target: String) async throws {
        let point = try await actionable(target, "hover")
        try await mouse("mouseMoved", point.x, point.y)
    }

    /// Answers what the field holds afterwards, which a formatting field may have changed from `text`.
    func fill(_ target: String, _ text: String) async throws -> String {
        let node = try await actionable(target, "fill").node
        let before = try await callOn(node, CDPScripts.fieldValue) as? String ?? ""
        guard try await callOn(node, CDPScripts.prepareFill, [text]) as? String != "done" else { return text }
        if !text.isEmpty { _ = try await send("Input.insertText", ["text": text]) }
        _ = try await callOn(node, CDPScripts.finishFill, [text])
        let after = try await callOn(node, CDPScripts.fieldValue) as? String ?? ""
        // An editor that draws its own text, as Google Docs and Sheets do, can take focus and drop the insert.
        if after != text, after == before || (after.isEmpty && !text.isEmpty) {
            throw ScriptError(
                "fill of \(target) didn't take: it still holds \(Self.quote(after, limit: 80)); "
                    + "for an editor that draws its own text, focus it and use type() or paste()")
        }
        return after
    }

    /// A trusted paste of `text` (and `html`, for editors that keep formatting) into the focused element, through
    /// the system pasteboard, which gets back what it held. Arcy's own: Sheets turns pasted tab-separated lines into
    /// a block of cells.
    func paste(_ text: String, html: String?, into target: String?) async throws {
        if let target {
            let node = try await actionable(target, "focus").node
            _ = try await callOn(node, "function() { this.focus() }")
        }
        let pasteboard = NSPasteboard.general
        let saved = (pasteboard.pasteboardItems ?? []).map { item in
            item.types.reduce(into: [NSPasteboard.PasteboardType: Data]()) { $0[$1] = item.data(forType: $1) }
        }
        pasteboard.clearContents()
        pasteboard.declareTypes([.string] + (html == nil ? [] : [.html]), owner: nil)
        pasteboard.setString(text, forType: .string)
        if let html { pasteboard.setString(html, forType: .html) }
        defer {
            pasteboard.clearContents()
            pasteboard.writeObjects(
                saved.map { types in
                    let item = NSPasteboardItem()
                    for (type, data) in types { item.setData(data, forType: type) }
                    return item
                })
        }
        try await press("Meta+v")
        // The page reads the pasteboard while it handles the key; a round trip lets that finish first.
        _ = try await evaluate("0")
    }

    func type(_ text: String) async throws {
        for character in text {
            if let key = CDPKeyboard.character(character) {
                try await dispatch(key, down: true, modifiers: 0, commands: [])
                try await dispatch(key, down: false, modifiers: 0, commands: [])
            } else {
                _ = try await send("Input.insertText", ["text": String(character)])
            }
        }
    }

    func press(_ description: String) async throws {
        let chord = try CDPKeyboard.chord(description)
        var held = 0
        for modifier in chord.modifierKeys {
            held |= CDPKeyboard.modifierBits[modifier.key] ?? 0
            try await dispatch(modifier, down: true, modifiers: held, commands: [])
        }
        try await dispatch(chord.key, down: true, modifiers: chord.modifiers, commands: chord.commands)
        try await dispatch(chord.key, down: false, modifiers: chord.modifiers, commands: [])
        for modifier in chord.modifierKeys.reversed() {
            held &= ~(CDPKeyboard.modifierBits[modifier.key] ?? 0)
            try await dispatch(modifier, down: false, modifiers: held, commands: [])
        }
    }

    private func dispatch(_ key: CDPKeyboard.Key, down: Bool, modifiers: Int, commands: [String]) async throws {
        var params: [String: Any] = [
            "type": down ? (key.text == nil ? "rawKeyDown" : "keyDown") : "keyUp", "key": key.key, "code": key.code,
            "windowsVirtualKeyCode": key.keyCode, "nativeVirtualKeyCode": key.keyCode, "modifiers": modifiers,
            "location": key.location,
        ]
        if down, let text = key.text { params["text"] = text; params["unmodifiedText"] = text }
        if !commands.isEmpty { params["commands"] = commands }
        _ = try await send("Input.dispatchKeyEvent", params)
    }

    func select(_ target: String, _ values: [String]) async throws -> [String] {
        let node = try await actionable(target, "select").node
        do {
            return try await callOn(node, CDPScripts.select, [values]) as? [String] ?? []
        } catch let error as ScriptError {
            throw ScriptError("can't select in \(target): it \(error.message)")
        }
    }

    func check(_ target: String, _ checked: Bool) async throws {
        let node = try await node(target)
        let state = { [self] in try await callOn(node, CDPScripts.checkedState) as? [String: Any] }
        guard let before = try await state() else {
            throw ScriptError("can't check \(target): it isn't a checkbox, radio or switch")
        }
        guard before["checked"] as? Bool != checked else { return }
        if !checked, before["radio"] as? Bool == true {
            throw ScriptError("can't uncheck \(target): a radio unchecks only when another in its group is checked")
        }
        try await click(target, button: "left", count: 1)
        guard try await state()?["checked"] as? Bool == checked else {
            throw ScriptError("clicking \(target) didn't \(checked ? "check" : "uncheck") it")
        }
    }

    func scroll(x: Double, y: Double, to target: String?) async throws {
        if let target {
            _ = try await actionable(target, "scroll")
        } else {
            _ = try await evaluate(try call(CDPScripts.scrollBy, x, y))
        }
    }

    // MARK: Reading

    func read(selector: String?, maxLength: Int) async throws -> String {
        try await evaluate(try call(CDPScripts.read, selector ?? NSNull(), maxLength)) as? String ?? ""
    }

    func waitFor(text: String?, selector: String?, url: String?, load: Bool, timeout: Duration) async throws {
        guard text != nil || selector != nil || url != nil || load else {
            throw ScriptError("waitFor() needs text, selector, url or load")
        }
        let expression = try call(
            CDPScripts.waitState, text ?? NSNull(), selector ?? NSNull(), url ?? NSNull(), load)
        let deadline = ContinuousClock.now + timeout
        var unmet = ["the page to answer"]
        while ContinuousClock.now < deadline {
            // A navigation replaces the context mid-poll and a busy page answers late; both are worth another try.
            let remaining = deadline - ContinuousClock.now
            if let state = try? await evaluate(expression, timeout: min(remaining, .seconds(5))) as? [String: Bool] {
                unmet = state.filter { !$0.value }.map(\.key).sorted()
                if unmet.isEmpty { return }
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        let described = unmet.map { condition in
            switch condition {
            case "text": "text \(text.map { "\"\($0)\"" } ?? "")"
            case "selector": "a visible \(selector ?? "")"
            case "url": "a URL containing \"\(url ?? "")\""
            case "load": "the page to finish loading"
            default: condition
            }
        }
        throw ScriptError("waitFor timed out after \(timeout) waiting for \(described.joined(separator: " and "))")
    }

    // MARK: Snapshot

    private struct AXNode {
        let role: String
        let name: String
        let value: String
        let properties: [String: Any]
        var children: [String]
        let node: Int?
        let ignored: Bool
    }

    private static let interactiveRoles: Set<String> = [
        "button", "link", "textbox", "searchbox", "checkbox", "radio", "combobox", "listbox", "option", "menuitem",
        "menuitemcheckbox", "menuitemradio", "slider", "spinbutton", "switch", "tab", "treeitem", "Date", "DateTime",
        "InputTime", "ColorWell", "DisclosureTriangle", "PopUpButton",
    ]
    private static let landmarkRoles: Set<String> = [
        "heading", "image", "img", "cell", "gridcell", "columnheader", "rowheader", "dialog", "alertdialog",
    ]
    /// Unnamed, they add a level and nothing to read.
    private static let passthroughRoles: Set<String> = [
        "generic", "none", "presentation", "LabelText", "MenuListPopup", "RootWebArea", "group", "Section",
    ]
    private static let displayRoles = ["RootWebArea": "document", "Iframe": "iframe", "image": "img"]
    /// Their contents are their value, or the engine's own controls inside a date field.
    private static let leafRoles: Set<String> = [
        "textbox", "searchbox", "Date", "DateTime", "InputTime", "ColorWell", "slider", "spinbutton",
    ]

    func snapshot(interactive: Bool, selector: String?, maxLength: Int) async throws -> String {
        var nodes: [String: AXNode] = [:]
        var rootKey: String?
        var frames = 0
        func load(frameID: String?) async throws -> String? {
            let result = try await send("Accessibility.getFullAXTree", frameID.map { ["frameId": $0] } ?? [:])
            let prefix = "\(frames):"
            frames += 1
            var root: String?
            for raw in result["nodes"] as? [[String: Any]] ?? [] {
                guard let id = raw["nodeId"] as? String else { continue }
                var properties: [String: Any] = [:]
                for property in raw["properties"] as? [[String: Any]] ?? [] {
                    if let name = property["name"] as? String {
                        properties[name] = (property["value"] as? [String: Any])?["value"]
                    }
                }
                let text = { (key: String) in ((raw[key] as? [String: Any])?["value"]).map { "\($0)" } ?? "" }
                nodes[prefix + id] = AXNode(
                    role: text("role"), name: text("name"), value: text("value"), properties: properties,
                    children: (raw["childIds"] as? [String] ?? []).map { prefix + $0 },
                    node: raw["backendDOMNodeId"] as? Int, ignored: raw["ignored"] as? Bool ?? false)
                if raw["parentId"] == nil, root == nil { root = prefix + id }
            }
            return root
        }
        rootKey = try await load(frameID: nil)
        // The tree of a frame stops at its iframes; a same-process frame's tree hangs under its iframe node, and an
        // out-of-process one is another target, left out.
        for (key, node) in nodes where node.role == "Iframe" && node.children.isEmpty {
            guard let backend = node.node,
                let described = try? await send("DOM.describeNode", ["backendNodeId": backend]),
                let frameID = (described["node"] as? [String: Any])?["frameId"] as? String,
                let frameRoot = try? await load(frameID: frameID)
            else { continue }
            nodes[key]?.children = [frameRoot]
        }
        if let selector {
            let backend = try await self.node(selector)
            guard let match = nodes.first(where: { $0.value.node == backend })?.key else {
                throw ScriptError("\(selector) isn't in the accessibility tree; it may be hidden")
            }
            rootKey = match
        }
        guard let rootKey else { return "" }

        refs = [:]
        var lines: [String] = []
        func reference(_ node: AXNode) -> String {
            guard let backend = node.node else { return "" }
            let ref = "e\(refs.count + 1)"
            refs[ref] = backend
            return " [ref=\(ref)]"
        }
        func header(_ node: AXNode, ref: String) -> String {
            var line = "- " + (Self.displayRoles[node.role] ?? node.role)
            if !node.name.isEmpty { line += " " + Self.quote(node.name, limit: 150) }
            line += ref
            let p = node.properties
            if node.role == "heading", let level = p["level"] { line += " [level=\(level)]" }
            for flag in ["checked", "pressed"] {
                if let value = p[flag].map({ "\($0)" }), value != "false" {
                    line += value == "true" ? " [\(flag)]" : " [\(flag)=\(value)]"
                }
            }
            if let expanded = p["expanded"] as? Bool { line += expanded ? " [expanded]" : " [collapsed]" }
            for flag in ["selected", "disabled", "required", "focused", "readonly", "modal"]
            where p[flag] as? Bool == true {
                line += " [\(flag)]"
            }
            if p["invalid"] as? String == "true" { line += " [invalid]" }
            if !node.value.isEmpty, node.role != "option" { line += " [value=\(Self.quote(node.value, limit: 100))]" }
            return line
        }

        enum Out {
            case text(String)
            case element(String, [Out])
        }
        func isInteractive(_ node: AXNode, inPopup: Bool) -> Bool {
            if inPopup { return false }
            if Self.interactiveRoles.contains(node.role) { return true }
            return node.properties["focusable"] as? Bool == true && !node.name.isEmpty
                && !["RootWebArea", "Iframe", "generic"].contains(node.role)
        }
        func build(_ key: String, inPopup: Bool) -> [Out] {
            guard let node = nodes[key], !["InlineTextBox", "ListMarker", "LineBreak"].contains(node.role) else {
                return []
            }
            let popup = inPopup || node.role == "MenuListPopup"
            if node.role == "StaticText" { return interactive ? [] : [.text(node.name)] }
            let actionable = isInteractive(node, inPopup: inPopup)
            if interactive {
                let here: [Out] = actionable ? [.element(header(node, ref: reference(node)), [])] : []
                return Self.leafRoles.contains(node.role)
                    ? here : here + node.children.flatMap { build($0, inPopup: popup) }
            }
            if node.ignored || (Self.passthroughRoles.contains(node.role) && node.name.isEmpty && key != rootKey) {
                return node.children.flatMap { build($0, inPopup: popup) }
            }
            if key == rootKey, node.role == "RootWebArea" {
                return node.children.flatMap { build($0, inPopup: popup) }
            }
            let ref =
                actionable || (Self.landmarkRoles.contains(node.role) && !node.name.isEmpty) ? reference(node) : ""
            var children =
                Self.leafRoles.contains(node.role) ? [] : merge(node.children.flatMap { build($0, inPopup: popup) })
            if !node.name.isEmpty, children.allSatisfy({ if case .text = $0 { true } else { false } }) {
                let text = children.map { if case .text(let t) = $0 { t } else { "" } }.joined(separator: " ")
                if node.name.contains(Self.collapse(text)) { children = [] }
            }
            // A wrapper around one element, such as a list item around a link, says nothing the element doesn't.
            if ref.isEmpty, node.name.isEmpty, node.value.isEmpty, children.count == 1, case .element = children[0],
                !["heading", "dialog", "alertdialog", "Iframe"].contains(node.role)
            {
                return children
            }
            return [.element(header(node, ref: ref), children)]
        }
        func merge(_ outs: [Out]) -> [Out] {
            var merged: [Out] = []
            for out in outs {
                if case .text(let next) = out, case .text(let previous)? = merged.last {
                    merged[merged.count - 1] = .text(previous + " " + next)
                } else {
                    merged.append(out)
                }
            }
            return merged.compactMap {
                if case .text(let t) = $0 { let c = Self.collapse(t); return c.isEmpty ? nil : .text(c) }
                return $0
            }
        }
        func emit(_ outs: [Out], depth: Int) {
            let indent = String(repeating: "  ", count: depth)
            for out in outs {
                switch out {
                case .text(let text):
                    lines.append(indent + "- text: " + text)
                case .element(let header, let children):
                    if children.count == 1, case .text(let text) = children[0] {
                        lines.append(indent + header + ": " + text)
                    } else {
                        lines.append(indent + header)
                        emit(children, depth: depth + 1)
                    }
                }
            }
        }
        emit(merge(build(rootKey, inPopup: false)), depth: 0)
        let text = lines.joined(separator: "\n")
        guard text.count > maxLength else { return text }
        return String(text.prefix(maxLength))
            + "\n… cut at \(maxLength) of \(text.count) characters; pass interactive: true or a selector to narrow it"
    }

    private static func collapse(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func quote(_ text: String, limit: Int) -> String {
        let collapsed = collapse(text)
        let cut = collapsed.count > limit ? collapsed.prefix(limit) + "…" : collapsed
        return "\"" + cut.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            + "\""
    }
}
