import AppKit
import Foundation

/// MCP over newline-delimited JSON-RPC on a Unix socket; `arcy-mcp` relays a client's stdio to it. Arcy's own: the
/// socket is the user's alone, so any process of theirs may drive the browser while agent access is on.
@MainActor
final class AutomationServer {
    private let socketURL: URL
    private let context: AutomationContext
    private let runtime: ScriptRuntime
    private var listener: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var connections: [ObjectIdentifier: Connection] = [:]

    init(socketURL: URL, context: AutomationContext, modules: [ScriptModule]) {
        self.socketURL = socketURL
        self.context = context
        runtime = ScriptRuntime(modules: modules)
    }

    var isRunning: Bool { acceptSource != nil }

    func start() {
        guard !isRunning else { return }
        let path = socketURL.path
        try? FileManager.default.createDirectory(
            at: socketURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else {
            NSLog("arcy: the MCP socket path is too long: %@", path)
            close(fd)
            return
        }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: path.utf8)
            buffer[path.utf8.count] = 0
        }
        let previousMask = umask(0o077)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        umask(previousMask)
        guard bound == 0, listen(fd, 8) == 0 else {
            NSLog("arcy: the MCP socket failed to listen: %s", strerror(errno))
            close(fd)
            return
        }
        listener = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.accept() }
        }
        source.resume()
        acceptSource = source
    }

    func stop() {
        acceptSource?.cancel()
        acceptSource = nil
        if listener >= 0 { close(listener) }
        listener = -1
        unlink(socketURL.path)
        connections.values.forEach { $0.close() }
        connections = [:]
    }

    private func accept() {
        let fd = Darwin.accept(listener, nil, nil)
        guard fd >= 0 else { return }
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        let connection = Connection(fd: fd)
        let key = ObjectIdentifier(connection)
        connection.onMessage = { [weak self, weak connection] message in
            guard let self, let connection else { return }
            Task { @MainActor in
                if let reply = await self.reply(to: message, notify: connection.send) { connection.send(reply) }
            }
        }
        connection.onClose = { [weak self] in self?.connections[key] = nil }
        connections[key] = connection
        connection.start()
    }

    // MARK: MCP

    private func reply(to message: [String: Any], notify: @escaping ([String: Any]) -> Void) async -> [String: Any]? {
        guard let id = message["id"], let method = message["method"] as? String else { return nil }
        let params = message["params"] as? [String: Any] ?? [:]
        func result(_ value: [String: Any]) -> [String: Any] { ["jsonrpc": "2.0", "id": id, "result": value] }
        switch method {
        case "initialize":
            if let name = (params["clientInfo"] as? [String: Any])?["name"] as? String {
                AgentActivity.shared.clientName = name.lowercased().contains("claude") ? "Claude" : name
            }
            let requested = params["protocolVersion"] as? String ?? ""
            let known = ["2024-11-05", "2025-03-26", "2025-06-18", "2025-11-25"]
            return result([
                "protocolVersion": known.contains(requested) ? requested : "2025-06-18",
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": [
                    "name": "arcy", "title": "Arcy",
                    "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") ?? "0",
                ],
                "instructions": Self.instructions,
            ])
        case "ping":
            return result([:])
        case "tools/list":
            return result(["tools": Self.tools])
        case "tools/call":
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            var progress: ((String) -> Void)?
            if let token = (params["_meta"] as? [String: Any])?["progressToken"] {
                var count = 0
                progress = { line in
                    count += 1
                    notify([
                        "jsonrpc": "2.0", "method": "notifications/progress",
                        "params": ["progressToken": token, "progress": count, "message": String(line.prefix(500))],
                    ])
                }
            }
            let content = await call(params["name"] as? String ?? "", arguments, progress: progress)
            return result(["content": content.items, "isError": content.isError])
        default:
            return [
                "jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"],
            ]
        }
    }

    private func call(_ name: String, _ arguments: [String: Any], progress: ((String) -> Void)?) async -> (
        items: [[String: Any]], isError: Bool
    ) {
        func text(_ value: String, error: Bool = false) -> ([[String: Any]], Bool) {
            ([["type": "text", "text": value]], error)
        }
        switch name {
        case "search":
            return text(runtime.search(arguments["query"] as? String ?? ""))
        case "execute":
            guard let code = arguments["code"] as? String else { return text("`code` is required", error: true) }
            let timeout = min(max((arguments["timeout"] as? NSNumber)?.doubleValue ?? 60, 1), 900)
            let outcome = await runtime.execute(code, timeout: timeout, progress: progress)
            return text(outcome.text, error: outcome.isError)
        case "screenshot":
            guard let page = context.page(arguments["tab"] as? String) else {
                return text("No such tab, or it isn't loaded", error: true)
            }
            let image = await withCheckedContinuation { continuation in
                page.snapshot { continuation.resume(returning: $0) }
            }
            guard let data = image.flatMap(Self.png), image.map(Self.hasContent) ?? false
            else {
                if let data = await context.capture(arguments["tab"] as? String) {
                    return ([["type": "image", "data": data.base64EncodedString(), "mimeType": "image/png"]], false)
                }
                return text("The tab has nothing to show yet", error: true)
            }
            return ([["type": "image", "data": data.base64EncodedString(), "mimeType": "image/png"]], false)
        default:
            return text("Unknown tool \(name)", error: true)
        }
    }

    /// A view that hasn't drawn snapshots as one flat colour.
    private static func hasContent(_ image: NSImage) -> Bool {
        guard let bitmap = image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)), bitmap.pixelsWide > 1
        else { return false }
        let samples = (0..<16).map { i in
            bitmap.colorAt(x: (i * 37) % bitmap.pixelsWide, y: (i * 53) % max(bitmap.pixelsHigh, 1))
        }
        return Set(samples.map { $0?.description ?? "" }).count > 1
    }

    /// Screenshots past 1,280 points wide cost the model more than they show it.
    private static func png(_ image: NSImage) -> Data? {
        let scale = min(1, 1280 / max(image.size.width, 1))
        let size = NSSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        guard
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
                bitsPerPixel: 0)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:])
    }

    private static let instructions = """
        Arcy is the user's own browser, with their spaces, tabs and signed-in sites. Script it with `execute`: \
        call `search` first to read the `arcy` API (TypeScript), then write one script that does the whole job and \
        returns only what you need. Use `screenshot` to look at a tab. Prefer working in tabs you open yourself, and \
        don't close or move the user's tabs unless asked.
        """

    private static let tools: [[String: Any]] = [
        [
            "name": "search",
            "description":
                "Read the TypeScript declarations of the `arcy` API that `execute` scripts call. Pass words to "
                + "narrow it (e.g. \"tabs\", \"spaces\", \"snapshot click\"), or nothing for all of it.",
            "inputSchema": [
                "type": "object",
                "properties": ["query": ["type": "string", "description": "Words to look for; empty for everything"]],
            ],
            "annotations": ["readOnlyHint": true],
        ],
        [
            "name": "execute",
            "description":
                "Run JavaScript against the Arcy browser, as the body of an async function with the global `arcy` "
                + "API (read it with `search` first). `return` a JSON-able value; console.log output comes back "
                + "too, and each console.log line is sent as a progress notification while it runs. Example: "
                + "`const t = await arcy.tabs.open(\"https://example.com\"); "
                + "await t.waitFor({load: true}); return await t.snapshot({interactive: true})`",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "code": ["type": "string", "description": "The body of an async JavaScript function"],
                    "timeout": [
                        "type": "number",
                        "description":
                            "Seconds before the script is abandoned: 60 by default, up to 900. A timed-out script "
                            + "still returns its console output, so log progress in long jobs",
                    ],
                ],
                "required": ["code"],
            ],
        ],
        [
            "name": "screenshot",
            "description": "A PNG of a tab's page as it is laid out now. Omit `tab` for the frontmost window's tab.",
            "inputSchema": [
                "type": "object",
                "properties": ["tab": ["type": "string", "description": "A tab ID from the arcy API"]],
            ],
            "annotations": ["readOnlyHint": true],
        ],
    ]
}

