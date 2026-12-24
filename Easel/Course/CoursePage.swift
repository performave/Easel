import SwiftUI

/// A course or group: its sections, each listing things that open beside it.
struct CoursePage: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var workspace: Workspace
    var narrow: Bool
    private var context: String { workspace.context }

    var body: some View {
        let course = workspace.course.flatMap { library.query(API.course($0)).value } ?? library.course(workspace.course)
        let tabs = sections(course), current = opener.section(context) ?? opening(course, tabs)
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                PageTitle(title: library.name(context), detail: about(course)) {
                    if current != .grades, let e = course?.enrollments?.first, let score = e.computedCurrentScore, course?.hideFinalGrades != true {
                        Button { opener.setSection(context, .grades) } label: {
                            VStack(alignment: .trailing, spacing: 1) {
                                Text("\(score.points)%" + (e.computedCurrentGrade.map { "  " + $0 } ?? "")).font(.geist(18, .semibold)).foregroundStyle(Color.ink)
                                if let tally { Text(tally).font(.geist(13)) }
                            }.padding(.horizontal, 8).padding(.vertical, 4).rowHover()
                        }.buttonStyle(.plain).help("See your grades").padding(.trailing, -8)
                    }
                }
                let near = Self.near(tabs, current), rest = tabs.filter { !near.contains($0) }
                FlowRow(spacing: 2) {
                    ForEach(near) { s in
                        Button { opener.setSection(context, s) } label: {
                            Text(s.title).font(.geist(14, s == current ? .medium : .regular)).foregroundStyle(s == current ? Color.ink : Color.second).padding(.horizontal, 11).frame(height: 32).rowHover(s == current, radius: 7)
                        }.buttonStyle(.plain).accessibilityAddTraits(s == current ? .isSelected : [])
                    }
                    if !rest.isEmpty || !tools.isEmpty {
                        Menu {
                            ForEach(rest) { s in Button(s.title) { opener.setSection(context, s) } }
                            if !rest.isEmpty, !tools.isEmpty { Divider() }
                            ForEach(tools) { t in Button(t.label ?? "Tool") { opener.open(tool(t), apart: nil) } }
                        } label: { HStack(spacing: 4) { Text("More"); Icon("chevronDown", size: 12) }.foregroundStyle(Color.second).padding(.horizontal, 11).frame(height: 32).contentShape(.rect) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    }
                }.padding(.leading, -11)
            }
            .padding(EdgeInsets(top: 28, leading: narrow ? 24 : 32, bottom: 12, trailing: narrow ? 24 : 32))
            .frame(maxWidth: Self.width).frame(maxWidth: .infinity).hairline(.bottom)
            SectionView(section: current, context: context).id(current).padding(.horizontal, narrow ? 6 : 14).frame(maxWidth: Self.width).frame(maxWidth: .infinity)
        }
        .onChange(of: tabs, initial: true) { opener.tabs = tabs; if opener.section(context) == nil, !tabs.isEmpty, tabs.contains(current) { opener.setSection(context, current) } }
        .task { if let id = workspace.course { await library.query(API.course(id)).load(maxAge: 600) } }
        .task { await library.query(API.tabs(context)).load(maxAge: 3600) }
        .task { if let id = workspace.course { await library.query(API.assignmentGroups(id)).load(maxAge: 600) } }
    }
    static let width: CGFloat = 824

    /// "CHEM 110L, Fall 2026, Dr. Okafor"
    private func about(_ course: Course?) -> String {
        guard let course else { return "" }
        let code = course.courseCode.flatMap { c in library.name(context).localizedCaseInsensitiveContains(c) || (course.name ?? "").count < c.count ? nil : c }
        return [code, course.term?.name.flatMap { $0 == "Default Term" ? nil : $0 }, course.teachers.flatMap { $0.isEmpty ? nil : $0.prefix(3).map(\.label).formatted() + ($0.count > 3 ? " and \($0.count - 3) more" : "") }].compactMap { $0 }.joined(separator: ", ")
    }
    /// "8 of 11 graded"
    private var tally: String? {
        guard let id = workspace.course, let groups = library.query(API.assignmentGroups(id)).value else { return nil }
        let all = groups.flatMap { $0.assignments ?? [] }.filter { $0.published != false && $0.gradingType != "not_graded" && ($0.pointsPossible ?? 0) > 0 }
        return all.isEmpty ? nil : "\(all.filter { $0.submission?.grade != nil || $0.submission?.excused == true }.count) of \(all.count) graded"
    }

    /// The sections used most stay in view, always in the same places; the one in use joins them.
    private static func near(_ tabs: [Section], _ current: Section) -> [Section] {
        if tabs.count <= 7 { return tabs }
        let wanted: [Section] = [.home, .modules, .assignments, .grades, .discussions, .files, .announcements, .pages, .syllabus]
        let first = Array(wanted.filter(tabs.contains).prefix(4))
        return first.contains(current) || !tabs.contains(current) ? first : first + [current]
    }

    private var tools: [CourseTab] { (library.query(API.tabs(context)).value ?? []).filter { $0.hidden != true && Section(tab: $0.id) == nil && $0.id != "settings" } }
    private func tool(_ t: CourseTab) -> Item {
        let path = t.fullUrl ?? t.htmlUrl ?? "/\(context)"
        return .web(path.hasPrefix("http") ? path : "\(origin(library.domain))\(path)", t.label ?? "Tool")
    }
    private func sections(_ course: Course?) -> [Section] {
        guard let tabs = library.query(API.tabs(context)).value else { return library.query(API.tabs(context)).error == nil ? [] : [.home, .assignments, .modules, .files] }
        var out = tabs.filter { $0.hidden != true }.compactMap { Section(tab: $0.id) }
        // Canvas keeps groups under People, and hides Assignments in many courses even though it answers for them.
        if workspace.course != nil, let i = out.firstIndex(of: .people), !out.contains(.groups) { out.insert(.groups, at: i + 1) }
        if workspace.course != nil { for s in [Section.assignments, .grades] where !out.contains(s) { out.append(s) } }
        return out.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
    private func opening(_ course: Course?, _ tabs: [Section]) -> Section {
        let wanted: Section = switch course?.defaultView { case "modules": .modules; case "assignments": .assignments; case "syllabus": .syllabus; case "wiki", "feed": .home; default: tabs.contains(.modules) ? .modules : tabs.contains(.assignments) ? .assignments : .home }
        return tabs.contains(wanted) || tabs.isEmpty ? wanted : tabs.first ?? .home
    }
}

