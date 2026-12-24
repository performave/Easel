import Foundation

/// Anything that can sit beside a page or fill a window: a file, a page, a discussion, a website.
struct Item: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case assignment, section, page, file, topic, quiz, web, submission, draft, account, person, reviews, rubric }
    var kind: Kind
    /// "courses/12", "groups/3", "users/self", or empty for the open web.
    var context: String
    var ref: String
    var title: String

    var id: String { "\(kind.rawValue)|\(context)|\(ref)" }
    static func == (a: Item, b: Item) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var number: Int { Int(ref) ?? 0 }
    var course: Int? { context.hasPrefix("courses/") ? Int(context.dropFirst(8)) : nil }

    static func file(_ id: Int, _ title: String, in context: String) -> Item { .init(kind: .file, context: context, ref: String(id), title: title) }
    static func page(_ slug: String, _ title: String, in context: String) -> Item { .init(kind: .page, context: context, ref: slug.removingPercentEncoding ?? slug, title: title) }
    static func web(_ url: String, _ title: String) -> Item { .init(kind: .web, context: "", ref: url, title: title) }
    static func section(_ s: Section, in context: String) -> Item { .init(kind: .section, context: context, ref: s.rawValue, title: s.title) }

    var icon: String {
        switch kind {
        case .assignment: "checklist"
        case .section: Section(rawValue: ref)?.icon ?? "page"
        case .page: "read"
        case .topic: "speech"
        case .quiz: "quiz"
        case .web: ref.contains("youtu") || ref.contains("panopto") || ref.contains("vimeo") || ref.contains("warpwire") ? "film" : "link"
        case .submission: "share"
        case .draft: "write"
        case .account: AccountPage(rawValue: ref)?.icon ?? "settings"
        case .person, .reviews: "people"
        case .rubric: "table"
        case .file:
            switch (title as NSString).pathExtension.lowercased() {
            case "png", "jpg", "jpeg", "gif", "heic", "webp", "svg", "tiff": "photo"
            case "mp4", "mov", "m4v", "webm", "mp3", "m4a", "wav": "film"
            case "xls", "xlsx", "csv", "numbers": "table"
            case "ppt", "pptx", "key": "graph"
            case "zip", "gz", "tar": "zip"
            case "py", "java", "c", "cpp", "h", "js", "r", "ipynb", "m", "swift", "html": "code"
            case "pdf": "pdf"
            default: "page"
            }
        }
    }

    /// The width a window of this kind opens at when it is pulled out.
    var width: CGFloat {
        switch kind {
        case .assignment, .person, .reviews, .rubric: 480
        case .section: 480
        case .page, .topic, .quiz, .draft: 600
        case .submission: 520
        case .file: 640
        case .web: 720
        case .account: 640
        }
    }
}

enum Section: String, Codable, CaseIterable, Identifiable {
    case home, modules, assignments, announcements, discussions, grades, people, pages, files, syllabus, quizzes, groups, conferences
    var id: String { rawValue }
    var title: String { self == .home ? "Home" : rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    var icon: String {
        switch self {
        case .home: "home"
        case .modules: "layers"
        case .assignments: "checklist"
        case .announcements: "megaphone"
        case .discussions: "speech"
        case .grades: "barChart"
        case .people: "people"
        case .pages: "read"
        case .files: "folder"
        case .syllabus: "outline"
        case .quizzes: "quiz"
        case .groups: "people"
        case .conferences: "camera"
        }
    }
    /// Canvas calls the front page tab "home" and one or two others by older names.
    init?(tab: String) { self.init(rawValue: tab == "wiki" ? "pages" : tab == "feed" ? "home" : tab) }
}

/// Somewhere to be: an assignment, a course or a group. What is open beside it belongs to it.
struct Workspace: Codable, Hashable, Identifiable {
    var context: String
    var assignment: Int?
    var title: String
    var id: String { assignment.map { "\(context)/\($0)" } ?? context }
    static func == (a: Workspace, b: Workspace) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
    var course: Int? { context.hasPrefix("courses/") ? Int(context.dropFirst(8)) : nil }
    var isWork: Bool { assignment != nil }
}

/// What a window is showing.
enum Route: Codable, Hashable {
    case home, calendar, inbox, courses, grades
    case workspace(Workspace)
    case item(Item)
    /// Something being done inside an assignment or course, filling the window: a draft or a quiz.
    case page(Workspace, Item)
    case compose(String, String)
}

/// Turns addresses inside Canvas into things Easel can open itself.
enum CanvasLink {
    static func item(_ address: String, title: String, domain: String) -> Item? {
        let clean = address.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "&amp;", with: "&")
        guard !clean.isEmpty, !clean.hasPrefix("#"), !clean.hasPrefix("mailto:"), !clean.hasPrefix("javascript:"), !clean.hasPrefix("data:"), !clean.hasPrefix("tel:"),
              let url = URL(string: clean, relativeTo: URL(string: "\(origin(domain))/"))?.absoluteURL else { return nil }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        func web(_ fallback: String? = nil) -> Item { .web(url.absoluteString, name.isEmpty ? fallback ?? url.host() ?? "Link" : name) }
        guard url.host() == domain else { return ["http", "https"].contains(url.scheme) ? web() : nil }

