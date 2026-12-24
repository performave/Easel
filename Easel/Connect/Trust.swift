import SwiftUI
import Observation

/// What an AI app may do, in the pieces people decide about.
enum Ability: String, Codable, CaseIterable, Identifiable {
    case coursework, grades, discussions, inbox, plan, post, message
    /// Saved under its first name, so choices made before 0.3 still hold.
    case submit = "handin"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .coursework: "Courses, assignments and files"
        case .grades: "Grades and feedback"
        case .discussions: "Discussions"
        case .inbox: "Messages and people"
        case .plan: "Check things off and add to-dos"
        case .post: "Post in discussions"
        case .message: "Send messages and comments"
        case .submit: "Submit work"
        }
    }
    var changes: Bool { switch self { case .plan, .post, .message, .submit: true; default: false } }
}

enum Trust: String, Codable { case off, ask, allow }

enum Preset: String, CaseIterable {
    case look, ask, trusted
    var title: String { switch self { case .look: "Read only"; case .ask: "Ask first"; case .trusted: "Trusted" } }
    var trust: [Ability: Trust] { Dictionary(uniqueKeysWithValues: Ability.allCases.map { ($0, !$0.changes ? .allow : self == .look ? .off : self == .ask ? .ask : .allow) }) }
}

/// One AI app the person has let in. The key is what tells apps apart; what an app calls itself proves nothing.
struct Connection: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var key: String
    /// Whose Canvas this is for, so signing in as someone else doesn't hand theirs over.
    var account: String
    var trust: [String: Trust]
    var made = Date.now
    var used: Date?
    subscript(_ a: Ability) -> Trust { get { trust[a.rawValue] ?? .off } set { trust[a.rawValue] = newValue } }
    var preset: Preset? { Preset.allCases.first { p in p.trust.allSatisfy { self[$0.key] == $0.value } } }
}

@MainActor @Observable
final class Connections {
    static let shared = Connections()
    private(set) var all: [Connection]
    /// What each app did since Easel opened, newest first.
    private(set) var recent: [UUID: [Event]] = [:]
    struct Event: Identifiable { var id = UUID(); var at = Date.now; var text: String }
    /// Reading allowed with "Ask me", until when.
    @ObservationIgnored private var passes: [String: Date] = [:]
    private static var place: URL { URL.applicationSupportDirectory.appending(path: Demo.folder).appending(path: "ai-apps.json") }

    init() { all = (try? Data(contentsOf: Self.place)).flatMap { try? JSONDecoder().decode([Connection].self, from: $0) } ?? [] }

    func add(_ name: String, account: String) -> Connection {
        var bytes = [UInt8](repeating: 0, count: 24); _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let key = Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        var title = name, n = 2
        while all.contains(where: { $0.name == title && $0.account == account }) { title = "\(name) \(n)"; n += 1 }
        let made = Connection(name: title, key: key, account: account, trust: Dictionary(uniqueKeysWithValues: Preset.ask.trust.map { ($0.key.rawValue, $0.value) }))
        all.append(made); save(); MCPServer.shared.sync()
        return made
    }
    func change(_ id: UUID, _ work: (inout Connection) -> Void) {
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        let before = all[i].trust
        work(&all[i]); save()
        if all[i].trust != before { passes = passes.filter { !$0.key.hasPrefix(id.uuidString) }; MCPServer.shared.toolsChanged(id) }
    }
    func remove(_ id: UUID) { all.removeAll { $0.id == id }; recent[id] = nil; save(); MCPServer.shared.drop(id); MCPServer.shared.sync() }
    func find(key: String) -> Connection? { key.count > 20 ? all.first { $0.key == key } : nil }

    func note(_ id: UUID, _ text: String) {
        recent[id] = Array(([Event(text: text)] + (recent[id] ?? []).filter { $0.text != text }).prefix(30))
        if let i = all.firstIndex(where: { $0.id == id }) { all[i].used = .now; save() }
    }
    func hasPass(_ id: UUID, _ a: Ability) -> Bool { (passes[id.uuidString + a.rawValue] ?? .distantPast) > .now }
    func givePass(_ id: UUID, _ a: Ability) { passes[id.uuidString + a.rawValue] = .now.addingTimeInterval(3600) }

    private func save() {
        guard let data = try? JSONEncoder().encode(all) else { return }
        try? FileManager.default.createDirectory(at: Self.place.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Only this person can read the keys, from the moment the file exists.
        let next = Self.place.appendingPathExtension("new")
        try? FileManager.default.removeItem(at: next)
        guard FileManager.default.createFile(atPath: next.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return }
        _ = try? FileManager.default.replaceItemAt(Self.place, withItemAt: next)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.place.path)
    }
}