struct SectionView: View {
    var section: Section
    var context: String
    private var course: Int { Library.id(context, "courses") ?? 0 }
    var body: some View {
        switch section {
        case .home: FrontPage(context: context)
        case .modules: ModuleList(course: course)
        case .assignments: AssignmentList(course: course)
        case .announcements: TopicList(context: context, announcements: true)
        case .discussions: TopicList(context: context, announcements: false)
        case .grades: GradeSheet(course: course)
        case .people: PeopleList(context: context)
        case .pages: PageList(context: context)
        case .files: FileBrowser(context: context)
        case .syllabus: Syllabus(course: course)
        case .quizzes: QuizList(course: course)
        case .groups: GroupList(course: course)
        case .conferences: ConferenceList(context: context)
        }
    }
}

/// One line in any section list.
struct ListRow<Trailing: View>: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var icon: String, title: String
    var detail: String?
    var strong = false
    var indent = 0
    var item: Item?
    var action: (() -> Void)?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        let open = item.map { i in opener.workspace.map { opener.columns($0).contains(i) } ?? false } ?? false
        Button { if let action { action() } else if let item { opener.open(item) } } label: {
            HStack(spacing: 11) {
                Icon(icon, size: 18).foregroundStyle(Color.ink)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.geist(14, .medium)).foregroundStyle(Color.ink).lineLimit(2).multilineTextAlignment(.leading)
                    if let detail, !detail.isEmpty { Text(detail).font(.geist(13)).lineLimit(1) }
                }
                if strong { Circle().fill(Color.focus).frame(width: 7, height: 7).accessibilityLabel("Unread") }
                Spacer(minLength: 6)
                trailing
            }
            .padding(.leading, 12 + CGFloat(indent) * 16).padding(.trailing, item == nil ? 12 : 44).padding(.vertical, 8)
            .frame(minHeight: 46).rowHover(open && opener.current == item?.id)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) { if let item { ApartButton { opener.open(item, apart: true) }.padding(.trailing, 8) } }
        .modifier(MaybeMenu(item: item))
    }
    private struct MaybeMenu: ViewModifier {
        @Environment(Opener.self) private var opener
        var item: Item?
        func body(content: Content) -> some View { if let item { content.openMenu(item, opener) } else { content } }
    }
}
extension ListRow where Trailing == EmptyView {
    init(icon: String, title: String, detail: String? = nil, strong: Bool = false, indent: Int = 0, item: Item? = nil, action: (() -> Void)? = nil) {
        self.init(icon: icon, title: title, detail: detail, strong: strong, indent: indent, item: item, action: action, trailing: { EmptyView() })
    }
}

