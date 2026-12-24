import Foundation
import UniformTypeIdentifiers

enum CanvasError: LocalizedError, Equatable {
    case signedOut
    case expired
    case refused
    case missing
    case server(Int, String?)
    case unreadable
    case offline

    var errorDescription: String? {
        switch self {
        case .signedOut, .expired: "You’re signed out of Canvas."
        case .refused: "Your school doesn’t give you access to this."
        case .missing: "This isn’t in Canvas any more."
        case .server(_, let message): message ?? "Canvas couldn’t do that."
        case .unreadable: "Canvas sent something Easel can’t read."
        case .offline: "Can’t reach Canvas."
        }
    }

    init(_ error: Error) {
        if let known = error as? CanvasError { self = known }
        else if error is DecodingError { self = .unreadable }
        else { self = .offline }
    }
}

/// Everything that talks to Canvas goes through here, on the cookies of the
/// person's own sign-in.
actor CanvasClient {
    static let shared = CanvasClient()

    /// Form fields in order. Canvas reads repeated keys such as `recipients[]` as a list.
    typealias Form = [(String, String)]

    private let web: URLSession
    private let jar: HTTPCookieStorage
    private var account: Session?
    private var csrf: String?
    private var whenExpired: (@Sendable () async -> Void)?

    init() {
        let setup = URLSessionConfiguration.ephemeral
        setup.httpAdditionalHeaders = ["User-Agent": "Easel/0.2 (macOS)"]
        setup.httpMaximumConnectionsPerHost = 8
        setup.timeoutIntervalForRequest = 30
        #if DEBUG
        if Demo.on, Demo.live == nil { setup.protocolClasses = [DemoServer.self] }
        #endif
        web = URLSession(configuration: setup)
        jar = setup.httpCookieStorage!
    }

    // MARK: Session

    func setSessionExpiredHandler(_ handler: @escaping @Sendable () async -> Void) { whenExpired = handler }

    func seed(_ session: Session) {
        empty()
        account = session
        asked = nil
        csrf = session.csrfToken
        for cookie in session.cookies {
            if let made = cookie.httpCookie(defaultDomain: session.domain) { jar.setCookie(made) }
        }
    }

    func clear() { empty(); account = nil; csrf = nil }

    private func empty() { jar.cookies?.forEach(jar.deleteCookie) }

    /// The session as Canvas last refreshed it, so the next launch starts from live cookies.
    func current() -> Session? {
        guard var session = account, let cookies = jar.cookies, !cookies.isEmpty else { return nil }
        session.cookies = cookies.map { Cookie(name: $0.name, value: $0.value, domain: $0.domain, path: $0.path) }
        session.csrfToken = csrf
        return session.hasSessionCookie ? session : nil
    }

    func cookies() -> [HTTPCookie] { jar.cookies ?? [] }

    /// False when Canvas says the session is over. Throws when Canvas can't be reached.
    func validateSession() async throws -> Bool {
        guard account != nil else { return false }
        let (_, response) = try await web.data(for: request("GET", "/api/v1/users/self"))
        return (response as? HTTPURLResponse)?.statusCode != 401
    }

    func post(_ path: String) async { _ = try? await send("POST", path) }

    // MARK: Reading

    func data(_ path: String) async throws -> Data { try await perform(request("GET", path)).0 }

    /// Every page of a list, joined into one JSON array.
    func list(_ path: String, pages: Int = 30) async throws -> Data {
        var next: URL? = try url(path), out = Data("[".utf8), count = 0
        while let page = next, count < pages {
            let (data, response) = try await perform(request("GET", page.absoluteString))
            guard let from = data.firstIndex(of: UInt8(ascii: "[")), let to = data.lastIndex(of: UInt8(ascii: "]")), from < to else { throw CanvasError.unreadable }
            let inside = data[data.index(after: from)..<to]
            if inside.contains(where: { $0 > 32 }) {
                if out.count > 1 { out.append(UInt8(ascii: ",")) }
                out.append(inside)
            }
            next = Self.next(response)
            count += 1
        }
        out.append(UInt8(ascii: "]"))
        return out
    }

    func download(_ address: String, to place: URL) async throws {
        let (temp, response) = try await reach { try await self.web.download(for: self.request("GET", address)) }
        try await check(response, Data())
        try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: place)
        try FileManager.default.moveItem(at: temp, to: place)
    }

    // MARK: Changing

    /// Sends a change. A stale token is refreshed and the call tried once more.
    @discardableResult
    func send(_ method: String, _ path: String, _ form: Form = [], json: JSONValue? = nil, file: (String, URL)? = nil) async throws -> Data {
        let parts = try file.map { try Self.parts(form, $0.0, $0.1) }
        func attempt() async throws -> (Data, HTTPURLResponse) {
            var call = try request(method, path)
            if let parts {
                call.setValue("multipart/form-data; boundary=\(parts.edge)", forHTTPHeaderField: "Content-Type")
                call.httpBody = parts.body
                call.timeoutInterval = 600
            } else if let json {
                call.setValue("application/json", forHTTPHeaderField: "Content-Type")
                call.httpBody = try JSONEncoder().encode(json)
            } else if !form.isEmpty {
                call.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
                call.httpBody = Data(form.map { Self.escape($0.0) + "=" + Self.escape($0.1) }.joined(separator: "&").utf8)
            }
            return try await reach { let (d, r) = try await self.web.data(for: call); return (d, r as! HTTPURLResponse) }
        }
        var (data, response) = try await attempt()
        if response.statusCode == 422 || response.statusCode == 403 || response.statusCode == 401, let fresh = await freshToken(), fresh != csrf {
            csrf = fresh
            (data, response) = try await attempt()
        }
        try await check(response, data)
        return data
    }

    /// A form with one file in it, for the few calls that take files directly.
    private static func parts(_ form: Form, _ name: String, _ file: URL) throws -> (edge: String, body: Data) {
        let open = file.startAccessingSecurityScopedResource()
        defer { if open { file.stopAccessingSecurityScopedResource() } }
        let edge = "easel-\(UUID().uuidString)"
        var body = Data()
        for (key, value) in form { body.append(Data("--\(edge)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)\r\n".utf8)) }
        let type = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        body.append(Data("--\(edge)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"\(file.lastPathComponent.replacingOccurrences(of: "\"", with: "'"))\"\r\nContent-Type: \(type)\r\n\r\n".utf8))
        body.append(try Data(contentsOf: file, options: .mappedIfSafe))
        body.append(Data("\r\n--\(edge)--\r\n".utf8))
        return (edge, body)
    }

    /// Canvas takes a file in three steps: say what is coming, send it, confirm it. Returns the new file's id.
    func upload(_ file: URL, to path: String, extra: Form = [], told progress: (@Sendable (Double) -> Void)? = nil) async throws -> Int {
        let open = file.startAccessingSecurityScopedResource()
        defer { if open { file.stopAccessingSecurityScopedResource() } }
        let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
        let type = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let told = try await send("POST", path, [("name", file.lastPathComponent), ("size", String(bytes.count)), ("content_type", type)] + extra)
        // Quizzes wrap theirs in a list.
        let answer = try JSONSerialization.jsonObject(with: told) as? [String: Any]
        guard let ticket = (answer?["attachments"] as? [[String: Any]])?.first ?? answer, let to = ticket["upload_url"] as? String, let target = URL(string: to, relativeTo: try url("/")) else { throw CanvasError.unreadable }

        let edge = "easel-\(UUID().uuidString)"
        var body = Data()
        for (key, value) in ticket["upload_params"] as? [String: Any] ?? [:] where !(value is NSNull) {
            body.append(Data("--\(edge)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)\r\n".utf8))
        }
        let safe = file.lastPathComponent.replacingOccurrences(of: "\"", with: "'")
        body.append(Data("--\(edge)\r\nContent-Disposition: form-data; name=\"\(ticket["file_param"] as? String ?? "file")\"; filename=\"\(safe)\"\r\nContent-Type: \(type)\r\n\r\n".utf8))
        body.append(bytes)
        body.append(Data("\r\n--\(edge)--\r\n".utf8))
        var call = URLRequest(url: target)
        call.httpMethod = "POST"
        call.timeoutInterval = 600
        call.setValue("multipart/form-data; boundary=\(edge)", forHTTPHeaderField: "Content-Type")
        let ready = call
        let (data, response) = try await reach { try await self.web.upload(for: ready, from: body, delegate: KeepRedirect(progress)) }
        guard let http = response as? HTTPURLResponse else { throw CanvasError.unreadable }
        var result = data
        if (300..<400).contains(http.statusCode) || http.statusCode == 201, let place = http.value(forHTTPHeaderField: "Location") {
            result = try await perform(request("GET", place)).0
        } else {
            try await check(http, data)
        }
        guard let made = try JSONSerialization.jsonObject(with: result) as? [String: Any], let id = made["id"] as? Int else { throw CanvasError.unreadable }
        return id
    }

    private final class KeepRedirect: NSObject, URLSessionTaskDelegate {
        let progress: (@Sendable (Double) -> Void)?
        init(_ progress: (@Sendable (Double) -> Void)?) { self.progress = progress }
        func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData n: Int64, totalBytesSent sent: Int64, totalBytesExpectedToSend all: Int64) { if all > 0 { progress?(Double(sent) / Double(all)) } }
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    // MARK: Parts

    private func perform(_ call: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await reach { try await self.web.data(for: call) }
        try await check(response, data)
        return (data, response as! HTTPURLResponse)
    }

    private func reach<T>(_ work: () async throws -> T) async throws -> T {
        do { return try await work() }
        catch let error as CanvasError { throw error }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch is CancellationError { throw CancellationError() }
        catch { throw CanvasError.offline }
    }

    private func request(_ method: String, _ path: String) throws -> URLRequest {
        guard let account else { throw CanvasError.signedOut }
        let target = try url(path)
        var call = URLRequest(url: target)
        call.httpMethod = method
        call.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        if target.host() == account.domain {
            call.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            call.setValue("\(origin(account.domain))/", forHTTPHeaderField: "Referer")
            if method != "GET" {
                call.setValue("\(origin(account.domain))", forHTTPHeaderField: "Origin")
                if let token = liveToken() { call.setValue(token, forHTTPHeaderField: "X-CSRF-Token") }
            }
        }
        return call
    }

    /// Canvas rotates the token in a cookie on every response.
    private func liveToken() -> String? {
        jar.cookies?.first { $0.name == "_csrf_token" }.map { $0.value.removingPercentEncoding ?? $0.value } ?? csrf?.removingPercentEncoding ?? csrf
    }

    private func freshToken() async -> String? {
        struct Token: Decodable { var csrfToken: String? }
        guard let data = try? await data("/api/v1/csrf_token"), let token = try? Wire.decoder.decode(Token.self, from: data).csrfToken else { return liveToken() }
        let plain = token.removingPercentEncoding ?? token
        if let domain = account?.domain, let cookie = HTTPCookie(properties: [.name: "_csrf_token", .value: Self.escape(plain), .domain: domain, .path: "/", .secure: "TRUE"]) { jar.setCookie(cookie) }
        return plain
    }

    /// The last answer to "is this session still good", shared by calls that fail together.
    private var asked: (when: Date, still: Task<Bool, Never>)?
    private func stillSignedIn() async -> Bool {
        if let asked, Date.now.timeIntervalSince(asked.when) < 5 { return await asked.still.value }
        let still = Task { (try? await self.validateSession()) != false }
        asked = (.now, still)
        return await still.value
    }

    private func check(_ response: URLResponse, _ data: Data) async throws {
        guard let http = response as? HTTPURLResponse else { throw CanvasError.unreadable }
        switch http.statusCode {
        case 200..<300: return
        case 401:
            // Canvas can answer 401 both when the session is over and when a signed-in person may not see something, in the same words. Asking who this is tells them apart.
            if !String(decoding: data.prefix(400), as: UTF8.self).contains("unauthenticated"), await stillSignedIn() { throw CanvasError.refused }
            if let whenExpired { Task { await whenExpired() } }
            throw CanvasError.expired
        case 403: throw CanvasError.refused
        case 404: throw CanvasError.missing
        default: throw CanvasError.server(http.statusCode, Self.message(data))
        }
    }

    private static func message(_ data: Data) -> String? {
        func find(_ value: Any) -> String? {
            if let map = value as? [String: Any] {
                if let text = map["message"] as? String, text.contains(" ") { return text }
                return map.values.lazy.compactMap(find).first
            }
            return (value as? [Any])?.lazy.compactMap(find).first
        }
        return (try? JSONSerialization.jsonObject(with: data)).flatMap(find)
    }

    private func url(_ path: String) throws -> URL {
        guard let account else { throw CanvasError.signedOut }
        let full = path.hasPrefix("http") ? path : "\(origin(account.domain))\(path)"
        guard let made = URL(string: full) else { throw CanvasError.unreadable }
        return made
    }

    static func escape(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? text
    }

    private static func next(_ response: HTTPURLResponse) -> URL? {
        for part in response.value(forHTTPHeaderField: "Link")?.components(separatedBy: ",") ?? [] where part.contains("rel=\"next\"") {
            if let a = part.firstIndex(of: "<"), let b = part.firstIndex(of: ">") { return URL(string: String(part[part.index(after: a)..<b])) }
        }
        return nil
    }
}

/// How Canvas writes JSON.
enum Wire {
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        d.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = date(text) else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a date")) }
            return date
        }
        return d
    }()

    static func date(_ text: String) -> Date? {
        if let date = try? Date(text, strategy: .iso8601) { return date }
        if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return date }
        return try? Date.ISO8601FormatStyle(timeZone: .current).year().month().day().parse(text)
    }

    /// One odd item never costs the whole list.
    static func list<T: Decodable>(_ data: Data) throws -> [T] {
        try decoder.decode([Safe<T>].self, from: data).compactMap(\.value)
    }
    private struct Safe<T: Decodable>: Decodable { var value: T?; init(from decoder: Decoder) throws { value = try? T(from: decoder) } }
}
