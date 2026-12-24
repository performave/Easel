import Foundation

/// `Easel --mcp KEY`: carries MCP messages between the AI app that started it and the running Easel, which does all the work.
/// Never touches AppKit, so it has no Dock icon and no window.
enum Bridge {
    static var socketPath: String { URL.applicationSupportDirectory.appending(path: Demo.folder).appending(path: "mcp.sock").path }

    private static let lock = NSLock()
    private static var line: Int32 = -1
    /// Questions Easel hasn't answered yet, so they can be if it quits.
    private static var open: [String: Any] = [:]

    static func connect() -> Int32? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        guard withAddress(socketPath, { Darwin.connect(fd, $0, $1) }) == 0 else { close(fd); return nil }
        return fd
    }
    static func withAddress(_ path: String, _ work: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var a = sockaddr_un(); a.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: a.sun_path) else { return -1 }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: path.utf8) }
        return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { work($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    }
    static func write(_ data: Data, to fd: Int32) -> Bool {
        data.withUnsafeBytes { all in
            var from = 0
            while from < all.count { let n = Darwin.write(fd, all.baseAddress! + from, all.count - from); if n <= 0 { if n < 0, errno == EINTR { continue }; return false }; from += n }
            return true
        }
    }
    /// Calls `each` with every line until the other side closes.
    static func lines(_ fd: Int32, _ each: (Data) -> Bool) {
        var held = Data(), room = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(fd, &room, room.count)
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { break }
            held.append(contentsOf: room[0..<n])
            while let end = held.firstIndex(of: 10) {
                let one = Data(held[held.startIndex..<end]); held = Data(held[held.index(after: end)...])
                if !one.isEmpty, !each(one) { return }
            }
            if held.count > 16_000_000 { return }
        }
        if !held.isEmpty { _ = each(held) }
    }

    static func run(key: String) -> Never {
        signal(SIGPIPE, SIG_IGN)
        lines(0) { message in
            let found = (try? JSONSerialization.jsonObject(with: message)) as? [String: Any], id = found?["method"] != nil ? found?["id"] : nil
            if let id { lock.withLock { open["\(id)"] = id } }
            guard let fd = reach(key), write(message + [10], to: fd) else { if let id { fail(id) }; return true }
            return true
        }
        // The AI app is finished talking. Let the last answers through, then go.
        if let fd = lock.withLock({ line >= 0 ? line : nil }) { shutdown(fd, SHUT_WR); for _ in 0..<600 { if lock.withLock({ line < 0 }) { break }; usleep(100_000) } }
        exit(0)
    }

    /// The way to Easel, opening it quietly when it isn't running.
    private static func reach(_ key: String) -> Int32? {
        if let fd = lock.withLock({ line >= 0 ? line : nil }) { return fd }
        var fd = connect()
        if fd == nil { launch(); for _ in 0..<60 where fd == nil { usleep(200_000); fd = connect() } }
        guard let fd, write(Data("{\"easel\":\"\(key.filter { $0.isLetter || $0.isNumber || "_-".contains($0) })\"}\n".utf8), to: fd) else { return nil }
        lock.withLock { line = fd }
        Foundation.Thread.detachNewThread {
            lines(fd) { answer in
                if let id = ((try? JSONSerialization.jsonObject(with: answer)) as? [String: Any])?["id"] { lock.withLock { open["\(id)"] = nil } }
                say(answer); return true
            }
            let left = lock.withLock { close(fd); line = -1; let l = Array(open.values); return l }
            left.forEach(fail)
        }
        return fd
    }
    private static func launch() {
        let p = Process(); p.executableURL = URL(filePath: "/usr/bin/open"); p.arguments = ["-g", Bundle.main.bundlePath]
        #if DEBUG
        if Demo.on {
            let env = ProcessInfo.processInfo.environment
            guard let script = env["EASEL_WAKE"] else { return }
            p.arguments = ["-g", "-n"] + ["EASEL_HOME", "EASEL_LIVE", "EASEL_SHOTS"].flatMap { k in env[k].map { ["--env", "\(k)=\($0)"] } ?? [] } + [Bundle.main.bundlePath, "--args", "-demo", "YES", "-ApplePersistenceIgnoreState", "YES", "-do", script]
        }
        #endif
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
    }
    private static func say(_ data: Data) { lock.withLock { _ = write(data + [10], to: 1) } }
    private static func fail(_ id: Any) {
        lock.withLock { open["\(id)"] = nil }
        if let d = try? JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": id, "error": ["code": -32603, "message": "Easel isn’t answering. Open it, and check that this app is still there under AI apps."]]) { say(d) }
    }
}
