import SwiftUI

struct CalendarView: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    enum Span: Hashable { case month, week, agenda }
    @State private var span = Span.month
    @State private var day = Date.now.midnight
    @AppStorage("hiddenCalendars") private var hiddenRaw = ""
    @State private var filtering = false
    @State private var editing: Edit?
    struct Edit: Identifiable { var id = UUID(); var event: CalendarEvent?; var day: Date }

    struct Mark: Identifiable, Hashable { var id: String; var title: String; var date: Date; var end: Date?; var allDay: Bool; var context: String; var assignment: Assignment?; var event: CalendarEvent?; var done: Bool; var missing = false; var own = false; var todo: PlannerItem? }

    private var contexts: [String] { (library.query(API.me).value.map { ["user_\($0.id)"] } ?? []) + library.active.map { "course_\($0.id)" } + (library.query(API.groups).value ?? []).filter { $0.concluded != true }.map { "group_\($0.id)" } }
    private var planner: Query<[PlannerItem]> { library.query(API.planner(from: .now.adding(days: -21).midnight, to: .now.adding(days: 90).midnight)) }
    @State private var todo: PlannerItem?
    private var hidden: Set<String> { Set(hiddenRaw.split(separator: ",").map(String.init)) }
    private var range: (Date, Date) {
        let c = Calendar.current
        switch span {
        case .week: let w = c.dateInterval(of: .weekOfYear, for: day)!; return (w.start, w.end)
        case .month: let m = c.dateInterval(of: .month, for: day)!; return (c.dateInterval(of: .weekOfYear, for: m.start)!.start, c.dateInterval(of: .weekOfYear, for: m.end.addingTimeInterval(-1))!.end)
        case .agenda: return (day, day.adding(days: 42))
        }
    }
    // Canvas answers for ten calendars at a time.
    private var queries: [Query<[CalendarEvent]>] {
        let (from, to) = range
        return stride(from: 0, to: contexts.count, by: 10).flatMap { i in
            let some = Array(contexts[i..<min(i + 10, contexts.count)])
            return ["event", "assignment"].map { library.query(API.calendar($0, some, from: from, to: to.adding(days: -1))) }
        }
    }
    private var marks: [Date: [Mark]] {
        let hide = hidden
        let all: [Mark] = queries.flatMap { $0.value ?? [] }.compactMap { e in
            guard let at = e.startAt ?? e.assignment?.dueAt, let code = e.contextCode, !hide.contains(code) else { return nil }
            let context = code.replacingOccurrences(of: "course_", with: "courses/").replacingOccurrences(of: "group_", with: "groups/").replacingOccurrences(of: "user_", with: "users/")
            return Mark(id: e.id, title: e.title ?? "Untitled", date: e.assignment == nil ? at : at.dueDay, end: e.endAt, allDay: e.allDay == true || e.assignment != nil && (at.endsDay || at.isMidnight), context: context, assignment: e.assignment, event: e, done: e.assignment?.submission?.isIn == true, missing: e.assignment?.submission?.missing == true)
        }
        let mine: [Mark] = library.active.filter { !hide.contains("course_\($0.id)") }.flatMap { c in
            (library.query(API.assignmentGroups(c.id)).value ?? []).flatMap { $0.assignments ?? [] }.compactMap { a in
                guard a.dueAt == nil, let at = library.desk.date(c.id, a.id) else { return nil }
                return Mark(id: "own\(a.id)", title: a.title, date: at.dueDay, allDay: at.endsDay, context: "courses/\(c.id)", assignment: a, done: a.submission?.isIn == true || library.desk.isFinished(c.id, a.id), own: true)
            }
        }
        let me = library.query(API.me).value?.id
        let todos: [Mark] = hide.contains("user_\(me ?? 0)") ? [] : (planner.value ?? []).filter { $0.plannableType == "planner_note" }.compactMap { p in
            guard let at = p.plannableDate else { return nil }
            return Mark(id: "todo\(p.plannableId)", title: p.plannable?.title ?? "To-do", date: at, allDay: at.endsDay || at.isMidnight, context: p.courseId.map { "courses/\($0)" } ?? "users/self", done: p.plannerOverride?.markedComplete == true, todo: p)
        }
        return Dictionary(grouping: all + mine + todos) { $0.date.midnight }.mapValues { $0.sorted { ($0.allDay ? 0 : 1, $0.date) < ($1.allDay ? 0 : 1, $1.date) } }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(title).font(.geist(21, .medium)).tracking(-0.3).foregroundStyle(Color.ink).lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if queries.contains(where: \.loading) { ProgressView().controlSize(.small) }
                IconButton("chevronLeft", "Earlier") { move(-1) }.keyboardShortcut(.leftArrow, modifiers: .command)
                Button("Today") { day = .now.midnight }.buttonStyle(QuietButton(height: 30))
                IconButton("chevronRight", "Later") { move(1) }.keyboardShortcut(.rightArrow, modifiers: .command)
                Segments(value: $span, options: [(.month, "Month"), (.week, "Week"), (.agenda, "List")])
                if library.query(API.signUps).value?.isEmpty == false { Button("Appointments") { opener.openWindow(.item(AccountPage.appointments.item)) }.buttonStyle(QuietButton(height: 30)) }
                IconButton("eye", "Calendars shown") { filtering = true }.popover(isPresented: $filtering) { filters }
                IconButton("plus", "New event") { editing = Edit(day: day) }
            }.padding(.horizontal, 18).frame(height: 60)
            // An empty month would say nothing is due.
            if !queries.isEmpty, queries.allSatisfy({ $0.value == nil }), let error = queries.compactMap(\.error).first { Empty("cloud", error.localizedDescription) { for q in queries { Task { await q.refresh() } } } }
            else { switch span { case .month: month; case .week: week; case .agenda: agenda } }
        }
        .task(id: "\(range.0)\(contexts.count)") { for q in queries { Task { await q.load() } } }
        .task { await planner.load(); await library.query(API.signUps).load(maxAge: 1800) }
        .task(id: library.active.map(\.id)) { for c in library.active { await library.query(API.assignmentGroups(c.id)).load(maxAge: 600) } }
        .popover(item: $todo) { t in AddTodo(shown: .init(get: { todo != nil }, set: { if !$0 { todo = nil } }), note: t) }
        .popover(item: $editing) { e in EventEditor(event: e.event, day: e.day) { editing = nil; for q in queries { Task { await q.refresh() } } } }
    }

    private var title: String { span == .week ? "\(range.0.formatted(.dateTime.month(.abbreviated).day())) to \(range.1.adding(days: -1).formatted(.dateTime.month(.abbreviated).day()))" : day.formatted(.dateTime.month(.wide).year()) }
    private func move(_ by: Int) {
        let c = Calendar.current
        withAnimation(.snappy(duration: 0.2)) { day = span == .month ? c.date(byAdding: .month, value: by, to: c.dateInterval(of: .month, for: day)!.start)! : day.adding(days: by * (span == .week ? 7 : 42)) }
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(contexts, id: \.self) { code in
                let context = code.replacingOccurrences(of: "course_", with: "courses/").replacingOccurrences(of: "group_", with: "groups/"), on = !hidden.contains(code)
                Button { var h = hidden; if on { h.insert(code) } else { h.remove(code) }; hiddenRaw = h.sorted().joined(separator: ",") } label: {
                    HStack(spacing: 10) {
                        Icon("check", size: 14).foregroundStyle(Color.ink).opacity(on ? 1 : 0)
                        if code.hasPrefix("user_") { Icon("calendar") } else { ContextMark(context: context) }
                        Text(library.name(context)).foregroundStyle(Color.ink).lineLimit(1); Spacer()
                    }.padding(.horizontal, 8).frame(width: 250, height: 32).rowHover()
                }.buttonStyle(.plain).accessibilityValue(on ? "Shown" : "Hidden")
            }
        }.padding(8).font(.geist())
    }

    // MARK: Month

    private var month: some View {
        let start = range.0, weeks = Calendar.current.dateComponents([.day], from: start, to: range.1).day! / 7, all = marks
        return VStack(spacing: 0) {
            HStack(spacing: 0) { ForEach(0..<7, id: \.self) { i in Text(start.adding(days: i).formatted(.dateTime.weekday(.abbreviated))).font(.geist(13)).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 10) } }.frame(height: 26)
            GeometryReader { frame in
                let high = frame.size.height / CGFloat(weeks), fits = max(1, Int((high - 32) / 23))
                VStack(spacing: 0) {
                    ForEach(0..<weeks, id: \.self) { w in
                        HStack(spacing: 0) {
                            ForEach(0..<7, id: \.self) { i in cell(start.adding(days: w * 7 + i), all, fits).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).overlay(alignment: .leading) { if i > 0 { Color.hairline.frame(width: 1) } } }
                        }.frame(height: high).hairline()
                    }
                }
            }.background(Color.card)
        }
    }
    private func cell(_ d: Date, _ all: [Date: [Mark]], _ fits: Int) -> some View {
        let list = all[d.midnight] ?? [], inMonth = Calendar.current.isDate(d, equalTo: day, toGranularity: .month), today = Calendar.current.isDateInToday(d), show = list.count > fits ? fits - 1 : list.count
        return VStack(alignment: .leading, spacing: 2) {
            Text("\(Calendar.current.component(.day, from: d))").font(.geist(13, today ? .medium : .regular)).foregroundStyle(today ? Color.shell : inMonth ? Color.ink : Color.faint).frame(minWidth: 22, minHeight: 22).background(today ? Color.focus : .clear, in: .circle).padding(.leading, 3)
            ForEach(list.prefix(show)) { chip($0) }
            if list.count > show { Button("\(list.count - show) more") { day = d.midnight; span = .agenda }.buttonStyle(.plain).font(.geist(12)).padding(.leading, 6) }
        }
        .padding(3).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).contentShape(.rect)
        .onTapGesture(count: 2) { editing = Edit(day: d) }
    }
    private func chip(_ m: Mark) -> some View {
        Button { open(m) } label: {
            HStack(spacing: 5) {
                if m.todo != nil { Icon("check", size: 11) } else { RoundedRectangle(cornerRadius: 1.5).fill(library.color(m.context)).frame(width: 3, height: 13) }
                Text(m.title).font(.geist(12, m.missing ? .medium : .regular)).foregroundStyle(m.missing ? Color.late : Color.ink).strikethrough(m.done).lineLimit(1)
                Spacer(minLength: 0)
                if !m.allDay { Text(m.date.formatted(.dateTime.hour(.defaultDigits(amPM: .narrow)))).font(.geist(11)).fixedSize() }
            }.padding(.horizontal, 4).frame(height: 21).background(m.todo != nil ? Color.tray : library.color(m.context).opacity(m.own ? 0 : m.done ? 0.06 : 0.16), in: .rect(cornerRadius: 5)).overlay { if m.own { RoundedRectangle(cornerRadius: 5).strokeBorder(library.color(m.context).opacity(0.6), style: .init(lineWidth: 1, dash: [3, 2])) } }.contentShape(.rect)
        }.buttonStyle(.plain).help([m.title, m.todo != nil ? "To-do" : library.name(m.context), when(m), standing(m)].filter { !$0.isEmpty }.joined(separator: "\n")).contextMenu { if let a = m.assignment { Button("Open in a new window") { opener.go(.workspace(.init(context: m.context, assignment: a.id, title: a.title)), apart: true) } } }
    }
    private func open(_ m: Mark) {
        if let t = m.todo { todo = t } else if let a = m.assignment { opener.go(.workspace(.init(context: m.context, assignment: a.id, title: a.title))) } else { editing = Edit(event: m.event, day: m.date.midnight) }
    }

    /// "Due 11:59 PM", "1:25 PM to 4:25 PM".
    private func when(_ m: Mark) -> String {
        if let a = m.assignment { return (m.own ? "Your date, " : "Due ") + ((m.own ? m.date : a.dueAt) ?? m.date).clockTime }
        if m.allDay { return "All day" }
        return m.end.map { $0 > m.date ? "\(m.date.time) to \($0.time)" : m.date.time } ?? m.date.time
    }
    private func standing(_ m: Mark) -> String {
        guard let a = m.assignment else { return "" }
        let state = m.missing ? "missing" : a.submission?.submittedAt != nil ? "submitted" : m.done ? "done" : nil
        let line = [a.pointsPossible.map { count($0, "point") }, state].compactMap { $0 }.joined(separator: ", "); return line.prefix(1).uppercased() + line.dropFirst()
    }

    // MARK: Week

    private var week: some View {
        let start = range.0, all = marks, hour: CGFloat = 46
        return VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                Color.clear.frame(width: 52, height: 1)
                ForEach(0..<7, id: \.self) { i in
                    let d = start.adding(days: i), today = Calendar.current.isDateInToday(d)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(d.formatted(.dateTime.weekday(.abbreviated).day())).font(.geist(13, today ? .medium : .regular)).foregroundStyle(today ? Color.focus : Color.second).padding(.leading, 4)
                        ForEach((all[d.midnight] ?? []).filter { $0.allDay || $0.assignment != nil }) { chip($0) }
                    }.padding(4).frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }.padding(.bottom, 4).hairline(.bottom)
            ScrollViewReader { reader in
                ScrollView {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(spacing: 0) { ForEach(0..<24, id: \.self) { h in Text(h == 0 ? "" : Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: .now)!.formatted(.dateTime.hour())).font(.geist(11)).frame(width: 52, height: hour, alignment: .top).offset(y: -7).id(h) } }
                        ForEach(0..<7, id: \.self) { i in
                            let d = start.adding(days: i), timed = (all[d.midnight] ?? []).filter { !$0.allDay && $0.assignment == nil }, lanes = lanes(timed)
                            GeometryReader { g in
                                ForEach(0..<24, id: \.self) { h in Color.hairline.frame(height: 1).offset(y: CGFloat(h) * hour) }
                                ForEach(timed) { m in
                                    let place = lanes[m.id] ?? (0, 1), wide = (g.size.width - 4) / CGFloat(place.1), long = max(1800, (m.end ?? m.date).timeIntervalSince(m.date))
                                    Button { open(m) } label: {
                                        VStack(alignment: .leading, spacing: 1) { Text(m.title).font(.geist(12, .medium)).foregroundStyle(Color.ink); Text(m.end.map { $0 > m.date ? "\(m.date.time) to \($0.time)" : m.date.time } ?? m.date.time).font(.geist(11)) }.padding(5).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                            .background(library.color(m.context).opacity(0.2), in: .rect(cornerRadius: 6)).overlay(alignment: .leading) { library.color(m.context).frame(width: 3) }.clipShape(.rect(cornerRadius: 6))
                                    }.buttonStyle(.plain).frame(width: wide - 2, height: CGFloat(long / 3600) * hour - 2).offset(x: 2 + wide * CGFloat(place.0), y: CGFloat(m.date.timeIntervalSince(m.date.midnight) / 3600) * hour)
                                }
                                if Calendar.current.isDateInToday(d) { Color.late.frame(height: 1.5).offset(y: CGFloat(Date.now.timeIntervalSince(d) / 3600) * hour) }
                            }.frame(height: hour * 24).overlay(alignment: .leading) { Color.hairline.frame(width: 1) }
                        }
                    }.padding(.top, 8)
                }.background(Color.card).onAppear { reader.scrollTo(8, anchor: .top) }
            }
        }
    }
    /// Which side-by-side slot each overlapping event takes.
    private func lanes(_ list: [Mark]) -> [String: (Int, Int)] {
        var out: [String: (Int, Int)] = [:], group: [(Mark, Int)] = [], ends: [Date] = []
        func flush() { for (m, l) in group { out[m.id] = (l, ends.count) }; group = []; ends = [] }
        for m in list.sorted(by: { $0.date < $1.date }) {
            if let last = ends.max(), last <= m.date { flush() }
            let end = max(m.end ?? m.date, m.date.addingTimeInterval(1800))
            if let free = ends.firstIndex(where: { $0 <= m.date }) { ends[free] = end; group.append((m, free)) } else { ends.append(end); group.append((m, ends.count - 1)) }
        }
        flush(); return out
    }

    // MARK: List

    private var agenda: some View {
        let all = marks, days = all.keys.filter { $0 >= range.0 && $0 < range.1 }.sorted()
        return ScrollView {
            VStack(spacing: 16) {
                if days.isEmpty { Empty("calendar", "Nothing here").frame(height: 260) }
                ForEach(days, id: \.self) { d in
                    Tray(d.formatted(.dateTime.weekday(.wide).month(.wide).day())) {
                        Rows(all[d]!) { m in
                            Button { open(m) } label: {
                                HStack(spacing: 12) { ContextMark(context: m.context, size: 20); VStack(alignment: .leading, spacing: 1) { Text(m.title).font(.geist(14, .medium)).foregroundStyle(Color.ink).lineLimit(1); Text([m.todo != nil ? "To-do" : library.name(m.context), m.event?.locationName].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: ", ")).font(.geist(13)).lineLimit(1) }; Spacer(); Ending(top: when(m), under: standing(m), tone: m.missing ? .late : .ink); if m.assignment != nil { Color.clear.frame(width: 26, height: 1) } }
                                    .padding(.horizontal, 14).frame(height: 54).rowHover(radius: 0)
                            }.buttonStyle(.plain).overlay(alignment: .trailing) { if let a = m.assignment { ApartButton { opener.go(.workspace(.init(context: m.context, assignment: a.id, title: a.title)), apart: true) }.padding(.trailing, 8) } }
                        }
                    }
                }
            }.padding(20).frame(maxWidth: 820).frame(maxWidth: .infinity)
        }
    }
}

