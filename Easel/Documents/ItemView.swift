import SwiftUI
import PDFKit
import QuickLookUI
import AVKit

/// Draws any item. The same view fills a column or a window.
struct ItemView: View {
    var item: Item
    var body: some View {
        switch item.kind {
        case .assignment: AssignmentDoc(item: item)
        case .section: SectionView(section: Section(rawValue: item.ref) ?? .home, context: item.context)
        case .page: PageDoc(item: item)
        case .file: FileDoc(item: item)
        case .topic: TopicDoc(item: item)
        case .quiz: QuizDoc(item: item)
        case .web: WebDoc(item: item)
        case .submission: SubmissionDoc(item: item)
        case .draft: DraftDoc(item: item)
        case .account: AccountDoc(item: item)
        case .person: PersonDoc(item: item)
        case .reviews: ReviewDoc(item: item)
        case .rubric: RubricDoc(item: item)
        }
    }
}

struct ItemTitle: View {
    var item: Item
    var body: some View {
        HStack(spacing: 9) {
            Icon(item.icon, size: 18).foregroundStyle(Color.ink)
            Text(item.title).font(.geist(14, .medium)).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle).help(item.title)
        }
    }
}

/// What can be done with an item from its title bar.
struct ItemActions: View {
    @Environment(Library.self) private var library
    var item: Item
    @State private var saving = false
    var body: some View {
        if item.kind == .file {
            if saving { ProgressView().controlSize(.mini).frame(width: 30) } else {
                IconButton("importFile", "Save to Downloads") {
                    saving = true
                    Task {
                        await library.change { let q = library.query(API.file(item.number)); await q.load(); guard let f = q.value else { throw q.error ?? .missing }; try await FileStore.shared.save(f) }
                        saving = false
                    }
                }
            }
        }
        if let url = address { IconButton("globe.americas", "Open in browser") { NSWorkspace.shared.open(url) } }
    }
    private var address: URL? {
        let base = "\(origin(library.domain))/\(item.context)"
        let text: String? = switch item.kind {
        case .assignment, .submission, .rubric: "\(base)/assignments/\(item.ref)"
        case .page: "\(base)/pages/\(CanvasClient.escape(item.ref))"
        case .topic: "\(base)/discussion_topics/\(item.ref)"
        case .quiz: "\(base)/quizzes/\(item.ref)"
        case .web: item.ref
        case .reviews: "\(base)/assignments/\(item.ref)"
        case .person: "\(base)/users/\(item.ref)"
        case .file, .section, .draft, .account: nil
        }
        return text.flatMap(URL.init)
    }
}

// MARK: Pages and instructions

struct PageDoc: View {
    @Environment(Library.self) private var library
    var item: Item
    var body: some View {
        Loaded(library.query(API.page(item.context, item.ref))) { page in
            if page.lockedForUser == true { Empty("lock", page.lockExplanation?.plain ?? "This page is locked.") }
            else { HTMLView(html: "<h1>\((page.title ?? item.title).escapedHTML)</h1>" + (page.body ?? ""), source: item, padding: 24) }
        }
    }
}

struct AssignmentDoc: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var item: Item
    var body: some View {
        Loaded(library.query(API.assignment(item.course ?? 0, item.number))) { a in
            VStack(spacing: 0) {
                if opener.workspace?.assignment != item.number {
                    HStack { Text(a.dueAt?.dueFull ?? "No due date"); Spacer(); Button("Open with materials") { opener.go(.workspace(.init(context: item.context, assignment: a.id, title: a.title))) }.buttonStyle(QuietButton()) }.padding(12).hairline(.bottom)
                }
                if a.lockedForUser == true, (a.description ?? "").isEmpty { Empty("lock", a.lockExplanation?.plain ?? "This assignment is locked.") }
                else { HTMLView(html: "<h1>\(a.title.escapedHTML)</h1>" + (a.description ?? "<p>No instructions</p>"), source: item, padding: 24) }
            }
        }
    }
}

// MARK: Files

struct FileDoc: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var item: Item
    @State private var place: URL?
    @State private var error: String?
    var body: some View {
        Group {
            if let place { FileSurface(url: place, item: item) }
            else if let error {
                VStack { Empty("page", error) { load() }; Button("Open in Canvas") { opener.open(.web("\(origin(library.domain))/\(item.context.isEmpty ? "" : item.context + "/")files/\(item.ref)", item.title), from: item) }.buttonStyle(QuietButton()).padding(.bottom, 40) }
            } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task(id: item.id) { load() }
    }
    private func load() {
        error = nil
        Task {
            let q = library.query(API.file(item.number))
            await q.load(maxAge: 600)
            guard let file = q.value else { error = (q.error ?? .missing).localizedDescription; return }
            if file.lockedForUser == true { error = "This file is locked."; return }
            do { place = try await FileStore.shared.local(file) } catch is CancellationError {} catch {
                // The address Canvas gives for a file runs out, so ask for a new one once.
                await q.refresh()
                do { if let f = q.value { place = try await FileStore.shared.local(f) } } catch { self.error = CanvasError(error).localizedDescription }
            }
        }
    }
}

struct FileSurface: View {
    var url: URL
    var item: Item
    var body: some View {
        switch url.pathExtension.lowercased() {
        case "pdf": PDFPane(url: url, item: item)
        case "mp4", "mov", "m4v", "mp3", "m4a", "wav", "aac": MoviePane(url: url)
        default: QuickLookPane(url: url, item: item)
        }
    }
}