/// One client: reads on the main queue, writes on its own so a large screenshot doesn't hold the main thread.
private final class Connection {
    private let fd: Int32
    private var buffer = Data()
    private var source: DispatchSourceRead?
    private let writes = DispatchQueue(label: "app.arcy.mcp.write")
    var onMessage: (([String: Any]) -> Void)?
    var onClose: (() -> Void)?

    init(fd: Int32) {
        self.fd = fd
    }

    func start() {
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in self?.read() }
        source.setCancelHandler { [fd] in Darwin.close(fd) }
        source.resume()
        self.source = source
    }

    private func read() {
        var chunk = [UInt8](repeating: 0, count: 65536)
        let count = Darwin.read(fd, &chunk, chunk.count)
        guard count > 0 else {
            close()
            return
        }
        buffer.append(contentsOf: chunk[0..<count])
        while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            if let message = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] {
                onMessage?(message)
            }
        }
    }

    func send(_ message: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: message) else { return }
        data.append(UInt8(ascii: "\n"))
        writes.async { [fd] in
            data.withUnsafeBytes { bytes in
                var offset = 0
                while offset < bytes.count {
                    let written = Darwin.write(fd, bytes.baseAddress! + offset, bytes.count - offset)
                    if written <= 0 { return }
                    offset += written
                }
            }
        }
    }

    func close() {
        guard let source else { return }
        self.source = nil
        source.cancel()
        onClose?()
    }
}
