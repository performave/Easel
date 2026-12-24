import SwiftUI

struct HomeView: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    @State private var adding = false
    @State private var all = false
    @State private var checked = false

    struct Task: Identifiable {
        var id: String; var title: String; var context: String; var assignment: Int?; var date: Date?; var points: Double?
        var item: Item?; var planner: PlannerItem?; var done = false; var state: String?; var ownDate = false; var canvasMissing = false; var closes: Date?
    }
    struct Bucket: Identifiable { var id: String; var tasks: [Task] }

    private var planner: Query<[PlannerItem]> { library.query(API.planner(from: .now.adding(days: -21).midnight, to: .now.adding(days: 90).midnight)) }

    var body: some View {
        GeometryReader { frame in
            let wide = frame.size.width > 900, _ = library.today
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack {
                        Text(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day())).font(.geist(24, .medium)).tracking(-0.4).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                        Spacer()
                        Button { adding = true } label: { HStack(spacing: 6) { Icon("plus", size: 15); Text("To-do") } }.buttonStyle(QuietButton())
                            .popover(isPresented: $adding, arrowEdge: .bottom) { AddTodo(shown: $adding) }
                    }
                    ForEach(library.query(API.notices).value ?? []) { NoticeCard(notice: $0) }
                    if wide {
                        HStack(alignment: .top, spacing: 20) {
                            VStack(spacing: 20) { due }.frame(maxWidth: .infinity)
                            VStack(spacing: 20) { aside }.frame(width: max(300, frame.size.width * 0.32))
                        }
                    } else { due; aside }
                }
                .padding(.horizontal, wide ? 32 : 16).padding(.vertical, 26)
                .frame(maxWidth: 1240).frame(maxWidth: .infinity)
            }
        }
        .task(id: planner.endpoint.path) {
            async let a: Void = planner.load(), b: Void = library.query(API.notices).load(maxAge: 1800), c: Void = library.query(API.missing).load(maxAge: 600)
            _ = await (a, b, c)
        }
        // The list of courses can arrive after the planner does.
        .task(id: library.active.map(\.id)) {
            await withTaskGroup(of: Void.self) { g in for c in library.active { g.addTask { await library.query(API.assignmentGroups(c.id)).load(maxAge: 600) }; g.addTask { await library.query(API.work(c.id)).load(maxAge: 600) }; g.addTask { await library.query(API.topics("courses/\(c.id)", announcements: false)).load(maxAge: 600) } } }
        }
    }

    // MARK: What is due

    @ViewBuilder private var due: some View {
        let buckets = sorted()
        if buckets.isEmpty {
            if planner.value == nil, planner.error == nil { ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 200) }
            else if let error = planner.error, planner.value == nil { Empty("cloud", error.localizedDescription) { SwiftUI.Task { await planner.refresh() } } }
            else { Empty("check", "Nothing due").frame(minHeight: 200) }
        }
        ForEach(buckets) { bucket in
            let few = bucket.id == "Missing" && !all && bucket.tasks.count > 6 ? Array(bucket.tasks.suffix(5)) : bucket.tasks
            Tray(bucket.id) {
                Rows(few) { TaskRow(task: $0, dated: bucket.id != "No date in Canvas") }
                if few.count < bucket.tasks.count { Button("\(bucket.tasks.count - few.count) more, back to \(bucket.tasks.first?.date?.formatted(.dateTime.month(.wide).day()) ?? "earlier")") { withAnimation { all = true } }.buttonStyle(.plain).foregroundStyle(Color.focus).padding(.horizontal, 14).frame(height: 40) }
            }
        }
        let gone = ticked
        if !gone.isEmpty {
            Button(checked ? "Hide checked off" : "Show \(gone.count) checked off") { withAnimation { checked.toggle() } }.buttonStyle(.plain).foregroundStyle(Color.second)
            if checked { Tray("Checked off") { Rows(gone) { TaskRow(task: $0, dated: true) } } }
        }
    }

    /// Past work ticked by hand without being handed in, before today.
    private var ticked: [Task] {
        (planner.value ?? []).filter { $0.plannerOverride?.markedComplete == true && ($0.plannableDate ?? .now).dueDay < .now.midnight && $0.submissions?.submitted != true && $0.submissions?.graded != true && !Self.today($0) }.sorted { ($0.plannableDate ?? .now) > ($1.plannableDate ?? .now) }.map(task)
    }
    /// Ticked today: stays where it was, crossed out, until tomorrow.
    private static func today(_ p: PlannerItem) -> Bool { p.plannerOverride?.markedComplete == true && (p.plannerOverride?.updatedAt ?? .now) >= .now.midnight }
    private func task(_ p: PlannerItem) -> Task {
        let context = p.courseId.map { "courses/\($0)" } ?? p.groupId.map { "groups/\($0)" } ?? "users/self"
        let s = p.submissions, handed = s?.submitted == true || s?.graded == true || s?.excused == true
        var t = Task(id: p.id, title: p.plannable?.title ?? "Untitled", context: context, assignment: p.plannableType == "assignment" ? p.plannableId : p.plannable?.assignmentId, date: p.plannableDate, points: p.plannable?.pointsPossible, planner: p)
        t.item = p.htmlUrl.flatMap { CanvasLink.item($0, title: t.title, domain: library.domain) }
        t.done = p.plannerOverride?.markedComplete ?? handed
        t.state = s?.missing == true && !t.done ? "Missing" : handed ? (s?.graded == true ? "Graded" : "Handed in") : t.done && p.plannableType != "planner_note" ? "Checked off, not handed in" : nil
        t.canvasMissing = s?.missing == true
        return t
    }

    private func sorted() -> [Bucket] {
        var tasks: [Task] = [], seen: Set<String> = []
        for p in planner.value ?? [] where !["announcement", "calendar_event"].contains(p.plannableType) && p.plannerOverride?.dismissed != true {
            let t = task(p), s = p.submissions, handed = s?.submitted == true || s?.graded == true || s?.excused == true, context = t.context, assignment = t.assignment
            if let a = assignment { seen.insert("\(context)/\(a)") }
            if handed, (t.date ?? .now) < .now { continue }
            // Canvas never marks work it can't see, such as things done on paper. A person's own to-dos stay until done.
            if (t.date ?? .now).dueDay < .now.midnight, !Self.today(p), t.done || (s?.missing != true && p.plannableType != "planner_note") { continue }
            tasks.append(t)
        }
        // The planner is asked for three weeks back. Older missing work comes from Canvas's own list.
        for a in library.query(API.missing).value ?? [] {
            guard let c = a.courseId, seen.insert("courses/\(c)/\(a.id)").inserted, library.active.contains(where: { $0.id == c }), a.plannerOverride?.markedComplete != true, a.plannerOverride?.dismissed != true else { continue }
            var t = Task(id: "m\(a.id)", title: a.title, context: "courses/\(c)", assignment: a.id, date: a.dueAt, points: a.pointsPossible, state: "Missing", canvasMissing: true)
            t.closes = a.lockAt; tasks.append(t)
        }
        var undated: [Task] = []
        for c in library.active {
            for a in (library.query(API.assignmentGroups(c.id)).value ?? []).flatMap({ $0.assignments ?? [] }) where a.dueAt == nil && a.published != false && a.submission?.isIn != true && !a.takes("not_graded") {
                let key = "courses/\(c.id)/\(a.id)"
                guard !seen.contains(key), a.lockAt ?? .distantFuture > .now else { continue }
                let own = library.desk.date(c.id, a.id), finished = library.desk.isFinished(c.id, a.id)
                if finished, own ?? .distantPast < .now.midnight { continue }
                var t = Task(id: "u\(a.id)", title: a.title, context: "courses/\(c.id)", assignment: a.id, date: own, points: a.pointsPossible, ownDate: own != nil)
                t.done = finished
                if own != nil { tasks.append(t) } else { undated.append(t) }
            }
        }
        let calendar = Calendar.current, week = calendar.dateInterval(of: .weekOfYear, for: .now)?.end ?? .now, next = week.adding(days: 7)
        tasks.sort { ($0.date ?? .distantFuture, $0.title) < ($1.date ?? .distantFuture, $1.title) }
        func bucket(_ name: String, _ keep: (Date) -> Bool) -> Bucket { Bucket(id: name, tasks: tasks.filter { keep(($0.date ?? .distantFuture).dueDay) }) }
        let all = [
            Bucket(id: "Missing", tasks: tasks.filter { ($0.date ?? .distantFuture).dueDay < .now.midnight && $0.canvasMissing }),
            Bucket(id: "Overdue", tasks: tasks.filter { ($0.date ?? .distantFuture).dueDay < .now.midnight && !$0.canvasMissing && !$0.ownDate }),
            Bucket(id: "Past your date", tasks: tasks.filter { ($0.date ?? .distantFuture).dueDay < .now.midnight && !$0.canvasMissing && $0.ownDate }),
            bucket("This week") { $0 >= .now.midnight && $0 < week },
            bucket("Next week") { $0 >= week && $0 < next },
            bucket("Later") { $0 >= next },
            Bucket(id: "No date in Canvas", tasks: undated.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }),
        ]
        return all.filter { !$0.tasks.isEmpty }
    }

    // MARK: Beside it

    @ViewBuilder private var aside: some View {
        if let w = library.desk.lastWork {
            Tray("Pick up where you left off") {
                Button { opener.go(.workspace(w)) } label: {
                    VStack(spacing: 0) {
                        let items = opener.columns(w)
                        if !items.isEmpty {
                            HStack(spacing: 8) {
                                ForEach(items.prefix(3)) { item in Thumb(item: item, icon: 32).frame(maxWidth: .infinity).frame(height: 176).background(Color.card).clipShape(.rect(cornerRadius: 5)).overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Color.hairline) } }
                            }
                            .padding([.horizontal, .top], 14).frame(height: 160, alignment: .top).clipped().background(Color.focus.opacity(0.08))
                        }
                        HStack(spacing: 12) {
                            ContextMark(context: w.context, size: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(w.title).font(.geist(14, .medium)).foregroundStyle(Color.ink).lineLimit(1)
                                Text(items.isEmpty ? library.name(w.context) : count(items.count, "page") + " open").font(.geist(13)).lineLimit(1)
                            }
                            Spacer()
                            Text("Continue").font(.geist(14, .medium)).foregroundStyle(Color.shell).padding(.horizontal, 14).frame(height: 32).background(Color.ink, in: .rect(cornerRadius: 8))
                        }.padding(14).hairline()
                    }.contentShape(.rect)
                }.buttonStyle(.plain)
            }
        }
        let news = recent()
        if !news.isEmpty { Tray("New in your courses") { Rows(news) { n in
            Button { opener.open(n.item) } label: {
                HStack(spacing: 12) {
                    ContextMark(context: n.context, size: 20)
                    VStack(alignment: .leading, spacing: 1) { Text(n.title).foregroundStyle(Color.ink).lineLimit(1); Text(n.kind).font(.geist(13)).lineLimit(1) }
                    Spacer()
                    if n.fresh { Circle().fill(Color.focus).frame(width: 7, height: 7).accessibilityLabel("Unread") }
                    Text(n.date.ago).font(.geist(13))
                }.padding(.horizontal, 14).frame(height: 54).rowHover(radius: 0)
            }.buttonStyle(.plain)
        } } }
    }

    private struct News: Identifiable { var id: String; var title: String; var kind: String; var context: String; var date: Date; var fresh: Bool; var item: Item }
    private func recent() -> [News] {
        var list: [News] = (planner.value ?? []).filter { $0.plannableType == "announcement" }.compactMap { p in
            guard let date = p.plannableDate, date <= .now, let context = p.courseId.map({ "courses/\($0)" }) ?? p.groupId.map({ "groups/\($0)" }) else { return nil }
            let title = p.plannable?.title ?? "Announcement"
            return News(id: p.id, title: title, kind: "Announcement", context: context, date: date, fresh: (p.plannable?.unreadCount ?? 0) > 0 || p.newActivity == true, item: .init(kind: .topic, context: context, ref: String(p.plannableId), title: title))
        }
        for c in library.active {
            for a in (library.query(API.assignmentGroups(c.id)).value ?? []).flatMap({ $0.assignments ?? [] }) {
                guard let s = a.submission, let date = s.postedAt ?? s.gradedAt, s.grade != nil, s.workflowState != "pending_review", date > .now.adding(days: -14) else { continue }
                let context = "courses/\(c.id)"
                list.append(News(id: "g\(a.id)", title: a.title, kind: "Graded, \(gradeText(a, s))", context: context, date: date, fresh: false, item: .init(kind: .submission, context: context, ref: String(a.id), title: a.title)))
            }
        }
        let me = library.query(API.me).value?.id
        for c in library.active {
            let context = "courses/\(c.id)", names = Dictionary((library.query(API.assignmentGroups(c.id)).value ?? []).flatMap { $0.assignments ?? [] }.map { ($0.id, $0.title) }) { a, _ in a }
            for w in library.query(API.work(c.id)).value ?? [] {
                guard let a = w.assignmentId, let last = (w.submissionComments ?? []).last(where: { $0.authorId != me }), let date = last.createdAt, date > .now.adding(days: -21), let title = names[a] else { continue }
                let fresh = date > library.desk.seen("\(context)/\(a)") ?? .distantPast
                list.removeAll { $0.id == "g\(a)" && $0.context == context && abs($0.date.timeIntervalSince(date)) < 86400 }
                list.append(News(id: "c\(last.id)", title: title, kind: "\(last.authorName ?? "Someone") commented" + (w.grade != nil ? " and graded it" : ""), context: context, date: date, fresh: fresh, item: .init(kind: .submission, context: context, ref: String(a), title: title)))
            }
            for t in library.query(API.topics(context, announcements: false)).value ?? [] where t.subscribed == true && (t.unreadCount ?? 0) > 0 {
                guard let date = t.lastReplyAt, date > .now.adding(days: -14), t.userCanSeePosts != false else { continue }
                let title = t.title ?? "Discussion"
                list.append(News(id: "t\(t.id)", title: title, kind: count(t.unreadCount!, "new reply", "new replies"), context: context, date: date, fresh: true, item: .init(kind: .topic, context: context, ref: String(t.id), title: title)))
            }
        }
        return Array(list.sorted { ($0.fresh ? 1 : 0, $0.date) > ($1.fresh ? 1 : 0, $1.date) }.prefix(8))
    }
}

