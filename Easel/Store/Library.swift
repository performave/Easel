import SwiftUI
import Observation

/// Everything read from Canvas, shared by every window.
@MainActor @Observable
final class Library {
    @ObservationIgnored private var queries: [String: AnyObject] = [:]
    let desk = Desk()
    /// The person's Canvas host, set at sign-in.
    var domain = ""
    static weak var shared: Library?
    /// What each window apart from the main one is showing right now.
    private(set) var standing: [ObjectIdentifier: Route] = [:]
    @ObservationIgnored private var openers: [ObjectIdentifier: Weak] = [:]
    private struct Weak { weak var opener: Opener? }
    @ObservationIgnored var origin: [String: Workspace] = [:]
    @ObservationIgnored weak var main: Opener?

    func track(_ o: Opener) { if o.kind == .single { standing[ObjectIdentifier(o)] = o.route; openers[ObjectIdentifier(o)] = Weak(opener: o) } }
    func lose(_ o: Opener) { standing[ObjectIdentifier(o)] = nil; openers[ObjectIdentifier(o)] = nil }
    func isApart(_ item: Item) -> Bool { standing.values.contains { if case .page(_, let i) = $0 { i == item } else { $0 == .item(item) } } }
    /// Brings forward the window showing this, if there is one.
    func raise(_ route: Route) -> Bool {
        guard let id = standing.first(where: { $0.value == route })?.key, let window = openers[id]?.opener?.window else { return false }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        return true
    }

    /// Where the next main window should open, when it is being opened for something.
    @ObservationIgnored var landing: Route?
    /// Windows closed since launch, newest last, each with its layout until ten more have gone.
    private(set) var closed: [Ticket] = []
    func shelve(_ t: Ticket) { closed.append(t); if closed.count > 10 { desk.forget(scope: closed.removeFirst().id.uuidString + "|") } }
    func reopen(_ opener: Opener?) { if let t = closed.popLast() { (opener ?? main)?.present?(t) } }

    /// Returns something from its own window to beside the page it came from.
    func putBack(_ item: Item, openMain: () -> Void) {
        let home = origin[item.id] ?? (item.context.isEmpty || item.context == "users/self" ? main?.workspace ?? desk.openWork.first : Workspace(context: item.context, assignment: nil, title: name(item.context)))
        if let home {
            if let main { if main.workspace != home { main.go(.workspace(home), apart: false) }; main.place(item, in: home); main.show(item) }
            else { landing = .workspace(home); desk.setColumns(home, scope: "", [item] + (desk.columns(home, scope: "") ?? []).filter { $0 != item }) }
        }
        if let window = main?.window { window.makeKeyAndOrderFront(nil) } else { openMain() }
    }

    func query<T>(_ endpoint: Endpoint<T>) -> Query<T> {
        if let known = queries[endpoint.path] as? Query<T> { return known }
        let made = Query(endpoint)
        queries[endpoint.path] = made
        return made
    }

    /// Changes at midnight, so lists sorted by day move on in a window left open.
    private(set) var today = Date.now.midnight
    @ObservationIgnored private var lastSweep = Date.now
    /// Reads again whatever has been looked at lately.
    func refreshAll() async {
        lastSweep = .now
        if today != .now.midnight { today = .now.midnight }
        let recent = queries.values.compactMap { $0 as? any Refreshable }.filter { ($0.used ?? .distantPast) > .now.addingTimeInterval(-1800) }.sorted { $0.used! > $1.used! }.prefix(24)
        await withTaskGroup(of: Void.self) { g in for q in recent { g.addTask { await q.refresh() } } }
    }
    func woke() async { await WebCookies.share(); if !domain.isEmpty, Date.now.timeIntervalSince(lastSweep) > 180 { await refreshAll() } }

    func reset() { queries = [:]; DiskCache.clear(); FileStore.shared.forget() }

    func start(domain: String) async {
        self.domain = domain
        async let a: Void = query(API.me).load()
        async let b: Void = query(API.courses).load()
        async let c: Void = query(API.colors).load()
        async let d: Void = query(API.unread).load()
        async let e: Void = query(API.groups).load()
        _ = await (a, b, c, d, e)
        if let me = query(API.me).value { desk.open(domain: domain, user: me.id) }
        await query(API.pastCourses).load(maxAge: 3600)
        // Work submitted before today has no reason to stay among what was opened lately.
        for w in desk.openWork { if let c = w.course, let n = w.assignment, let s = query(API.assignment(c, n)).value?.submission, let when = s.submittedAt, when < .now.midnight { desk.closeWork(w) } }
    }