/// Two lines at the end of a row: the one that matters, and the one that explains it.
struct Ending: View {
    var top: String, under = ""
    var tone = Color.ink
    var body: some View { VStack(alignment: .trailing, spacing: 1) { Text(top).font(.geist(14, .medium)).foregroundStyle(tone); if !under.isEmpty { Text(under).font(.geist(13)) } }.lineLimit(1).fixedSize() }
}

struct SectionList<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { ScrollView { LazyVStack(alignment: .leading, spacing: 1) { content }.padding(8).padding(.top, 6).padding(.bottom, 40) } }
}
struct Heading: View {
    var text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(.geist(13, .medium)).padding(EdgeInsets(top: 14, leading: 10, bottom: 4, trailing: 10)).accessibilityAddTraits(.isHeader) }
}

// MARK: Home, syllabus, pages

private struct FrontPage: View {
    @Environment(Library.self) private var library
    var context: String
    var body: some View {
        let page = library.query(API.frontPage(context))
        Group {
            if let p = page.value { HTMLView(html: p.body ?? "", source: p.url.map { .page($0, p.title ?? "Home", in: context) }, padding: 18) }
            else if page.error != nil { TopicList(context: context, announcements: true) }
            else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }.task { await page.load(maxAge: 300) }
    }
}

private struct Syllabus: View {
    @Environment(Library.self) private var library
    var course: Int
    var body: some View {
        Loaded(library.query(API.course(course))) { c in
            let dated = (library.query(API.assignmentGroups(course)).value ?? []).flatMap { $0.assignments ?? [] }.filter { $0.dueAt != nil }.sorted { $0.dueAt! < $1.dueAt! }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let body = c.syllabusBody, !body.isEmpty { HTMLView(html: body, source: .section(.syllabus, in: "courses/\(course)"), fits: true).padding(18) } else if dated.isEmpty { Empty("outline", "No syllabus") }
                    if !dated.isEmpty { VStack(alignment: .leading, spacing: 1) { Heading("Dates"); ForEach(dated) { a in AssignmentRow(assignment: a, course: course) } }.padding(8) }
                }
            }
        }.task { await library.query(API.assignmentGroups(course)).load(maxAge: 600) }
    }
}

private struct PageList: View {
    @Environment(Library.self) private var library
    var context: String
    @State private var find = ""
    var body: some View {
        Loaded(library.query(API.pages(context))) { pages in
            let shown = pages.filter { find.isEmpty || ($0.title ?? "").localizedCaseInsensitiveContains(find) }
            SectionList {
                if pages.count > 12 { Field(prompt: "Find a page", text: $find, icon: "search").padding(6) }
                ForEach(shown) { p in ListRow(icon: "read", title: p.title ?? "Untitled", detail: p.updatedAt.map { "Edited \($0.ago)" }, item: .page(p.url ?? "", p.title ?? "Page", in: context)) }
                if shown.isEmpty { Empty("read", "No pages") }
            }
        }
    }
}

// MARK: Modules