func gradeText(_ a: Assignment, _ s: Submission) -> String {
    if s.excused == true { return "excused" }
    switch a.gradingType {
    case "pass_fail", "letter_grade", "gpa_scale", "percent": return s.grade ?? "–"
    default: return "\((s.score).map(\.points) ?? s.grade ?? "–") / \((a.pointsPossible ?? 0).points)"
    }
}

private struct TaskRow: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var task: HomeView.Task
    var dated: Bool
    @State private var over = false
    @State private var picking = false
    @State private var flipped: Bool?
    @State private var editing = false

    var body: some View {
        let done = flipped ?? task.done
        HStack(spacing: 14) {
            Button { flip(!done) } label: {
                ZStack {
                    Circle().strokeBorder(done ? .clear : Color.faint, lineWidth: 1.5).background(done ? Color.done : .clear, in: .circle)
                    if done { Icon("check", size: 13).foregroundStyle(.white) }
                }.frame(width: 20, height: 20).contentShape(.circle.inset(by: -8))
            }
            .buttonStyle(.plain).help(task.assignment == nil ? "Check off" : "Check off for yourself. This doesn’t hand anything in.").accessibilityLabel("Check off \(task.title)").accessibilityValue(done ? "Done" : "Not done")

            Button(action: open) {
                HStack(spacing: 12) {
                    ContextMark(context: task.context, size: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(task.title).font(.geist(14, .medium)).foregroundStyle(Color.ink).strikethrough(done).lineLimit(1)
                        Text((task.context == "users/self" ? "To-do" : library.name(task.context)) + (task.canvasMissing ? closing : "")).font(.geist(13)).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if let state = task.state, state != "Missing" { Text(state).font(.geist(13)).foregroundStyle(state.hasPrefix("Checked") ? Color.second : Color.done) }
                    if dated, let date = task.date, !(over && task.ownDate) {
                        let soon = date < .now.adding(days: 2)
                        if task.ownDate { Icon("write", size: 13).foregroundStyle(Color.second).help("Your own date. Canvas has none.") }
                        Text((task.ownDate ? "Your date: " : "") + date.due).font(.geist(14, soon ? .medium : .regular)).foregroundStyle(done ? Color.second : date < .now ? Color.late : soon ? Color.soon : Color.second).lineLimit(1).fixedSize()
                    }
                }.frame(maxHeight: .infinity).contentShape(.rect)
            }
            .buttonStyle(.plain).opacity(done ? 0.55 : 1)

            if over, let w = workspace { IconButton("openOutside", "Open in a new window") { opener.go(.workspace(w), apart: true) } }
            if (!dated || (over && task.ownDate)), let course = Library.id(task.context, "courses"), let a = task.assignment {
                Button(task.ownDate ? "Change date" : "Set date") { picking = true }.buttonStyle(QuietButton(height: 28))
                    .popover(isPresented: $picking, arrowEdge: .bottom) { DatePick(start: task.date) { library.desk.setDate($0, course, a); picking = false } }
            }
        }
        .padding(.leading, 14).padding(.trailing, 12).frame(height: 58)
        .background(over ? Color.hover : .clear)
        .onHover { over = $0 }
        .popover(isPresented: $editing, arrowEdge: .bottom) { AddTodo(shown: $editing, note: task.planner) }
    }
    /// Whether missing work can still be handed in.
    private var closing: String {
        guard let course = Library.id(task.context, "courses"), let id = task.assignment else { return "" }
        guard let lock = task.closes ?? (library.query(API.assignmentGroups(course)).value ?? []).flatMap({ $0.assignments ?? [] }).first(where: { $0.id == id })?.lockAt else { return "" }
        return lock < .now ? ", closed" : ", open until \(lock.due)"
    }

    private var workspace: Workspace? { task.assignment.map { .init(context: task.context, assignment: $0, title: task.title) } }
    private func open() { if task.planner?.plannableType == "planner_note" { editing = true } else if let workspace { opener.go(.workspace(workspace)) } else if let item = task.item { opener.open(item) } }

    /// Canvas keeps this check on its own to-do list, so the two agree.
    private func flip(_ on: Bool) {
        flipped = on
        let say = { if on { library.say(task.assignment == nil ? "Checked off" : "Checked off. This doesn’t hand anything in.") { flip(false) } } }
        let kind: String, id: Int
        if let p = task.planner { kind = p.plannableType; id = p.plannableId } else if task.canvasMissing, let a = task.assignment { kind = "assignment"; id = a } else {
            if let course = Library.id(task.context, "courses"), let a = task.assignment { library.desk.setFinished(on, course, a) }
            flipped = nil; say()
            return
        }
        let window = API.planner(from: .now.adding(days: -21).midnight, to: .now.adding(days: 90).midnight)
        Task {
            let ok = await library.change {
                // Asked for now, not when the row was drawn: undo comes right after the first change.
                let known = library.query(window).value?.first { $0.plannableId == id && $0.plannableType == kind }?.plannerOverride?.id ?? library.query(API.missing).value?.first { $0.id == id }?.plannerOverride?.id
                if let known { try await CanvasClient.shared.send("PUT", "/api/v1/planner/overrides/\(known)", [("marked_complete", "\(on)")]) }
                else { try await CanvasClient.shared.send("POST", "/api/v1/planner/overrides", [("plannable_type", kind), ("plannable_id", String(id)), ("marked_complete", "\(on)")]) }
            }
            if ok { await library.query(window).refresh(); if task.canvasMissing { await library.query(API.missing).refresh() }; say() }
            flipped = nil
        }
    }
}

