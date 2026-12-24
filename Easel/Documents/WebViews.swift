import SwiftUI
import WebKit

@MainActor enum WebCookies {
    /// Where web views keep cookies. Test runs get one that is gone when they quit, so signing in or out there never touches a real sign-in.
    static let store: WKWebsiteDataStore = Demo.on ? .nonPersistent() : .default()
    /// Web views and the API share one sign-in.
    static func share() async {
        let store = store.httpCookieStore
        for cookie in await CanvasClient.shared.cookies() { await store.setCookie(cookie) }
    }
}

/// Canvas-written HTML, drawn in Easel's type. Sizes itself to its content when `fits`,
/// otherwise scrolls on its own.
struct HTMLView: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var html: String
    var source: Item?
    var fits = false
    var padding: CGFloat = 0
    var onAction: (URL) -> Void = { _ in }
    @State private var height: CGFloat = 24

    var body: some View {
        HTMLSurface(html: Self.document(html, padding: padding), base: URL(string: "\(origin(library.domain))/"), fits: fits, height: $height, thumb: fits ? nil : source) { url, text, apart in
            if url.scheme == "easel" { onAction(url); return }
            if let item = CanvasLink.item(url.absoluteString, title: text, domain: library.domain) { opener.open(item, from: source, apart: apart) }
            else { NSWorkspace.shared.open(url) }
        }
        .frame(height: fits ? height : nil)
    }

    static func document(_ body: String, padding: CGFloat) -> String {
        """
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><style>\(Fonts.css)
        :root{color-scheme:light dark;--ink:#1c2024;--second:#60646c;--focus:#1d6fb8;--line:rgba(0,6,46,.13);--tray:#f3f4f6;--card:#fff;--right:#218358;--wrong:#ce2c31}
        @media(prefers-color-scheme:dark){:root{--ink:#edeef0;--second:#b0b4ba;--focus:#70b8ff;--line:rgba(255,255,255,.14);--tray:#2a2c30;--card:#202225;--right:#3dd68c;--wrong:#ff9592}}
        html{font:15px/1.55 Geist,-apple-system,sans-serif;color:var(--ink);-webkit-font-smoothing:antialiased;overflow-wrap:break-word}
        body{margin:0;padding:\(Int(padding))px}
        body>:first-child{margin-top:0}body>:last-child{margin-bottom:0}
        h1,h2,h3,h4{font-weight:500;letter-spacing:-.01em;line-height:1.3;margin:1.3em 0 .5em}h1{font-size:22px}h2{font-size:19px}h3{font-size:17px}h4{font-size:15px}
        p{margin:.7em 0}ul,ol{padding-left:1.5em}li{margin:.25em 0}
        a{color:var(--focus);text-decoration:none}a:hover{text-decoration:underline}
        img,video{max-width:100%;height:auto;border-radius:6px}img.equation_image{border-radius:0;vertical-align:middle}
        @media(prefers-color-scheme:dark){img.equation_image{filter:invert(1) hue-rotate(180deg)}[style*="color"]:not(a){color:inherit!important;background-color:transparent!important}}
        iframe{max-width:100%;border:0;border-radius:8px}
        table{border-collapse:collapse;max-width:100%}td,th{border:1px solid var(--line);padding:6px 10px;text-align:left}
        pre,code{font:13px/1.5 ui-monospace,Menlo,monospace;background:var(--tray);border-radius:5px}code{padding:1px 4px}pre{padding:12px;overflow:auto}
        blockquote{margin:.8em 0;padding-left:14px;border-left:2px solid var(--line);color:var(--second)}hr{border:0;border-top:1px solid var(--line);margin:1.4em 0}
        .blank{display:inline-grid;place-items:center;min-width:44px;height:22px;border-radius:6px;background:var(--tray);font-weight:500;font-size:13px}
        .screenreader-only,.hidden-readable{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)}
        \(threadCSS)\(quizCSS)</style></head><body>\(body)</body></html>
        """
    }
    /// Canvas's marked quiz, whose markup expects a stylesheet that isn't here.
    private static let quizCSS = """
    .quiz-submission :is(.hidden,.move,.links,.clear,.answer_weight,.original_question_text,.empty){display:none}
    .quiz-submission .answer_type{display:block}
    .quiz-submission .display_question{border:1px solid var(--line);border-radius:12px;padding:14px 16px;margin:14px 0}
    .quiz-submission .header{display:flex;gap:12px;font-weight:500}.quiz-submission .question_points_holder{margin-left:auto;font-weight:400;color:var(--second)}
    .quiz-submission .select_answer{display:flex;align-items:center;gap:8px}.quiz-submission .select_answer label{flex:1}
    .quiz-submission .answer{display:flex;align-items:center;gap:8px;flex-wrap:wrap;padding:7px 10px;margin:4px 0;border-radius:8px}.quiz-submission .answer>.answer_type{flex:1}
    .quiz-submission .answer.selected_answer{background:var(--tray)}
    .quiz-submission .answer.selected_answer::after{content:"Your answer";font-size:13px;color:var(--second)}
    .quiz-submission .answer.selected_answer.correct_answer::after{content:"Your answer, correct";color:var(--right)}
    .quiz-submission .answer.selected_answer.wrong_answer::after{content:"Your answer, wrong";color:var(--wrong)}
    .quiz-submission .answer.no_answer::after{content:""!important}.quiz-submission .answer.no_answer:has(input):not(:has(a))>*{display:none}.quiz-submission .answer.no_answer:has(input):not(:has(a))::after{content:"Left blank"!important;color:var(--second)!important}
    .quiz-submission .show_correct_answers .answer.correct_answer:not(.selected_answer)::after{content:"Correct answer";font-size:13px;color:var(--right)}
    .quiz-submission .answer_match{display:flex;gap:12px}.quiz-submission .answer_match_left,.quiz-submission .answer_match_left_html{min-width:110px;font-weight:500}
    .quiz-submission :is(input[type=text],select){font:inherit;color:var(--ink);background:var(--tray);border:1px solid var(--line);border-radius:6px;padding:4px 8px;opacity:1}
    .quiz-submission .quiz_score{font-size:19px;font-weight:500}.quiz-submission .quiz_comment{flex-basis:100%;color:var(--second)}
    """
    private static let threadCSS = """
    .e{position:relative;padding:14px 0 2px 44px;border-top:1px solid var(--line)}.e .e{border:0;margin-top:2px}.e.first{border:0}
    .av{position:absolute;left:0;top:14px;width:32px;height:32px;border-radius:50%;background:var(--tray);display:grid;place-items:center;font-weight:500;font-size:13px;color:var(--second);object-fit:cover}
    .who{font-weight:500}.when{color:var(--second);font-size:13px;margin-left:8px;font-weight:400}.new::after{content:"";display:inline-block;width:7px;height:7px;border-radius:50%;background:var(--focus);margin-left:8px;vertical-align:middle}
    .landed{animation:land 2.4s ease-out}@keyframes land{0%,40%{background:color-mix(in srgb,var(--focus) 14%,transparent)}}
    .e,.fresh,.mine{scroll-margin-top:52px}.bar{position:sticky;top:0;z-index:2;background:var(--card);margin:18px -24px 0;padding:10px 24px;display:flex;gap:16px;align-items:baseline;border-bottom:1px solid var(--line)}.bar b{font-weight:500;font-size:17px;margin-right:auto}.bar a{font-size:13px}
    .act{margin:4px 0 12px;font-size:13px;display:flex;gap:14px}.act a{color:var(--second)}.gone{color:var(--second)}
    """
}