private struct PDFPane: View {
    var url: URL, item: Item
    @State private var view = PDFView()
    @State private var finding = false
    @State private var text = ""
    @State private var page = 1
    @State private var pages = 0
    @State private var hits: [PDFSelection] = []
    @State private var at = 0
    var body: some View {
        Surface(view: view, url: url, item: item, page: $page, pages: $pages)
            .overlay(alignment: .bottomTrailing) {
                HStack(spacing: 2) {
                    if finding {
                        Field(prompt: "Find", text: $text, icon: "search") { step(1) }.frame(width: 170)
                        if !text.isEmpty { Text(hits.isEmpty ? "None" : "\(at + 1) of \(hits.count)").font(.geist(12)).padding(.horizontal, 4) }
                        IconButton("close", "Close find", size: 28) { finding = false; text = ""; view.highlightedSelections = nil }
                    } else {
                        Text("\(page) / \(pages)").font(.geist(12)).monospacedDigit().padding(.horizontal, 8)
                        IconButton("search", "Find in file", size: 28) { finding = true }
                        IconButton("minus", "Zoom out", size: 28) { view.zoomOut(nil) }
                        IconButton("plus", "Zoom in", size: 28) { view.zoomIn(nil) }
                        IconButton("fitWidth", "Fit width", size: 28) { view.autoScales = true }
                    }
                }.padding(4).floating(12).padding(12)
            }
            .onChange(of: text) {
                hits = text.count > 1 ? view.document?.findString(text, withOptions: [.caseInsensitive, .diacriticInsensitive]) ?? [] : []
                hits.forEach { $0.color = NSColor(hex: 0xffd84d) }
                view.highlightedSelections = hits; at = 0
                if let first = hits.first { view.go(to: first) }
            }
    }
    private func step(_ by: Int) { guard !hits.isEmpty else { return }; at = (at + by + hits.count) % hits.count; view.go(to: hits[at]); view.setCurrentSelection(hits[at], animate: true) }

    private struct Surface: NSViewRepresentable {
        var view: PDFView, url: URL, item: Item
        @Binding var page: Int
        @Binding var pages: Int
        func makeCoordinator() -> Watch { Watch() }
        func makeNSView(context: Context) -> PDFView {
            view.autoScales = true; view.displayMode = .singlePageContinuous; view.backgroundColor = .clear; view.pageShadowsEnabled = false
            view.document = PDFDocument(url: url)
            let count = view.document?.pageCount ?? 0
            DispatchQueue.main.async { pages = count }
            Thumbs.shared.set(view.document?.page(at: 0)?.thumbnail(of: .init(width: 440, height: 600), for: .cropBox), for: item)
            context.coordinator.token = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: view, queue: .main) { [weak view] _ in
                MainActor.assumeIsolated { if let view, let p = view.currentPage, let n = view.document?.index(for: p) { page = n + 1 } }
            }
            return view
        }
        func updateNSView(_ view: PDFView, context: Context) {}
        final class Watch { var token: NSObjectProtocol?; deinit { token.map(NotificationCenter.default.removeObserver) } }
    }
}

private struct QuickLookPane: NSViewRepresentable {
    var url: URL, item: Item
    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.autostarts = true; view.previewItem = url as NSURL
        let request = QLThumbnail(url)
        Task { Thumbs.shared.set(await request.image(), for: item) }
        return view
    }
    func updateNSView(_ view: QLPreviewView, context: Context) { if view.previewItem?.previewItemURL != url { view.previewItem = url as NSURL } }
    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) { view.close() }
}

private struct MoviePane: View {
    @State private var player: AVPlayer
    init(url: URL) { _player = State(initialValue: AVPlayer(url: url)) }
    var body: some View { VideoPlayer(player: player).onDisappear { player.pause() } }
}

// MARK: The web

struct WebDoc: View {
    @Environment(Library.self) private var library
    var item: Item
    @State private var page: WebPage?
    var body: some View {
        VStack(spacing: 0) {
            if let page {
                HStack(spacing: 4) {
                    IconButton("chevronLeft", "Back", size: 28) { page.view.goBack() }.disabled(!page.canGoBack).opacity(page.canGoBack ? 1 : 0.4)
                    IconButton("redo", "Reload", size: 28) { page.failed ? page.go(item.ref) : { _ = page.view.reload() }() }
                    Text(page.url?.host() ?? "").font(.geist(13)).lineLimit(1)
                    Spacer()
                    if page.loading { ProgressView().controlSize(.mini).padding(.trailing, 8) }
                }.padding(.horizontal, 6).frame(height: 34).hairline(.bottom)
                if page.failed { Empty("cloud", "This page didn’t load.") { page.go(item.ref) } } else { WebSurface(page: page) }
            }
        }
        .task(id: item.id) {
            guard page == nil else { return }
            if URL(string: item.ref)?.host() == library.domain { await WebCookies.share() }
            let made = WebPage(domain: library.domain); made.item = item; made.go(item.ref); page = made
        }
    }
}

import QuickLookThumbnailing
private struct QLThumbnail {
    var url: URL
    init(_ url: URL) { self.url = url }
    func image() async -> NSImage? {
        let ask = QLThumbnailGenerator.Request(fileAt: url, size: .init(width: 440, height: 600), scale: 1, representationTypes: .thumbnail)
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: ask).nsImage
    }
}