/// Something an app wants to do that the person said to ask about.
struct Ask: Identifiable {
    var id = UUID()
    var app: String
    /// "submit work"
    var wants: String
    var facts: [(String, String)] = []
    var text: String?
    var files: [URL] = []
    var notes: [String] = []
    var confirm: String
}

@MainActor @Observable
final class Approvals {
    static let shared = Approvals()
    enum Answer { case yes, no, nobody }
    private(set) var waiting: [Ask] = []
    @ObservationIgnored private var replies: [UUID: CheckedContinuation<Answer, Never>] = [:]
    @ObservationIgnored private var panel: NSPanel?

    func ask(_ a: Ask) async -> Answer {
        let late = Task { try? await Task.sleep(for: .seconds(300)); if !Task.isCancelled { answer(a.id, .nobody) } }
        defer { late.cancel() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { c in
                if Task.isCancelled { c.resume(returning: .nobody); return }
                replies[a.id] = c; waiting.append(a); show()
            }
        } onCancel: { Task { @MainActor in self.answer(a.id, .nobody) } }
    }
    func answer(_ id: UUID, _ with: Answer) {
        waiting.removeAll { $0.id == id }
        replies.removeValue(forKey: id)?.resume(returning: with)
        if waiting.isEmpty { panel?.orderOut(nil); panel = nil }
    }
    /// Floats over whatever is in front without taking the keyboard, since the person is likely in the AI app.
    private func show() {
        guard panel == nil else { return }
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 200), styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        p.identifier = .init("approval"); p.title = "Easel"; p.titleVisibility = .hidden; p.titlebarAppearsTransparent = true; p.isMovableByWindowBackground = true
        p.level = .floating; p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false; p.becomesKeyOnlyIfNeeded = true
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { p.standardWindowButton(b)?.isHidden = true }
        let host = NSHostingController(rootView: ApprovalCard()); host.sizingOptions = .preferredContentSize; host.safeAreaRegions = []
        p.contentViewController = host
        panel = p
        p.layoutIfNeeded()
        let size = host.view.fittingSize, area = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? .main)?.visibleFrame ?? .zero
        p.setContentSize(size); p.setFrameTopLeftPoint(NSPoint(x: area.maxX - size.width - 16, y: area.maxY - 16))
        p.orderFrontRegardless()
    }
}

struct ApprovalCard: View {
    @State private var ready = false
    private var approvals: Approvals { .shared }
    var body: some View {
        if let ask = approvals.waiting.first {
            VStack(alignment: .leading, spacing: 14) {
                Text("\(ask.app) wants to \(ask.wants)").font(.geist(16, .medium)).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
                if !ask.facts.isEmpty {
                    Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 6) {
                        ForEach(Array(ask.facts.enumerated()), id: \.offset) { _, f in GridRow { Text(f.0); Text(f.1).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) } }
                    }
                }
                ForEach(ask.files, id: \.self) { f in
                    Button { NSWorkspace.shared.open(f) } label: { HStack(spacing: 8) { Icon("page"); Text(f.lastPathComponent).foregroundStyle(Color.ink).lineLimit(1); Spacer(); if let n = (try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize { Text(n.formatted(.byteCount(style: .file))).font(.geist(13)) } }.padding(.horizontal, 10).frame(height: 36).contentShape(.rect) }
                        .buttonStyle(.plain).cardSurface().help("Open it to check")
                }
                if let t = ask.text {
                    ScrollView { Text(t).foregroundStyle(Color.ink).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(12) }
                        .frame(maxHeight: 260).fixedSize(horizontal: false, vertical: true).cardSurface()
                }
                ForEach(ask.notes, id: \.self) { Text($0).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    if approvals.waiting.count > 1 { Text("\(approvals.waiting.count - 1) more after this").font(.geist(13)) }
                    Spacer()
                    Button("Don’t allow") { approvals.answer(ask.id, .no) }.buttonStyle(QuietButton())
                    Button(ask.confirm) { approvals.answer(ask.id, .yes) }.buttonStyle(InkButton()).disabled(!ready)
                }
            }
            .font(.geist(14)).foregroundStyle(Color.second).tint(.focus)
            .padding(18).frame(width: 420).background(Color.shell)
            // It arrives unasked, so a click already on its way must not count.
            .task(id: ask.id) { ready = false; try? await Task.sleep(for: .milliseconds(700)); ready = true }
        }
    }
}