private struct ModuleList: View {
    @Environment(Library.self) private var library
    var course: Int
    @State private var find = ""
    var body: some View {
        Loaded(library.query(API.modules(course))) { modules in
            let opened = library.desk.openModules(course) ?? Self.first(modules), looking = !find.isEmpty
            SectionList {
                if modules.isEmpty { Empty("layers", "No modules") }
                if modules.count > 5 {
                    HStack(spacing: 6) {
                        Field(prompt: "Find in modules", text: $find, icon: "search")
                        Button(opened.isEmpty ? "Open all" : "Close all") { withAnimation(.snappy(duration: 0.2)) { library.desk.setOpenModules(course, opened.isEmpty ? Set(modules.map(\.id)) : []) } }.buttonStyle(QuietButton())
                    }.padding(6)
                }
                ForEach(modules) { m in
                    let hits = (m.items ?? []).filter { ($0.title ?? "").localizedCaseInsensitiveContains(find) }, named = (m.name ?? "").localizedCaseInsensitiveContains(find)
                    let open = looking || opened.contains(m.id)
                    if !looking || named || !hits.isEmpty {
                        VStack(spacing: 0) {
                            Button { withAnimation(.snappy(duration: 0.2)) { library.desk.setOpenModules(course, opened.symmetricDifference([m.id])) } } label: {
                                HStack(spacing: 8) {
                                    Icon("chevronRight", size: 13).rotationEffect(.degrees(open ? 90 : 0))
                                    Text(m.name ?? "Module").font(.geist(14, .medium)).foregroundStyle(Color.ink).multilineTextAlignment(.leading)
                                    Spacer()
                                    if m.state == "locked" { Text(locked(m, modules)).font(.geist(13)).lineLimit(1); Icon("lock", size: 16) } else {
                                        let need = (m.items ?? []).filter { $0.completionRequirement != nil }, did = need.filter { $0.completionRequirement?.completed == true }.count
                                        Text(need.isEmpty ? count((m.items ?? []).filter { $0.type != "SubHeader" }.count, "item") : "\(did) of \(need.count) done").font(.geist(13))
                                        if m.state == "completed" { Icon("check", size: 16).foregroundStyle(Color.done).accessibilityLabel("Completed") }
                                    }
                                }.padding(.horizontal, 12).frame(minHeight: 38).contentShape(.rect)
                            }.buttonStyle(.plain).disabled(looking).accessibilityAddTraits(.isHeader).accessibilityValue(open ? "Open" : "Closed")
                            if open {
                                VStack(spacing: 0) { if let items = m.items { Rows(looking && !named ? hits : items) { ModuleItemRow(item: $0, module: m, course: course) } } else { MoreItems(module: m, course: course) } }.frame(maxWidth: .infinity, alignment: .leading).cardSurface()
                            }
                        }
                        .padding(4).background(Color.tray, in: .rect(cornerRadius: 12)).overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.hairline) }.padding(.bottom, 12)
                    }
                }
            }
        }
    }
    /// A short list opens whole. A long one opens where the course is now: the module with the next deadline, or the first unfinished one.
    private static func first(_ all: [Module]) -> Set<Int> {
        if all.count <= 5 { return Set(all.map(\.id)) }
        let dated = all.compactMap { m in (m.items ?? []).compactMap { $0.contentDetails?.dueAt }.filter { $0 > .now }.min().map { (m.id, $0) } }
        let now = dated.min { $0.1 < $1.1 }?.0 ?? all.first { $0.state != "completed" && $0.state != "locked" }?.id ?? all.last?.id
        return Set([now].compactMap { $0 })
    }
    private func locked(_ m: Module, _ all: [Module]) -> String {
        if let when = m.unlockAt, when > .now { return "Opens \(when.full)" }
        let first = all.filter { m.prerequisiteModuleIds?.contains($0.id) == true && $0.state != "completed" }.compactMap(\.name)
        return first.isEmpty ? "Locked" : "Finish \(first.formatted()) first"
    }
    private struct MoreItems: View {
        @Environment(Library.self) private var library
        var module: Module, course: Int
        var body: some View {
            let q = library.query(API.moduleItems(course, module.id))
            Group { if let items = q.value { Rows(items) { ModuleItemRow(item: $0, module: module, course: course) } } else { ProgressView().controlSize(.small).padding(10) } }.task { await q.load() }
        }
    }
}

private struct ModuleItemRow: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var item: ModuleItem, module: Module, course: Int
    var body: some View {
        let context = "courses/\(course)"
        if item.type == "SubHeader" { Heading(item.title ?? "").padding(.leading, 2 + CGFloat(item.indent ?? 0) * 16).padding(.bottom, 4).frame(maxWidth: .infinity, alignment: .leading) }
        else if let to = Materials.item(item, context, library.domain) {
            let work = (library.query(API.assignmentGroups(course)).value ?? []).flatMap { $0.assignments ?? [] }.first { a in to.kind == .assignment && a.id == to.number || to.kind == .quiz && a.quizId == to.number || to.kind == .topic && a.discussionTopic?.id == to.number }
            ListRow(icon: to.icon, title: item.title ?? "Untitled", detail: work.map { $0.standing(nil).0 } ?? to.about(library), indent: item.indent ?? 0, item: to, action: {
                opener.open(to)
                // Canvas counts an item as viewed only when it is told.
                if item.completionRequirement != nil { Task { _ = try? await CanvasClient.shared.send("POST", "/api/v1/courses/\(course)/modules/\(module.id)/items/\(item.id)/mark_read"); await library.query(API.modules(course)).refresh() } }
            }) {
                if let work { WorkEnding(assignment: work, course: course) } else if let due = item.contentDetails?.dueAt { Ending(top: due.due, under: item.contentDetails?.pointsPossible.map { count($0, "point") } ?? "") }
                if item.contentDetails?.lockedForUser == true { Icon("lock", size: 15) }
                if let need = item.completionRequirement {
                    if need.completed == true { Icon("check", size: 15).foregroundStyle(Color.done).accessibilityLabel("Done") }
                    else if need.type == "must_mark_done" {
                        Button("Mark done") { Task { await library.change { try await CanvasClient.shared.send("PUT", "/api/v1/courses/\(course)/modules/\(module.id)/items/\(item.id)/done") }; await library.query(API.modules(course)).refresh() } }.buttonStyle(QuietButton(height: 26))
                    } else { Text(["must_view": "View", "must_contribute": "Reply", "must_submit": "Submit", "min_score": "Score \((need.minScore ?? 0).points)"][need.type ?? ""] ?? "").font(.geist(13)) }
                }
            }
        }
    }
}