        var parts = url.path().split(separator: "/").map(String.init)
        if parts.starts(with: ["api", "v1"]) { parts.removeFirst(2) }
        var context = ""
        if parts.count >= 2, ["courses", "groups", "users"].contains(parts[0]) { context = parts[0] + "/" + parts[1]; parts.removeFirst(2) }
        guard let first = parts.first else { return web() }
        let ref = parts.count > 1 ? parts[1] : nil
        switch first {
        case "files":
            if let id = ref.flatMap(Int.init) ?? URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "preview" })?.value.flatMap(Int.init) {
                return .file(id, name.isEmpty ? "File" : name, in: context)
            }
            return context.isEmpty ? web() : .section(.files, in: context)
        case "pages", "wiki":
            guard let ref else { return .section(.pages, in: context) }
            return .page(ref, name.isEmpty ? ref.replacingOccurrences(of: "-", with: " ").capitalized : name, in: context)
        case "assignments":
            guard let ref else { return .section(.assignments, in: context) }
            if ref == "syllabus" { return .section(.syllabus, in: context) }
            return Int(ref) == nil || parts.count > 2 ? web() : .init(kind: .assignment, context: context, ref: ref, title: name.isEmpty ? "Assignment" : name)
        case "discussion_topics", "announcements":
            guard let ref, Int(ref) != nil else { return ref == nil ? .section(first == "announcements" ? .announcements : .discussions, in: context) : web() }
            return .init(kind: .topic, context: context, ref: ref, title: name.isEmpty ? "Discussion" : name)
        case "quizzes":
            guard let ref else { return .section(.quizzes, in: context) }
            return Int(ref) == nil || parts.count > 2 ? web() : .init(kind: .quiz, context: context, ref: ref, title: name.isEmpty ? "Quiz" : name)
        case "grades",
             "modules" where parts.count == 1,
             "users" where parts.count == 1,
             "groups" where parts.count == 1:
            return .section(first == "users" ? .people : Section(rawValue: first) ?? .home, in: context)
        default: return web()
        }
    }

    struct Found: Hashable { var href: String; var text: String }

    /// Links and embeds in Canvas-written HTML, in reading order.
    static func links(in html: String) -> [Found] {
        let pattern = #"<a\b[^>]*?href\s*=\s*["']([^"']+)["'][^>]*>(.*?)</a>|<iframe\b[^>]*?src\s*=\s*["']([^"']+)["'][^>]*>"#
        guard let finder = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return [] }
        let text = html as NSString
        return finder.matches(in: html, range: NSRange(location: 0, length: text.length)).map { m in
            if m.range(at: 1).location != NSNotFound {
                return Found(href: text.substring(with: m.range(at: 1)), text: text.substring(with: m.range(at: 2)).plain)
            }
            let tag = text.substring(with: m.range), title = tag.range(of: #"title\s*=\s*["']([^"']+)"#, options: .regularExpression).map { String(tag[$0]).replacingOccurrences(of: #"^title\s*=\s*["']"#, with: "", options: .regularExpression) }
            return Found(href: text.substring(with: m.range(at: 3)), text: title ?? "")
        }
    }
}

extension String {
    /// Canvas HTML as one line of plain text.
    var plain: String {
        var t = replacingOccurrences(of: #"<(style|script)\b.*?</\1>"#, with: " ", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        for (code, mark) in ["&nbsp;": " ", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&rsquo;": "’", "&lsquo;": "‘", "&ldquo;": "“", "&rdquo;": "”", "&ndash;": "–", "&amp;": "&"] { t = t.replacingOccurrences(of: code, with: mark) }
        return t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var escapedHTML: String { replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;") }
}