/// A web view that lets its parent scroll when it is as tall as its content.
private final class PassingWebView: WKWebView {
    var passes = false
    override func scrollWheel(with event: NSEvent) {
        if passes, abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) { nextResponder?.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
    }
}

private struct HTMLSurface: NSViewRepresentable {
    var html: String
    var base: URL?
    var fits: Bool
    @Binding var height: CGFloat
    var thumb: Item?
    var onLink: (URL, String, Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> WKWebView {
        let setup = WKWebViewConfiguration()
        setup.userContentController.add(Relay(context.coordinator), name: "easel")
        setup.userContentController.addUserScript(.init(source: """
        document.addEventListener('click',e=>{const a=e.target.closest('a[href]');if(!a)return;const h=a.getAttribute('href');e.preventDefault();if(h==='#next-new'||h==='#next-mine'){const all=[...document.querySelectorAll(h==='#next-new'?'.fresh':'.mine')],y=all.find(x=>x.getBoundingClientRect().top>90)||all[0];if(y)y.scrollIntoView({behavior:'smooth',block:'start'});return}if(h.startsWith('#')){const t=document.getElementById(decodeURIComponent(h.slice(1)))||document.getElementsByName(h.slice(1))[0];if(t)t.scrollIntoView({behavior:'smooth'});return}webkit.messageHandlers.easel.postMessage({href:a.href,text:a.textContent.trim()||a.title||'',apart:e.metaKey})},true);
        // Posts count as read once they have been on screen for a moment.
        const timers=new Map(),eye=new IntersectionObserver(l=>{for(const x of l){const id=x.target.dataset.seen;if(x.isIntersecting)timers.set(id,setTimeout(()=>{eye.unobserve(x.target);webkit.messageHandlers.easel.postMessage({href:'easel://seen/'+id})},1200));else clearTimeout(timers.get(id))}},{threshold:1});
        window.easelWatch=()=>document.querySelectorAll('[data-seen]').forEach(x=>eye.observe(x));easelWatch();
        \(fits ? "const tell=()=>webkit.messageHandlers.easel.postMessage({height:Math.ceil(document.body.getBoundingClientRect().height)});new ResizeObserver(tell).observe(document.body);addEventListener('load',tell);tell();" : "")
        """, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let view = PassingWebView(frame: .zero, configuration: setup)
        view.passes = fits
        view.setValue(false, forKey: "drawsBackground")
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        context.coordinator.shown = html
        view.loadHTMLString(html, baseURL: base)
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.parent = self
        guard context.coordinator.shown != html else { return }
        context.coordinator.shown = html
        guard context.coordinator.ready, let a = html.range(of: "<body>"), let b = html.range(of: "</body>", options: .backwards) else { view.loadHTMLString(html, baseURL: base); return }
        // Swap the words and leave the page where it was, so nobody loses their place.
        view.callAsyncJavaScript("const y=scrollY;document.body.innerHTML=body;scrollTo(0,y);easelWatch();const n=document.querySelector('.landed');if(n)n.scrollIntoView({block:'nearest',behavior:'smooth'})", arguments: ["body": String(html[a.upperBound..<b.lowerBound])], in: nil, in: .page)
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) { view.configuration.userContentController.removeAllScriptMessageHandlers() }

    private final class Relay: NSObject, WKScriptMessageHandler {
        weak var to: Coordinator?
        init(_ to: Coordinator) { self.to = to }
        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) { to?.hear(message.body as? [String: Any] ?? [:]) }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var parent: HTMLSurface
        var shown = "", ready = false
        init(_ parent: HTMLSurface) { self.parent = parent }

        func hear(_ body: [String: Any]) {
            if let h = body["height"] as? Double { if abs(parent.height - h) > 0.5 { parent.height = max(1, h) } }
            else if let href = body["href"] as? String, let url = URL(string: href) { parent.onLink(url, body["text"] as? String ?? "", body["apart"] as? Bool ?? false) }
        }
        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.navigationType == .linkActivated, let url = action.request.url else { return .allow }
            parent.onLink(url, "", action.modifierFlags.contains(.command))
            return .cancel
        }
        func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) { ready = true; if let item = parent.thumb { Thumbs.shared.take(from: view, for: item) } }
    }
}