// MARK: Assignments, quizzes, groups

struct AssignmentRow: View {
    @Environment(Library.self) private var library
    var assignment: Assignment, course: Int
    var body: some View {
        let a = assignment
        ListRow(icon: a.takes("online_quiz") ? "quiz" : a.takes("discussion_topic") ? "speech" : "checklist", title: a.title, detail: a.standing(nil).0, item: .init(kind: .assignment, context: "courses/\(course)", ref: String(a.id), title: a.title)) { WorkEnding(assignment: a, course: course) }
    }
}

/// The grade and when it was due, or when it is due and what it is worth.
struct WorkEnding: View {
    @Environment(Library.self) private var library
    var assignment: Assignment, course: Int
    var body: some View {
        let a = assignment, s = a.submission, own = library.desk.date(course, a.id), due = a.dueAt ?? own, waiting = s?.isIn != true
        if let s, s.grade != nil || s.excused == true { Ending(top: gradeText(a, s).sentence, under: due.map { "Due \($0.due.lowerDay)" } ?? "") }
        else { Ending(top: due.map { (a.dueAt == nil ? "Your date: " : "Due ") + $0.due.lowerDay } ?? "No due date", under: [a.pointsPossible.map { count($0, "point") }, a.lockAt.map { $0 < .now ? "closed" : "until \($0.dueShort)" }].compactMap { $0 }.joined(separator: ", "), tone: waiting && due ?? .distantFuture < .now ? .late : waiting && due ?? .distantFuture < .now.adding(days: 2) ? .soon : .ink) }
    }
}

extension Assignment {
    /// Where the work stands, in Canvas's words.
    func standing(_ mine: Submission?) -> (String, Color) {
        let s = mine ?? submission
        if s?.excused == true { return ("Excused", .second) }
        if let when = s?.submittedAt { return ((s?.late == true ? "Submitted late, " : "Submitted ") + when.dueShort, s?.late == true ? .soon : .done) }
        if s?.grade != nil { return ("Graded", .done) }
        if s?.missing == true { return ("Missing", .late) }
        return (takesNothing ? how : "Not submitted", .second)
    }
}

private struct AssignmentList: View {
    @Environment(Library.self) private var library
    var course: Int
    enum Order: Hashable { case date, group }
    @State private var order = Order.date
    @State private var find = ""
    var body: some View {
        Loaded(library.query(API.assignmentGroups(course))) { groups in
            let all = groups.flatMap { $0.assignments ?? [] }.filter { find.isEmpty || $0.title.localizedCaseInsensitiveContains(find) }
            SectionList {
                HStack { Segments(value: $order, options: [(.date, "By date"), (.group, "By type")]); if all.count > 10 || !find.isEmpty { Field(prompt: "Find", text: $find, icon: "search") } }.padding(.bottom, 12)
                if all.isEmpty { Empty("checklist", find.isEmpty ? "No assignments" : "No matches") }
                if order == .group {
                    ForEach(groups) { g in
                        let mine = all.filter { a in g.assignments?.contains { $0.id == a.id } == true }
                        if !mine.isEmpty { Tray(title: g.name ?? "Assignments") { if (g.groupWeight ?? 0) > 0 { Text("\(g.groupWeight!.points)% of grade").font(.geist(13)) } } content: { Rows(mine) { AssignmentRow(assignment: $0, course: course) } }.padding(.bottom, 12) }
                    }
                } else {
                    let date = { (a: Assignment) in a.dueAt ?? library.desk.date(course, a.id) }
                    part("Coming up", all.filter { (date($0) ?? .distantPast) >= .now }.sorted { date($0)! < date($1)! })
                    part("No date", all.filter { date($0) == nil }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending })
                    part("Past", all.filter { (date($0) ?? .distantFuture) < .now }.sorted { date($0)! > date($1)! })
                }
            }
        }
    }
    @ViewBuilder private func part(_ name: String, _ list: [Assignment]) -> some View { if !list.isEmpty { Tray(name) { Rows(list) { AssignmentRow(assignment: $0, course: course) } }.padding(.bottom, 12) } }
}

