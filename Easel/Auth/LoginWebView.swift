import SwiftUI
import WebKit

/// Hosts a `WKWebView` pointed at `https://{domain}/login` and waits for Canvas
/// to redirect back to its root after SSO completes. At that point it harvests
/// every cookie (including HttpOnly session cookies) from the web data store —
/// this is the native equivalent of the Rust `begin_login` cookie harvest.
struct LoginWebView: NSViewRepresentable {
    let domain: String
    /// Called with a session that might be signed in; answers whether Canvas says it is. Also told when the page can't be reached.
    let onComplete: (Result<Session, Error>) async -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(domain: domain, onComplete: onComplete)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        // Persistent store so the SSO IdP cookies survive; logout wipes it.
        config.websiteDataStore = WebCookies.store
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        if let url = URL(string: "\(origin(domain))/login") {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let domain: String
        private let onComplete: (Result<Session, Error>) async -> Bool
        private var finished = false

        init(domain: String, onComplete: @escaping (Result<Session, Error>) async -> Bool) {
            self.domain = domain
            self.onComplete = onComplete
        }

        /// As soon as Canvas answers with a page. Waiting for all of its dashboard to load would only keep people looking at it.
        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            guard !finished, let url = webView.url, let host = url.host() else { return }
            // Canvas lands you at "/" (or "/?login_success=1") after SSO; the
            // "/login" form is where we started, so keep waiting on it.
            let path = url.path
            if path == "/login" || path.hasPrefix("/login/") { return }
            // Some schools answer at one address and move you to another. Only Canvas sets its session cookie, so that decides.
            harvestCookies(from: webView, host: host)
        }

        struct Unreachable: LocalizedError { var host: String; var errorDescription: String? { "Nothing answered at \(host). Check the spelling, or your connection." } }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let code = (error as NSError).code
            guard !finished, code != NSURLErrorCancelled, code != 102 else { return }
            let failure = Unreachable(host: ((error as NSError).userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.host() ?? domain)
            Task { _ = await onComplete(.failure(failure)) }
        }

        private func harvestCookies(from webView: WKWebView, host: String) {
            let store = webView.configuration.websiteDataStore.httpCookieStore
            store.getAllCookies { [weak self] httpCookies in
                guard let self, !self.finished else { return }

                var cookies: [Cookie] = []
                var csrfToken: String?
                for cookie in httpCookies where Self.matches(cookie.domain, host) {
                    cookies.append(Cookie(
                        name: cookie.name,
                        value: cookie.value,
                        domain: cookie.domain,
                        path: cookie.path
                    ))
                    if cookie.name == "_csrf_token" {
                        csrfToken = cookie.value.removingPercentEncoding ?? cookie.value
                    }
                }

                let session = Session(domain: host, cookies: cookies, csrfToken: csrfToken)
                guard session.hasSessionCookie else {
                    // Not a completed login yet — let navigation continue.
                    return
                }
                // Visitors get a session cookie too, on pages such as a forgotten password.
                self.finished = true
                Task { if await !self.onComplete(.success(session)) { self.finished = false } }
            }
        }

        private static func matches(_ cookie: String, _ host: String) -> Bool {
            let c = cookie.hasPrefix(".") ? String(cookie.dropFirst()) : cookie
            return host == c || host.hasSuffix("." + c)
        }
    }
}