    // MARK: Courses

    var active: [Course] {
        (query(API.courses).value ?? []).filter { $0.name != nil && $0.concluded != true }
            .sorted { ($0.isFavorite == true ? 0 : 1, $0.name ?? "") < ($1.isFavorite == true ? 0 : 1, $1.name ?? "") }
    }
    /// The courses Canvas would put on the dashboard: starred ones, or all when none are.
    var pinned: [Course] {
        let stars = active.filter { $0.isFavorite == true }
        return stars.isEmpty ? active : stars
    }
    var past: [Course] {
        let now = Set(active.map(\.id))
        let ended = (query(API.courses).value ?? []).filter { $0.concluded == true }
        return (ended + (query(API.pastCourses).value ?? [])).filter { $0.name != nil && !now.contains($0.id) }.reduce(into: []) { list, c in if !list.contains(where: { $0.id == c.id }) { list.append(c) } }
    }
    func course(_ id: Int?) -> Course? { id.flatMap { id in active.first { $0.id == id } ?? past.first { $0.id == id } ?? query(API.course(id)).value } }

    func name(_ context: String) -> String {
        if let id = Self.id(context, "courses") { return course(id).map(shortName) ?? "Course" }
        if let id = Self.id(context, "groups") { return query(API.groups).value?.first { $0.id == id }?.name ?? "Group" }
        return "You"
    }