private struct QuizList: View {
    @Environment(Library.self) private var library
    var course: Int
    var body: some View {
        Loaded(library.query(API.quizzes(course))) { quizzes in
            SectionList {
                if quizzes.isEmpty { Empty("quiz", "No quizzes") }
                ForEach(quizzes) { q in ListRow(icon: "quiz", title: q.title ?? "Quiz", detail: [q.questionCount.map { count($0, "question") }, q.timeLimit.map { count($0, "minute") }, q.allowedAttempts.map { $0 < 0 ? "any number of attempts" : count($0, "attempt") }].compactMap { $0 }.joined(separator: ", "), item: .init(kind: .quiz, context: "courses/\(course)", ref: String(q.id), title: q.title ?? "Quiz")) { Ending(top: q.dueAt.map { "Due \($0.due.lowerDay)" } ?? "No due date", under: q.pointsPossible.map { count($0, "point") } ?? ""); if q.lockedForUser == true { Icon("lock", size: 15) } } }
            }
        }
    }
}

private struct GroupList: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var course: Int
    @State private var leaving: StudentGroup?
    @State private var switching: (StudentGroup, StudentGroup)?
    var body: some View {
        let every = library.query(API.openGroups(course))
        Loaded(library.query(API.courseGroups(course))) { groups in
            let mine = Set(groups.map(\.id)), others = (every.value ?? []).filter { !mine.contains($0.id) && $0.concluded != true }
            SectionList {
                if groups.isEmpty { Empty("people", "You’re not in a group here") }
                ForEach(groups) { g in
                    ListRow(icon: "people", title: g.name ?? "Group", detail: g.membersCount.map { count($0, "person", "people") }, action: { opener.go(.workspace(.init(context: "groups/\(g.id)", assignment: nil, title: g.name ?? "Group"))) }) { EmptyView() }.id("mine\(g.id)")
                        .contextMenu { if g.joinLevel != "invitation_only" { Button("Leave group…") { leaving = g } } }
                }
                if !others.isEmpty {
                    Heading("Other groups")
                    ForEach(others) { g in
                        let full = g.maxMembership.map { (g.membersCount ?? 0) >= $0 } ?? false
                        HStack(spacing: 11) {
                            Icon("people", size: 18).foregroundStyle(Color.ink)
                            VStack(alignment: .leading, spacing: 1) { Text(g.name ?? "Group").foregroundStyle(Color.ink); Text(g.maxMembership.map { "\(g.membersCount ?? 0) of \($0) people" } ?? count(g.membersCount ?? 0, "person", "people")).font(.geist(13)) }
                            Spacer()
                            let now = groups.first { $0.groupCategoryId != nil && $0.groupCategoryId == g.groupCategoryId }
                            if g.permissions?.join == true, !full { Button(now != nil ? "Switch to this…" : g.joinLevel == "parent_context_request" ? "Ask to join" : "Join") { if now != nil { switching = (now!, g) } else { change { try await CanvasClient.shared.send("POST", "/api/v1/groups/\(g.id)/memberships", [("user_id", "self")]) } } }.buttonStyle(QuietButton(height: 28)) }
                            else if full { Text("Full").font(.geist(13)) }
                        }.padding(.horizontal, 10).frame(height: 46).id("other\(g.id)")
                    }
                }
            }
        }
        .task { await every.load() }
        .confirmationDialog("Leave \(leaving?.name ?? "this group")?", isPresented: .init(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), presenting: leaving) { g in
            Button("Leave", role: .destructive) { change { try await CanvasClient.shared.send("DELETE", "/api/v1/groups/\(g.id)/memberships/self") } }
        } message: { _ in Text("You’ll lose its files and discussions. You can come back only while sign-up is open and there’s room.") }
        .confirmationDialog("Leave \(switching?.0.name ?? "") and join \(switching?.1.name ?? "")?", isPresented: .init(get: { switching != nil }, set: { if !$0 { switching = nil } })) {
            if let g = switching?.1 { Button("Switch to \(g.name ?? "it")") { change { try await CanvasClient.shared.send("POST", "/api/v1/groups/\(g.id)/memberships", [("user_id", "self")]) } } }
        } message: { Text("You can only be in one of these. You’ll lose \(switching?.0.name ?? "the old group")’s files and discussions.") }
    }
    private func change(_ work: @escaping () async throws -> Data) {
        Task { await library.change { _ = try await work() }; await library.query(API.courseGroups(course)).refresh(); await library.query(API.openGroups(course)).refresh(); await library.query(API.groups).refresh() }
    }
}

