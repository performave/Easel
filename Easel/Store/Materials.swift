import Foundation
import Observation

/// Finds what an assignment needs across a course: its own links, its module, the pages and
/// files named after it, and what those pages link to.
@MainActor @Observable
final class Materials {
    struct Group: Identifiable, Hashable { var name: String; var items: [Item]; var id: String { name } }
    private(set) var groups: [Group] = []
    private(set) var loading = false

    private static var made: [String: Materials] = [:]
    static func of(_ w: Workspace) -> Materials {
        if let known = made[w.id] { return known }
        let new = Materials(); made[w.id] = new; return new
    }
    static func forget() { made = [:] }

    func gather(_ w: Workspace, _ library: Library, again: Bool = false) async {
        guard let course = w.course, let id = w.assignment, !loading, groups.isEmpty || again else { return }
        loading = true
        defer { loading = false }
        let context = w.context, domain = library.domain
        let assignment = library.query(API.assignment(course, id)), modules = library.query(API.modules(course)), pages = library.query(API.pages(context)), front = library.query(API.frontPage(context)), about = library.query(API.course(course))
        async let a: Void = assignment.load(), b: Void = modules.load(maxAge: 900), c: Void = pages.load(maxAge: 900), d: Void = front.load(maxAge: 900), e: Void = about.load(maxAge: 900)
        _ = await (a, b, c, d, e)

        var seen: Set<String> = ["assignment|\(context)|\(id)"], out: [Group] = []
        func add(_ name: String, _ items: [Item]) {
            let fresh = items.filter { seen.insert($0.id).inserted }
            guard !fresh.isEmpty else { return }
            if let i = out.firstIndex(where: { $0.name == name }) { out[i].items += fresh } else { out.append(Group(name: name, items: fresh)) }
        }
        func links(_ html: String?) -> [Item] {
            CanvasLink.links(in: html ?? "").compactMap { CanvasLink.item($0.href, title: $0.text, domain: domain) }.filter { $0.kind != .section && !($0.kind == .web && $0.title.isEmpty) }
        }

        let title = assignment.value?.title ?? w.title
        add("In the assignment", links(assignment.value?.description))
        groups = out

        let keys = Self.keys(title), words = Self.words(title)
        func named(_ t: String?) -> Bool { !keys.isDisjoint(with: Self.keys(t ?? "")) }
        func helps(_ t: String?) -> Bool {
            let w = Self.words(t ?? "")
            return !w.isDisjoint(with: words) && !w.isDisjoint(with: Self.helpful) && Self.keys(t ?? "").isEmpty
        }

        // The stretch of its module around the assignment, between subheadings.
        for module in modules.value ?? [] {
            let items = module.items ?? []
            if let at = items.firstIndex(where: { ($0.type == "Assignment" || $0.type == "Quiz" || $0.type == "Discussion") && ($0.contentId == id || ($0.contentId != nil && $0.contentId == (assignment.value?.quizId ?? assignment.value?.discussionTopic?.id))) }) {
                let from = items[..<at].lastIndex { $0.type == "SubHeader" }.map { $0 + 1 } ?? 0
                let to = items[(at + 1)...].firstIndex { $0.type == "SubHeader" } ?? items.count
                let near = items[from..<to]
                if near.count <= 14 || named(module.name) { add(module.name ?? "Module", near.compactMap { Self.item($0, context, domain) }.filter { $0.kind != .assignment && $0.kind != .quiz }) }
            } else if named(module.name) {
                add(module.name ?? "Module", items.compactMap { Self.item($0, context, domain) }.filter { $0.kind != .assignment })
            }
        }

        // Pages, files and links named after it, wherever they sit.
        let everything = (modules.value ?? []).flatMap { ($0.items ?? []).compactMap { Self.item($0, context, domain) } }
            + (pages.value ?? []).map { .page($0.url ?? "", $0.title ?? "Page", in: context) }
            + links(front.value?.body) + links(about.value?.syllabusBody)
        var once: Set<String> = []
        let distinct = everything.filter { once.insert($0.id).inserted }
        let match = distinct.filter { named($0.title) && $0.kind != .assignment }, guides = distinct.filter { helps($0.title) && $0.kind != .assignment }

        // A page is usually a list of links to the real thing, so its files come along.
        for page in match.filter({ $0.kind == .page }).prefix(4) {
            let body = library.query(API.page(context, page.ref)); await body.load(maxAge: 900)
            let inside = links(body.value?.body).filter { $0.kind != .assignment }
            add(page.title, inside.isEmpty || (body.value?.body?.plain.count ?? 0) > 600 ? [page] + inside : inside)
        }
        add(keys.sorted().first.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Related", match.filter { $0.kind != .page })
        groups = out

        for page in guides.filter({ $0.kind == .page }).prefix(4) {
            let body = library.query(API.page(context, page.ref)); await body.load(maxAge: 900)
            let inside = links(body.value?.body).filter { $0.kind == .file || $0.kind == .page }
            add(page.title, inside.isEmpty || (body.value?.body?.plain.count ?? 0) > 600 ? [page] + inside.prefix(12) : Array(inside.prefix(12)))
        }
        add("May help", Array(guides.filter { $0.kind != .page }.prefix(8)))
        groups = out
    }

    static func item(_ m: ModuleItem, _ context: String, _ domain: String) -> Item? {
        let title = m.title ?? "Untitled"
        switch m.type {
        case "File": return m.contentId.map { .file($0, title, in: context) }
        case "Page": return m.pageUrl.map { .page($0, title, in: context) }
        case "Assignment": return m.contentId.map { .init(kind: .assignment, context: context, ref: String($0), title: title) }
        case "Discussion": return m.contentId.map { .init(kind: .topic, context: context, ref: String($0), title: title) }
        case "Quiz": return m.contentId.map { .init(kind: .quiz, context: context, ref: String($0), title: title) }
        case "ExternalUrl": return m.externalUrl.map { .web($0, title) }
        case "ExternalTool": return m.htmlUrl.map { .web($0, title) }
        default: return nil
        }
    }

    private static let helpful: Set<String> = ["guide", "guides", "guideline", "guidelines", "rubric", "template", "instructions", "resource", "resources", "tips", "example", "examples", "sample", "samples", "format", "mistakes", "how", "help", "writing", "reference", "references", "checklist", "handbook", "manual"]
    private static let dull: Set<String> = ["the", "a", "an", "of", "and", "for", "to", "in", "on", "with", "your", "from", "by", "at", "is", "final", "draft", "part", "due", "submission", "submit", "assignment", "pdf", "docx", "course", "class", "week", "no", "new"]
    private static let alias = ["ps": "problem set", "pset": "problem set", "p-set": "problem set", "hw": "homework", "ch": "chapter", "chap": "chapter", "lec": "lecture", "proj": "project", "mt": "midterm", "wk": "week", "expt": "experiment"]

    /// "Lab 4: Aspirin" and "lab4 handout.pdf" both give "lab 4".
    static func keys(_ title: String) -> Set<String> {
        let kinds = "prelab|pre-lab|lab|problem set|p-set|pset|ps|homework|hw|quiz|exam|midterm|mt|test|project|proj|chapter|chap|ch|unit|week|wk|lecture|lec|module|essay|paper|analysis|engage|activity|discussion|reading|worksheet|experiment|expt|case|response|assignment|recitation|section|topic"
        guard let finder = try? NSRegularExpression(pattern: "(?<![a-z])(\(kinds))s?[\\s_#.-]*(\\d{1,3})(?!\\d)", options: .caseInsensitive) else { return [] }
        let text = title.replacingOccurrences(of: "_", with: " ") as NSString
        return Set(finder.matches(in: text as String, range: NSRange(location: 0, length: text.length)).map { m in
            let kind = text.substring(with: m.range(at: 1)).lowercased().replacingOccurrences(of: "pre-lab", with: "prelab").replacingOccurrences(of: "prelab", with: "lab")
            return "\(alias[kind] ?? kind) \(Int(text.substring(with: m.range(at: 2))) ?? 0)"
        })
    }
    static func words(_ title: String) -> Set<String> {
        Set(title.lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count > 2 || $0 == "ir" }.map { $0.count > 4 && $0.hasSuffix("s") && !$0.hasSuffix("ss") && !helpful.contains($0) ? String($0.dropLast()) : $0 }).subtracting(dull)
    }
}