/// Makes or changes an event of the person's own, and shows one that belongs to a course.
private struct EventEditor: View {
    @Environment(Library.self) private var library
    var event: CalendarEvent?, day: Date
    var done: () -> Void
    @State private var title = ""
    @State private var from = Date.now
    @State private var to = Date.now
    @State private var allDay = false
    @State private var place = ""
    @State private var notes = ""
    @State private var context = ""
    var body: some View {
        let group = event?.contextCode.flatMap { $0.hasPrefix("group_") ? $0 : nil } ?? (context.isEmpty ? nil : context), own = event == nil || event?.contextCode?.hasPrefix("user_") == true || event?.contextCode?.hasPrefix("group_") == true
        VStack(alignment: .leading, spacing: 12) {
            if own {
                Field(prompt: "Title", text: $title, submit: save)
                Toggle("All day", isOn: $allDay)
                DatePicker("Starts", selection: .init(get: { from }, set: { to = $0.addingTimeInterval(max(0, to.timeIntervalSince(from))); from = $0 }), displayedComponents: allDay ? .date : [.date, .hourAndMinute])
                if !allDay { DatePicker("Ends", selection: $to, in: from..., displayedComponents: [.date, .hourAndMinute]) }
                Field(prompt: "Place", text: $place)
                TextField("", text: $notes, prompt: .quiet("Notes"), axis: .vertical).labelsHidden().accessibilityLabel("Notes").textFieldStyle(.plain).lineLimit(2...6).padding(10).cardSurface()
                if event == nil, let groups = library.query(API.groups).value, !groups.isEmpty { HStack { Text("Calendar"); Spacer(); Choice(label: "Calendar", value: $context, options: [("", "Yours")] + groups.map { ("group_\($0.id)", $0.name ?? "Group") }).fixedSize() } }
                if let group { Text("Everyone in \(library.name(group.replacingOccurrences(of: "group_", with: "groups/"))) will see this.").font(.geist(13)) }
                HStack {
                    if let event { Button("Delete") { let again = form(event.contextCode); Task { if await library.change({ try await CanvasClient.shared.send("DELETE", "/api/v1/calendar_events/\(event.id)") }) { done(); library.say("Deleted “\(event.title ?? "event")”") { Task { await library.change { try await CanvasClient.shared.send("POST", "/api/v1/calendar_events", again) }; done() } } } } }.buttonStyle(QuietButton()) }
                    Spacer()
                    Button(event == nil ? "Add" : "Save", action: save).buttonStyle(InkButton()).disabled(title.isEmpty)
                }
            } else if let event {
                Text(event.title ?? "").font(.geist(17, .medium)).foregroundStyle(Color.ink)
                Text([event.contextName, when(event), event.locationName].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: "\n"))
                if let d = event.description, !d.plain.isEmpty { ScrollView { HTMLView(html: d, fits: true) }.frame(maxHeight: 260) }
            }
        }
        .padding(16).frame(width: 320).font(.geist()).foregroundStyle(Color.second)
        .onAppear {
            let base = Calendar.current.date(bySettingHour: Calendar.current.component(.hour, from: .now), minute: 0, second: 0, of: day) ?? day
            from = event?.startAt ?? base; to = event?.endAt ?? from.addingTimeInterval(3600)
            title = event?.title ?? ""; allDay = event?.allDay ?? false; place = event?.locationName ?? ""; notes = event?.description?.plain ?? ""
        }
    }
    /// "Thursday, December 24, 1:25 PM to 4:25 PM".
    private func when(_ e: CalendarEvent) -> String? {
        guard let at = e.startAt else { return nil }
        if e.allDay == true { return at.formatted(.dateTime.weekday(.wide).month(.wide).day()) }
        guard let end = e.endAt, end > at else { return at.full }
        return at.full + " to " + (Calendar.current.isDate(at, inSameDayAs: end) ? end.time : end.full)
    }
    private func form(_ code: String?) -> CanvasClient.Form {
        let start = allDay ? from.midnight : from, end = allDay ? from.midnight : to
        return (code.map { [("calendar_event[context_code]", $0)] } ?? []) + [("calendar_event[title]", title), ("calendar_event[start_at]", start.ISO8601Format()), ("calendar_event[end_at]", end.ISO8601Format()), ("calendar_event[location_name]", place), ("calendar_event[description]", notes.escapedHTML.replacingOccurrences(of: "\n", with: "<br>"))]
    }
    private func save() {
        guard !title.isEmpty else { return }
        let me = library.query(API.me).value?.id ?? 0
        Task {
            let ok = await library.change {
                if let event { try await CanvasClient.shared.send("PUT", "/api/v1/calendar_events/\(event.id)", form(nil)) }
                else { try await CanvasClient.shared.send("POST", "/api/v1/calendar_events", form(context.isEmpty ? "user_\(me)" : context)) }
            }
            if ok { done() }
        }
    }
}