private struct ConferenceList: View {
    @Environment(Library.self) private var library
    var context: String
    var body: some View {
        Loaded(library.query(API.conferences(context))) { all in
            SectionList {
                if all.conferences.isEmpty { Empty("camera", "No conferences") }
                ForEach(all.conferences) { c in
                    let live = c.startedAt != nil && c.endedAt == nil
                    ListRow(icon: "camera", title: c.title ?? "Conference", detail: live ? "Going on now" : c.endedAt.map { "Ended \($0.ago)" } ?? "Not started", item: live ? .web(c.joinUrl.map { $0.hasPrefix("http") ? $0 : "\(origin(library.domain))\($0)" } ?? "\(origin(library.domain))/\(context)/conferences/\(c.id)/join", c.title ?? "Conference") : nil) { if live { Text("Join").font(.geist(13, .medium)).foregroundStyle(Color.focus) } }
                    ForEach(c.recordings ?? [], id: \.self) { r in if let url = r.playbackUrl { ListRow(icon: "film", title: r.title ?? "Recording", detail: r.durationMinutes.map { count($0, "minute") }, indent: 1, item: .web(url, r.title ?? "Recording")) } }
                }
            }
        }
    }
}

// MARK: Discussions and announcements

private struct TopicList: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var context: String, announcements: Bool
    @State private var writing = false
    /// Kept until posted, so looking something up costs nothing.
    private var title: Binding<String> { library.desk.words("topic/\(context)/\(announcements)/title") }
    private var message: Binding<String> { library.desk.words("topic/\(context)/\(announcements)/message") }
    var body: some View {
        let query = library.query(API.topics(context, announcements: announcements))
        Loaded(query) { topics in
            SectionList {
                if context.hasPrefix("groups/") || !announcements && library.query(API.can(context)).value?.createDiscussionTopic != false {
                    if writing {
                        VStack(spacing: 8) {
                            Text("Everyone in \(library.name(context)) will see this.").font(.geist(13)).frame(maxWidth: .infinity, alignment: .leading)
                            Field(prompt: "Title", text: title)
                            TextField("", text: message, prompt: .quiet("Message"), axis: .vertical).labelsHidden().accessibilityLabel("Message").textFieldStyle(.plain).lineLimit(4...12).foregroundStyle(Color.ink).padding(10).cardSurface()
                            HStack { Button("Cancel") { writing = false }.buttonStyle(QuietButton()); Spacer(); Button("Post") { post(query) }.buttonStyle(InkButton()).disabled(title.wrappedValue.isEmpty || message.wrappedValue.isEmpty) }
                        }.padding(8)
                    } else { ListRow(icon: "plus", title: announcements ? "New announcement" : "Start a discussion", action: { writing = true }) }
                }
                if topics.isEmpty { Empty(announcements ? "megaphone" : "speech", announcements ? "No announcements" : "No discussions") }
                ForEach(topics.sorted { ($0.pinned == true ? 0 : 1) < ($1.pinned == true ? 0 : 1) }) { t in
                    let replies = t.discussionSubentryCount ?? 0
                    ListRow(icon: announcements ? "megaphone" : t.pinned == true ? "pin" : "speech", title: t.title ?? "Untitled", detail: [t.author?.displayName, (t.lastReplyAt ?? t.postedAt)?.ago, replies > 0 ? count(replies, "reply", "replies") : nil].compactMap { $0 }.joined(separator: ", "), strong: t.readState == "unread" && (t.unreadCount ?? 0) == 0,
                            item: .init(kind: .topic, context: context, ref: String(t.id), title: t.title ?? "Discussion")) {
                        if let n = t.unreadCount, n > 0 { Text("\(n)").font(.geist(13, .medium)).foregroundStyle(Color.focus).accessibilityLabel("\(n) unread") }
                        if t.locked == true { Icon("lock", size: 15) }
                    }
                }
            }
        }
        .task { if context.hasPrefix("courses/") { await library.query(API.can(context)).load(maxAge: 3600) } }
        .onAppear { if !title.wrappedValue.isEmpty || !message.wrappedValue.isEmpty { writing = true } }
    }
    private func post(_ query: Query<[Topic]>) {
        Task {
            let html = message.wrappedValue.escapedHTML.components(separatedBy: "\n").map { "<p>\($0)</p>" }.joined()
            if await library.change({ try await CanvasClient.shared.send("POST", "/api/v1/\(context)/discussion_topics", [("title", title.wrappedValue), ("message", html), ("discussion_type", "threaded"), ("published", "true")] + (announcements ? [("is_announcement", "true")] : [])) }) { writing = false; title.wrappedValue = ""; message.wrappedValue = ""; await query.refresh() }
        }
    }
}

// MARK: People

