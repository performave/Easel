import Foundation
import Observation
import WebKit

/// Who is signed in. Restores the last session at launch, runs the school's own sign-in,
/// and asks again when Canvas ends the session, without losing what is open.
@MainActor
@Observable
final class AuthManager {
    enum Status { case unknown, unauthenticated, authenticated }

    private(set) var status: Status = .unknown
    private(set) var domain: String?
    var pendingLogin: LoginRequest?
    /// Set when a session ran out mid-use: sign-in appears over the app instead of replacing it.
    var renewing = false

    private let client = CanvasClient.shared
    private var started = false

    struct LoginRequest: Identifiable { let id = UUID(); let domain: String }

    enum LoginError: LocalizedError {
        case invalidDomain, incomplete
        var errorDescription: String? {
            switch self {
            case .invalidDomain: "That doesn’t look like a Canvas address."
            case .incomplete: "Sign-in didn’t finish. Try again."
            }
        }
    }

    func bootstrap(_ library: Library) async {
        guard !started else { return }
        started = true
        await client.setSessionExpiredHandler { [weak self] in await self?.sessionExpired() }
        #if DEBUG
        if Demo.on {
            if ProcessInfo.processInfo.arguments.contains("-signedout") {
                status = .unauthenticated
                #if DEBUG
                Task { await DemoScript.run() }
                #endif
                return
            }
            let session = Demo.live?.session ?? Demo.session
            await client.seed(session)
            await WebCookies.share()
            domain = session.domain; status = .authenticated
            await library.start(domain: session.domain)
            return
        }
        #endif
        guard let session = SessionStore.load() else { status = .unauthenticated; return }
        await client.seed(session)
        domain = session.domain
        library.domain = session.domain
        // Cookies can die while the app is closed. Offline still opens, on what was last read.
        if (try? await client.validateSession()) == false { status = .unauthenticated; pendingLogin = LoginRequest(domain: session.domain); return }
        await WebCookies.share()
        status = .authenticated
        await library.start(domain: session.domain)
    }

    func startLogin(domain raw: String) throws { pendingLogin = LoginRequest(domain: try Self.normalizeDomain(raw)) }

    func cancelLogin() { pendingLogin = nil; renewing = false }

    /// False when Canvas doesn't know this session as anyone yet.
    func completeLogin(_ session: Session, _ library: Library) async throws -> Bool {
        guard session.hasSessionCookie else { throw LoginError.incomplete }
        await client.seed(session)
        if (try? await client.validateSession()) == false { return false }
        try SessionStore.save(session)
        let back = status == .authenticated
        domain = session.domain
        status = .authenticated
        pendingLogin = nil
        renewing = false
        await library.start(domain: session.domain)
        // Whatever was on screen when the session ended gets another go.
        if back { await library.refreshAll() }
        return true
    }

    private func sessionExpired() { if status == .authenticated, !renewing { renewing = true } }

    func logout(_ library: Library) async {
        try? await client.send("DELETE", "/logout")
        await client.clear()
        SessionStore.clear()
        await Self.clearWebData()
        library.desk.close()
        library.reset()
        Materials.forget()
        domain = nil
        status = .unauthenticated
    }

    /// Canvas renews its cookies as they are used, so keep the newest.
    static func keep() async {
        guard !Demo.on, let session = await CanvasClient.shared.current(), session != SessionStore.load() else { return }
        try? SessionStore.save(session)
    }

    static func normalizeDomain(_ input: String) throws -> String {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["https://", "http://"] where text.hasPrefix(prefix) { text.removeFirst(prefix.count) }
        text = text.split(separator: "/").first.map(String.init) ?? ""
        guard text.contains("."), !text.contains(" ") else { throw LoginError.invalidDomain }
        return text
    }

    /// Signing out also ends the school's own remembered sign-in.
    static func clearWebData() async {
        await WebCookies.store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }
}
