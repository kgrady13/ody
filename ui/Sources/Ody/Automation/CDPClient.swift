import Foundation

struct CDPProtocolError: LocalizedError {
    let method: String
    let message: String
    var errorDescription: String? { "\(method): \(message)" }
}

/// One browser-level connection to the engine's DevTools protocol server, with a flattened session per page target.
@MainActor
final class CDPClient {
    private struct Reply: @unchecked Sendable {
        let body: [String: Any]
    }

    private let endpoint: () -> URL?
    private var socket: URLSessionWebSocketTask?
    private var nextID = 0
    private var pending: [Int: CheckedContinuation<Reply, Error>] = [:]
    private var timeouts: [Int: Task<Void, Never>] = [:]
    private var sessions: [String: String] = [:]
    private var attaching: [String: Task<String, Error>] = [:]

    /// Read at each connect: Chromium writes its port file a moment after launch.
    init(endpoint: @escaping () -> URL?) {
        self.endpoint = endpoint
    }

    func send(
        _ method: String, _ params: [String: Any] = [:], session: String? = nil, timeout: Duration = .seconds(30)
    ) async throws -> [String: Any] {
        let socket = try await connectedSocket()
        nextID += 1
        let id = nextID
        var message: [String: Any] = ["id": id, "method": method, "params": params]
        if let session { message["sessionId"] = session }
        let text = String(decoding: try JSONSerialization.data(withJSONObject: message), as: UTF8.self)
        let reply = try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            timeouts[id] = Task { [weak self] in
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled else { return }
                self?.finish(id, .failure(ScriptError("\(method) got no answer within \(timeout)")))
            }
            socket.send(.string(text)) { [weak self] error in
                guard let error else { return }
                Task { @MainActor in self?.drop(socket, error) }
            }
        }.body
        if let error = reply["error"] as? [String: Any] {
            throw CDPProtocolError(method: method, message: error["message"] as? String ?? "failed")
        }
        return reply["result"] as? [String: Any] ?? [:]
    }

    /// Sends to a page target's session, attaching first, and once more on a fresh session if the old one went away.
    func send(
        _ method: String, _ params: [String: Any] = [:], target: String, timeout: Duration = .seconds(30)
    ) async throws -> [String: Any] {
        let session = try await session(for: target)
        do {
            return try await send(method, params, session: session, timeout: timeout)
        } catch let error as CDPProtocolError where error.message.contains("Session with given id not found") {
            sessions[target] = nil
            return try await send(method, params, session: try await self.session(for: target), timeout: timeout)
        }
    }

    private func session(for target: String) async throws -> String {
        if let session = sessions[target] { return session }
        if let attach = attaching[target] { return try await attach.value }
        let attach = Task { @MainActor in
            defer { self.attaching[target] = nil }
            do {
                let result = try await self.send("Target.attachToTarget", ["targetId": target, "flatten": true])
                guard let session = result["sessionId"] as? String else {
                    throw ScriptError("the engine gave no session")
                }
                self.sessions[target] = session
                return session
            } catch let error as CDPProtocolError {
                throw ScriptError("the tab's page isn't open to DevTools (\(error.message))")
            }
        }
        attaching[target] = attach
        return try await attach.value
    }

    private var connecting: Task<URLSessionWebSocketTask, any Error>?

    private func connectedSocket() async throws -> URLSessionWebSocketTask {
        if let socket, socket.state == .running { return socket }
        if let connecting { return try await connecting.value }
        let task = Task { try await connect() }
        connecting = task
        defer { connecting = nil }
        return try await task.value
    }

    /// The endpoint is the server's HTTP root; its browser target's address comes from `/json/version`, which the
    /// engine answers on its UI thread, so only ever asked for asynchronously.
    private func connect() async throws -> URLSessionWebSocketTask {
        let unavailable = ScriptError(
            "the engine's DevTools server isn't listening; page control needs agent access on at launch")
        guard let root = endpoint() else { throw unavailable }
        var request = URLRequest(url: root.appendingPathComponent("json/version"))
        request.timeoutInterval = 5
        guard let (data, _) = try? await URLSession.shared.data(for: request),
            let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let url = (info["webSocketDebuggerUrl"] as? String).flatMap(URL.init(string:))
        else { throw unavailable }
        let socket = URLSession(configuration: .ephemeral).webSocketTask(with: url)
        // The default of 1 MB is less than the accessibility tree of a large page.
        socket.maximumMessageSize = 256 << 20
        socket.resume()
        self.socket = socket
        sessions = [:]
        receive(on: socket)
        return socket
    }

    private func receive(on socket: URLSessionWebSocketTask) {
        socket.receive { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                switch result {
                case .success(let message):
                    self.handle(message)
                    if self.socket === socket { self.receive(on: socket) }
                case .failure(let error):
                    self.drop(socket, error)
                }
            }
        }
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        let data: Data
        switch message {
        case .string(let text): data = Data(text.utf8)
        case .data(let bytes): data = bytes
        @unknown default: return
        }
        guard let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        if let id = body["id"] as? Int {
            finish(id, .success(Reply(body: body)))
        } else if body["method"] as? String == "Target.detachedFromTarget",
            let session = (body["params"] as? [String: Any])?["sessionId"] as? String
        {
            sessions = sessions.filter { $0.value != session }
        }
    }

    private func finish(_ id: Int, _ result: Result<Reply, Error>) {
        timeouts.removeValue(forKey: id)?.cancel()
        pending.removeValue(forKey: id)?.resume(with: result)
    }

    private func drop(_ socket: URLSessionWebSocketTask, _ error: Error) {
        guard self.socket === socket else { return }
        socket.cancel()
        self.socket = nil
        sessions = [:]
        for id in pending.keys {
            finish(id, .failure(ScriptError("lost the engine's DevTools connection: \(error.localizedDescription)")))
        }
    }
}