private struct PeopleList: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var context: String
    @State private var find = ""
    var body: some View {
        Loaded(library.query(API.people(context))) { people in
            let shown = people.filter { find.isEmpty || $0.label.localizedCaseInsensitiveContains(find) }
            let roles = [("Teachers", ["TeacherEnrollment"]), ("Teaching assistants", ["TaEnrollment", "DesignerEnrollment"]), ("Students", ["StudentEnrollment", "ObserverEnrollment"])]
            SectionList {
                Field(prompt: "Find someone", text: $find, icon: "search").padding(6)
                ForEach(roles, id: \.0) { name, types in
                    let group = shown.filter { u in types.contains(u.enrollments?.first?.type ?? "StudentEnrollment") }
                    if !group.isEmpty {
                        Heading(context.hasPrefix("groups/") ? "Members" : name)
                        ForEach(group) { u in
                            HStack(spacing: 11) {
                                Button { opener.open(.init(kind: .person, context: context, ref: String(u.id), title: u.label)) } label: {
                                    HStack(spacing: 11) { Avatar(user: u, size: 28); Text(u.label + (u.pronouns.map { " (\($0))" } ?? "")).foregroundStyle(Color.ink).lineLimit(1); Spacer() }.contentShape(.rect)
                                }.buttonStyle(.plain)
                                if u.id != library.query(API.me).value?.id { IconButton("write", "Message \(u.label)") { opener.openWindow(.compose("\(u.id)|\(u.label)", context.replacingOccurrences(of: "courses/", with: "course_").replacingOccurrences(of: "groups/", with: "group_"))) } }
                            }.padding(.horizontal, 10).frame(height: 42).rowHover()
                        }
                    }
                }
            }
        }
    }
}

// MARK: Files

private struct FileBrowser: View {
    @Environment(Library.self) private var library
    var context: String
    @State private var trail: [Folder] = []
    @State private var naming = false
    @State private var name = ""
    @State private var over = false
    @State private var busy = false
    private var mine: Bool { context == "users/self" }
    var body: some View {
        Loaded(library.query(API.rootFolder(context))) { root in
            let here = trail.last ?? root, folders = library.query(API.folders(here.id)), files = library.query(API.files(here.id))
            SectionList {
                HStack(spacing: 6) {
                    if !trail.isEmpty { IconButton("chevronLeft", "Back") { trail.removeLast() }; Text(here.name ?? "").font(.geist(14, .medium)).foregroundStyle(Color.ink).lineLimit(1) }
                    Spacer()
                    if busy { ProgressView().controlSize(.small) }
                    if mine || context.hasPrefix("groups/") {
                        IconButton("newFolder", "New folder") { naming = true }
                        IconButton("importFile", "Upload") { pick(many: true) { upload($0, here) } }
                    }
                }.frame(height: mine || !trail.isEmpty || context.hasPrefix("groups/") ? 34 : 0).clipped()
                ForEach((folders.value ?? []).filter { $0.lockedForUser != true }) { f in ListRow(icon: "folder", title: f.name ?? "Folder", detail: count((f.filesCount ?? 0) + (f.foldersCount ?? 0), "item"), action: { trail.append(f) }) }
                ForEach(files.value ?? []) { f in ListRow(icon: Item.file(f.id, f.label, in: context).icon, title: f.label, detail: [f.size.map { $0.formatted(.byteCount(style: .file)) }, f.updatedAt?.ago].compactMap { $0 }.joined(separator: ", "), item: .file(f.id, f.label, in: context)) { if f.lockedForUser == true { Icon("lock", size: 15) } } }
                if folders.value == nil && files.value == nil { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(30) }
                else if (folders.value ?? []).isEmpty, (files.value ?? []).isEmpty { Empty("folder", files.error?.localizedDescription ?? "Nothing here") }
            }
            .task(id: here.id) { async let a: Void = folders.load(), b: Void = files.load(); _ = await (a, b) }
            .overlay { if over { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.focus, lineWidth: 2).padding(4) } }
            .dropDestination(for: URL.self) { urls, _ in guard mine || context.hasPrefix("groups/") else { return false }; upload(urls, here); return true } isTargeted: { over = $0 && (mine || context.hasPrefix("groups/")) }
            .alert("New folder", isPresented: $naming) {
                TextField("Name", text: $name); Button("Create") { let n = name; name = ""; Task { await library.change { try await CanvasClient.shared.send("POST", "/api/v1/folders/\(here.id)/folders", [("name", n)]) }; await folders.refresh() } }; Button("Cancel", role: .cancel) {}
            }
        }
    }
    private func upload(_ urls: [URL], _ folder: Folder) {
        busy = true
        Task {
            await library.change { for u in urls { _ = try await CanvasClient.shared.upload(u, to: "/api/v1/folders/\(folder.id)/files", extra: [("on_duplicate", "rename")]) } }
            busy = false; await library.query(API.files(folder.id)).refresh()
        }
    }
}