    /// Canvas course names carry codes and terms nobody says out loud.
    func shortName(_ course: Course) -> String {
        let full = course.name ?? course.courseCode ?? "Course"
        if course.originalName != nil { return full } // the person's own nickname
        var t = full.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]\s*$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"[\s:,-]*\b(Fall|Spring|Summer|Winter)\s*(Term\s*)?'?\d{2,4}\b[\s:,-]*"#, with: " ", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: #"\.\d{2,3}[A-Z]?(\.[A-Za-z0-9]+)*\b"#, with: "", options: .regularExpression)
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " :,-."))
        return t.isEmpty ? full : t
    }

    func color(_ context: String) -> Color { nsColor(context).map { Color(nsColor: $0) } ?? .focus }
    private func nsColor(_ context: String) -> NSColor? {
        let key = context.replacingOccurrences(of: "courses/", with: "course_").replacingOccurrences(of: "groups/", with: "group_")
        if let css = query(API.colors).value?.customColors?[key], let c = NSColor(css: css) { return c }
        let spread: [UInt32] = [0x5aa7e8, 0x7fca5e, 0xff9f45, 0xff6a8c, 0xa98be6, 0x3fc1b0, 0xe2b93b, 0xe5734f]
        return NSColor(hex: spread[(Int(key.filter(\.isNumber)) ?? 0) % spread.count])
    }

    /// A course carries a mark drawn from its subject, unless the person picked one.
    func markName(_ context: String) -> String {
        if let own = desk.marks[context] { return own }
        guard let id = Self.id(context, "courses") else { return context.hasPrefix("groups/") ? "people" : "checklist" }
        let c = course(id), t = "\(c?.name ?? "") \(c?.courseCode ?? "")".lowercased()
        let hints: [(String, String)] = [
            ("lab", "flask"), ("organic", "benzene"), ("orgo", "benzene"), ("chem", "beaker"), ("genet", "dna"), ("bio", "leaf"), ("neuro", "brain"), ("psych", "brain"), ("physics", "newtonsCradle"), ("astro", "planet"),
            ("calculus", "integral"), ("algebra", "matrix"), ("stat", "barChart"), ("probab", "dice"), ("math", "pi"), ("data", "database"), ("compsci", "braces"), ("computer", "braces"), ("programming", "terminal"), ("software", "terminal"), ("electr", "chip"), ("ece", "chip"), ("engineer", "wrench"), ("robot", "robot"),
            ("documentary", "film"), ("film", "film"), ("video", "film"), ("cinema", "film"), ("photo", "camera"), ("music", "music"), ("theater", "theater"), ("dance", "music"), ("art", "palette"), ("design", "palette"), ("market", "megaphone"), ("journalis", "quill"), ("writing", "quill"), ("english", "quill"), ("literature", "read"),
            ("econ", "pieChart"), ("financ", "money"), ("account", "calculator"), ("business", "briefcase"), ("law", "gavel"), ("politic", "museum"), ("public policy", "museum"), ("history", "scroll"), ("philos", "scales"), ("ethic", "scales"), ("religio", "museum"), ("sociol", "people"), ("anthro", "people"), ("global", "map"), ("geo", "map"), ("environment", "sun"),
            ("spanish", "translate"), ("french", "translate"), ("german", "translate"), ("chinese", "translate"), ("japanese", "translate"), ("korean", "translate"), ("medic", "stethoscope"), ("health", "pulse"), ("anatomy", "bone"), ("nursing", "stethoscope"), ("sport", "ball"), ("research", "microscope"),
        ]
        return hints.first { t.contains($0.0) }?.1 ?? "notebook"
    }

    static func id(_ context: String, _ kind: String) -> Int? { context.hasPrefix(kind + "/") ? Int(context.dropFirst(kind.count + 1)) : nil }

    // MARK: Things just done

    /// A line at the foot of the window about what just happened, with a way back when there is one.
    struct Done: Equatable { var id = UUID(); var text: String; var action = "Undo"; var act: (@MainActor () -> Void)?; static func == (a: Done, b: Done) -> Bool { a.id == b.id } }
    private(set) var done: Done?
    func say(_ text: String, action: String = "Undo", _ act: (@MainActor () -> Void)? = nil) {
        let new = Done(text: text, action: action, act: act)
        done = new
        Task { try? await Task.sleep(for: .seconds(act == nil ? 4 : 9)); if done == new { done = nil } }
    }
    func unsay() { done = nil }

    // MARK: Changes

    /// Runs a change, then says what went wrong if it did not work.
    var problem: String?
    @discardableResult
    func change(_ work: () async throws -> Void) async -> Bool {
        do { try await work(); return true }
        catch is CancellationError { return false }
        catch { problem = CanvasError(error).localizedDescription; return false }
    }

    func setStar(_ course: Course, _ on: Bool) async {
        await change { try await CanvasClient.shared.send(on ? "POST" : "DELETE", "/api/v1/users/self/favorites/courses/\(course.id)") }
        await query(API.courses).refresh()
    }
    func setNickname(_ course: Course, _ name: String) async {
        let name = name.trimmingCharacters(in: .whitespaces)
        await change { try await CanvasClient.shared.send(name.isEmpty ? "DELETE" : "PUT", "/api/v1/users/self/course_nicknames/\(course.id)", name.isEmpty ? [] : [("nickname", name)]) }
        await query(API.courses).refresh()
    }
    func setColor(_ context: String, _ color: NSColor) async {
        let key = context.replacingOccurrences(of: "courses/", with: "course_").replacingOccurrences(of: "groups/", with: "group_"), css = color.css
        query(API.colors).patch { $0.customColors = ($0.customColors ?? [:]).merging([key: css]) { $1 } }
        await change { try await CanvasClient.shared.send("PUT", "/api/v1/users/self/colors/\(key)", [("hexcode", String(css.dropFirst()))]) }
    }
}

/// A course or group's mark in its own color.
struct ContextMark: View {
    @Environment(Library.self) private var library
    var context: String
    var size: CGFloat = 18
    var body: some View { Icon(library.markName(context), size: size, tint: library.color(context), strength: 0.95).foregroundStyle(Color.ink) }
}

/// Shows what a query holds, a quiet spinner before it arrives, and what went wrong if it never does.
struct Loaded<T, Content: View>: View {
    var query: Query<T>
    @ViewBuilder var content: (T) -> Content
    init(_ query: Query<T>, @ViewBuilder content: @escaping (T) -> Content) { self.query = query; self.content = content }
    var body: some View {
        Group {
            if let value = query.value { content(value) }
            else if let error = query.error, !query.loading { Empty(error == .refused ? "lock" : "cloud", error.localizedDescription) { Task { await query.refresh() } } }
            else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity).padding(40) }
        }
        .task(id: query.endpoint.path) { await query.load() }
    }
}