/// A live website or a Canvas screen Easel has no version of its own for, already signed in.
@MainActor @Observable
final class WebPage: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    let view: WKWebView
    private(set) var title = ""
    private(set) var url: URL?
    private(set) var loading = false
    private(set) var canGoBack = false
    private(set) var failed = false
    @ObservationIgnored var item: Item?
    @ObservationIgnored private var watches: [NSKeyValueObservation] = []
    @ObservationIgnored private var popups: [NSWindow] = []
    @ObservationIgnored private var saves: [ObjectIdentifier: URL] = [:]

    init(domain: String) {
        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = WebCookies.store
        setup.preferences.isElementFullscreenEnabled = true
        setup.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15"
        // Easel already shows the course and where you are, so Canvas's own frame steps aside.
        let css = "#header,.ic-app-header,#left-side,.ic-app-nav-toggle-and-crumbs,.ic-app-course-menu,#flash_message_holder:empty,.ic-app-footer,#footer{display:none!important}#wrapper,.ic-Layout-wrapper,#main,.ic-Layout-columns,body.course-menu-expanded #main{margin-left:0!important;max-width:none!important}#content{padding:20px!important}"
        setup.userContentController.addUserScript(.init(source: "if(location.hostname===\(Self.quoted(domain))&&!location.pathname.startsWith('/login')){const s=document.createElement('style');s.textContent=\(Self.quoted(css));document.documentElement.append(s)}", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        view = WKWebView(frame: .zero, configuration: setup)
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        watches = [
            view.observe(\.title) { [weak self] v, _ in MainActor.assumeIsolated { self?.title = v.title ?? "" } },
            view.observe(\.url) { [weak self] v, _ in MainActor.assumeIsolated { self?.url = v.url } },
            view.observe(\.isLoading) { [weak self] v, _ in MainActor.assumeIsolated { self?.loading = v.isLoading } },
            view.observe(\.canGoBack) { [weak self] v, _ in MainActor.assumeIsolated { self?.canGoBack = v.canGoBack } },
        ]
    }
    private static func quoted(_ s: String) -> String { String(decoding: (try? JSONEncoder().encode(s)) ?? Data("\"\"".utf8), as: UTF8.self) }

    func go(_ address: String) { failed = false; if let url = URL(string: address) { view.load(URLRequest(url: url)) } }

    func webView(_ v: WKWebView, didFinish navigation: WKNavigation!) {
        if let item { Task { try? await Task.sleep(for: .seconds(1)); Thumbs.shared.take(from: v, for: item) } }
    }
    func webView(_ v: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let code = (error as NSError).code
        if code != NSURLErrorCancelled, code != 102 { failed = true }
    }
    func webView(_ v: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let attached = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") ?? false
        return !response.canShowMIMEType || (attached && response.isForMainFrame) ? .download : .allow
    }
    func webView(_ v: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ v: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename name: String) async -> URL? {
        var to = URL.downloadsDirectory.appending(path: name), n = 2
        while FileManager.default.fileExists(atPath: to.path) { let u = URL(filePath: name); to = URL.downloadsDirectory.appending(path: "\(u.deletingPathExtension().lastPathComponent) \(n).\(u.pathExtension)"); n += 1 }
        saves[ObjectIdentifier(download)] = to
        return to
    }
    func downloadDidFinish(_ download: WKDownload) { if let to = saves.removeValue(forKey: ObjectIdentifier(download)) { NSWorkspace.shared.activateFileViewerSelecting([to]) } }

    // Tools such as Panopto and Google sign-in open real popups and talk back to the page.
    func webView(_ v: WKWebView, createWebViewWith setup: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let made = WKWebView(frame: .init(x: 0, y: 0, width: windowFeatures.width?.doubleValue ?? 1000, height: windowFeatures.height?.doubleValue ?? 760), configuration: setup)
        made.navigationDelegate = self; made.uiDelegate = self
        let window = NSWindow(contentRect: made.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = made
        window.title = action.request.url?.host() ?? "Easel"
        window.center(); window.makeKeyAndOrderFront(nil)
        popups.append(window)
        return made
    }
    func webViewDidClose(_ v: WKWebView) { popups.removeAll { if $0.contentView === v { $0.close(); return true }; return false } }

    func webView(_ v: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = p.allowsMultipleSelection; panel.canChooseDirectories = p.allowsDirectories
        return await panel.begin() == .OK ? panel.urls : nil
    }
    func webView(_ v: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async { let a = NSAlert(); a.messageText = message; a.runModal() }
    func webView(_ v: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        let a = NSAlert(); a.messageText = message; a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel"); return a.runModal() == .alertFirstButtonReturn
    }
    func webView(_ v: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo) async -> String? {
        let a = NSAlert(); a.messageText = prompt; let f = NSTextField(string: defaultText ?? ""); f.frame.size = .init(width: 260, height: 24); a.accessoryView = f
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel"); return a.runModal() == .alertFirstButtonReturn ? f.stringValue : nil
    }
    // macOS still asks the person once for the app itself.
    func webView(_ v: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision { .prompt }
}

struct WebSurface: NSViewRepresentable {
    var page: WebPage
    func makeNSView(context: Context) -> WKWebView { page.view }
    func updateNSView(_ view: WKWebView, context: Context) {}
}

/// Small pictures of what is open, for the strip's map and overview.
@MainActor @Observable
final class Thumbs {
    static let shared = Thumbs()
    private(set) var pictures: [String: NSImage] = [:]
    func set(_ image: NSImage?, for item: Item) { if let image { pictures[item.id] = image } }
    func take(from view: WKWebView, for item: Item) {
        guard view.bounds.width > 40, view.bounds.height > 40 else { return }
        let setup = WKSnapshotConfiguration()
        setup.rect = CGRect(x: 0, y: 0, width: view.bounds.width, height: min(view.bounds.height, view.bounds.width * 1.3))
        setup.snapshotWidth = 440
        view.takeSnapshot(with: setup) { image, _ in Thumbs.shared.set(image, for: item) }
    }
}
