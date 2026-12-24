import Foundation

/// Answers AI apps over a socket only this Mac user can open. Speaks the 2026-07-28 protocol, where every message stands alone, and the older ones that begin with a handshake.
@MainActor
final class MCPServer {
    static let shared = MCPServer()
    static let modern = "2026-07-28"
    static let older = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    /// One AI app's line to Easel.
    final class Link: @unchecked Sendable {
        let fd: Int32
        private let lock = NSLock()
        private var shut = false
        @MainActor var connection: UUID?
        @MainActor var handshaken = false
        @MainActor var working: [String: Task<Void, Never>] = [:]
        @MainActor var ended = false
        init(_ fd: Int32) { self.fd = fd }
        func send(_ message: [String: Any]) {
            guard let d = try? JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes]) else { return }
            lock.withLock { if !shut { _ = Bridge.write(d + [10], to: fd) } }
        }
        func hangUp() { lock.withLock { if !shut { shut = true; shutdown(fd, SHUT_RDWR); close(fd) } } }
    }

    private var listener: Int32 = -1
    private var links: [ObjectIdentifier: Link] = [:]

    /// Listens only while there is someone to listen to.
    func sync() { if Connections.shared.all.isEmpty { stop() } else { start() } }

    private func start() {
        guard listener < 0 else { return }
        let path = Bridge.socketPath
        // Another copy of Easel may already be answering.
        if let other = Bridge.connect() { close(other); return }
        try? FileManager.default.createDirectory(at: URL(filePath: path).deletingLastPathComponent(), withIntermediateDirectories: true)
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        let mask = umask(0o177); let bound = Bridge.withAddress(path) { bind(fd, $0, $1) }; umask(mask)
        guard bound == 0, listen(fd, 16) == 0 else { close(fd); return }
        listener = fd
        Foundation.Thread.detachNewThread {
            while true {
                let one = accept(fd, nil, nil)
                if one < 0 { if errno == EINTR { continue }; return }
                var who = uid_t(), group = gid_t(), on: Int32 = 1
                guard getpeereid(one, &who, &group) == 0, who == getuid() else { close(one); continue }
                setsockopt(one, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                let link = Link(one)
                Task { @MainActor in self.links[ObjectIdentifier(link)] = link }
                Foundation.Thread.detachNewThread {
                    Bridge.lines(one) { data in Task { @MainActor in self.take(data, link) }; return true }
                    Task { @MainActor in link.ended = true; self.settle(link) }
                }
            }
        }
    }
    func stop() {
        links.values.forEach { l in l.working.values.forEach { $0.cancel() }; l.hangUp() }; links = [:]
        if listener >= 0 { shutdown(listener, SHUT_RDWR); close(listener); listener = -1; unlink(Bridge.socketPath) }
    }
    func drop(_ id: UUID) { for (key, l) in links where l.connection == id { l.working.values.forEach { $0.cancel() }; l.hangUp(); links[key] = nil } }
    func toolsChanged(_ id: UUID) { for l in links.values where l.connection == id && l.handshaken { l.send(["jsonrpc": "2.0", "method": "notifications/tools/list_changed"]) } }
    /// Hangs up once the other side is done and everything it asked has been answered.
    private func settle(_ l: Link) { if l.ended, l.working.isEmpty { l.hangUp(); links[ObjectIdentifier(l)] = nil } }

    // MARK: Messages

    private func take(_ data: Data, _ link: Link) {
        guard let m = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            link.send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "That isn’t JSON."]]); return
        }
        if link.connection == nil, let key = m["easel"] as? String { link.connection = Connections.shared.find(key: key)?.id; return }
        guard let method = m["method"] as? String else { return }
        let params = m["params"] as? [String: Any] ?? [:]
        guard let id = m["id"], !(id is NSNull) else {
            if method == "notifications/cancelled", let which = params["requestId"] { link.working["\(which)"]?.cancel() }
            return
        }
        let name = "\(id)"
        link.working[name] = Task {
            let answer = await reply(method, params, link)
            link.working[name] = nil
            // A cancelled question gets no answer.
            if !Task.isCancelled { link.send(["jsonrpc": "2.0", "id": id].merging(answer) { $1 }) }
            settle(link)
        }
    }

    private func reply(_ method: String, _ params: [String: Any], _ link: Link) async -> [String: Any] {
        func fail(_ code: Int, _ text: String, _ more: [String: Any]? = nil) -> [String: Any] { ["error": ["code": code, "message": text].merging(more.map { ["data": $0] } ?? [:]) { $1 }] }
        guard let own = link.connection, let app = Connections.shared.all.first(where: { $0.id == own }) else {
            return fail(-32603, "Easel doesn’t know this app. Connect it again in Easel, under AI apps.")
        }
        let meta = params["_meta"] as? [String: Any] ?? [:], version = meta["io.modelcontextprotocol/protocolVersion"] as? String
        if let version, version != Self.modern, !Self.older.contains(version) { return fail(-32022, "Easel speaks \(Self.modern).", ["supported": [Self.modern], "requested": version]) }
        let now = version == Self.modern
        let me: [String: Any] = ["name": "easel", "title": "Easel", "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"]
        func done(_ r: [String: Any], keep: Int? = nil) -> [String: Any] {
            guard now else { return ["result": r] }
            var r = r; r["resultType"] = "complete"; r["_meta"] = ["io.modelcontextprotocol/serverInfo": me]
            if let keep { r["ttlMs"] = keep; r["cacheScope"] = "private" }
            return ["result": r]
        }
        switch method {
        case "initialize":
            link.handshaken = true
            let asked = params["protocolVersion"] as? String ?? ""
            return ["result": ["protocolVersion": Self.older.contains(asked) ? asked : Self.older[0], "capabilities": ["tools": ["listChanged": true]], "serverInfo": me, "instructions": Tools.guide]]
        case "server/discover":
            guard now else { return fail(-32022, "Easel speaks \(Self.modern).", ["supported": [Self.modern], "requested": version ?? ""]) }
            return done(["supportedVersions": [Self.modern], "capabilities": ["tools": [:] as [String: Any]], "instructions": Tools.guide], keep: 3_600_000)
        case "ping": return done([:])
        case "tools/list": return done(["tools": Tools.all.filter { app[$0.ability] != .off }.map(\.listing)], keep: 0)
        case "tools/call":
            guard let name = params["name"] as? String, let tool = Tools.all.first(where: { $0.name == name }), app[tool.ability] != .off else { return fail(-32602, "There is no tool called \(params["name"] ?? "that").") }
            let call = Tools.Call(app: app, args: params["arguments"] as? [String: Any] ?? [:]) { text in
                if let token = meta["progressToken"] { link.send(["jsonrpc": "2.0", "method": "notifications/progress", "params": ["progressToken": token, "progress": 0, "message": text]]) }
            }
            do {
                let said = try await tool.run(call)
                return done(["content": [["type": "text", "text": said]], "isError": false])
            } catch {
                return done(["content": [["type": "text", "text": (error as? Tools.Trouble)?.text ?? CanvasError(error).localizedDescription]], "isError": true])
            }
        default: return fail(-32601, "Easel doesn’t do \(method).")
        }
    }
}