struct DatePick: View {
    var start: Date?
    var done: (Date?) -> Void
    @State private var date = Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: .now.adding(days: 1)) ?? .now
    var body: some View {
        VStack(spacing: 12) {
            Text("Only you see this, on this Mac.").font(.geist(13)).frame(maxWidth: .infinity, alignment: .leading)
            DatePicker("Day", selection: $date, displayedComponents: .date).datePickerStyle(.graphical).labelsHidden()
            DatePicker("Time", selection: $date, displayedComponents: .hourAndMinute).frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                if start != nil { Button("Remove") { done(nil) }.buttonStyle(QuietButton()) }
                Spacer()
                Button("Set date") { done(date) }.buttonStyle(InkButton())
            }
        }.padding(16).font(.geist()).fixedSize().onAppear { if let start { date = start } }
    }
}

struct AddTodo: View {
    @Environment(Library.self) private var library
    @Binding var shown: Bool
    /// The to-do being changed, or nothing for a new one.
    var note: PlannerItem?
    @State private var title = ""
    @State private var details = ""
    @State private var course: Int?
    @State private var date = Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: .now.adding(days: 1)) ?? .now
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Field(prompt: "What needs doing", text: $title, submit: save)
            HStack { Text("Course"); Spacer(); Choice(label: "Course", value: $course, options: [(nil, "None")] + library.active.map { (Int?.some($0.id), library.shortName($0)) }).fixedSize() }
            DatePicker("When", selection: $date)
            TextField("", text: $details, prompt: .quiet("Notes"), axis: .vertical).labelsHidden().accessibilityLabel("Notes").textFieldStyle(.plain).lineLimit(1...6).foregroundStyle(Color.ink).padding(10).cardSurface()
            HStack {
                if let note { Button("Delete") { drop(note) }.buttonStyle(QuietButton()) }
                Spacer()
                Button(note == nil ? "Add" : "Save", action: save).buttonStyle(InkButton()).disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }.padding(16).frame(width: 320).font(.geist())
        .onAppear { if let note { title = note.plannable?.title ?? ""; details = note.plannable?.details ?? ""; course = note.courseId; date = note.plannableDate ?? date } }
    }
    private var form: CanvasClient.Form { [("title", title), ("details", details), ("todo_date", date.ISO8601Format())] + (course.map { [("course_id", String($0))] } ?? (note?.courseId != nil ? [("course_id", "")] : [])) }
    private func refresh() async { await library.query(API.planner(from: .now.adding(days: -21).midnight, to: .now.adding(days: 90).midnight)).refresh() }
    private func save() {
        guard !title.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        Task { if await library.change({ try await CanvasClient.shared.send(note == nil ? "POST" : "PUT", "/api/v1/planner_notes" + (note.map { "/\($0.plannableId)" } ?? ""), form) }) { shown = false; await refresh() } }
    }
    private func drop(_ note: PlannerItem) {
        let again = form
        Task {
            guard await library.change({ try await CanvasClient.shared.send("DELETE", "/api/v1/planner_notes/\(note.plannableId)") }) else { return }
            shown = false; await refresh()
            library.say("Deleted “\(title)”") { Task { await library.change { try await CanvasClient.shared.send("POST", "/api/v1/planner_notes", again) }; await refresh() } }
        }
    }
}

private struct NoticeCard: View {
    @Environment(Library.self) private var library
    var notice: Notice
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Icon(notice.icon == "warning" || notice.icon == "error" ? "warning" : "info", size: 20).foregroundStyle(Color.ink)
            VStack(alignment: .leading, spacing: 6) {
                Text(notice.subject ?? "").font(.geist(14, .medium)).foregroundStyle(Color.ink)
                HTMLView(html: notice.message ?? "", fits: true)
            }
            IconButton("close", "Dismiss") {
                library.query(API.notices).patch { $0.removeAll { $0.id == notice.id } }
                Task { await library.change { try await CanvasClient.shared.send("DELETE", "/api/v1/accounts/self/users/self/account_notifications/\(notice.id)") } }
            }
        }.padding(14).cardSurface(12)
    }
}
