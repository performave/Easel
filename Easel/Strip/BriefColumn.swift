import SwiftUI

/// The first column of an assignment: when, how, how much, and everything it needs.
struct BriefColumn: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var workspace: Workspace
    @State private var adding = false
    @State private var picking = false
    private var finder: Materials { Materials.of(workspace) }
    private var course: Int { workspace.course ?? 0 }
    private var id: Int { workspace.assignment ?? 0 }
    private var pinKey: String { workspace.id }

    var body: some View {
        let query = library.query(API.assignment(course, id)), a = query.value
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 14) {
                    Text(a?.title ?? workspace.title).font(.geist(21, .medium)).tracking(-0.3).foregroundStyle(Color.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    if let a { facts(a) } else if let error = query.error { Text(error.localizedDescription) } else { ProgressView().controlSize(.small) }
                    if let a { actions(a) }
                }
                .padding(EdgeInsets(top: 20, leading: 18, bottom: 12, trailing: 14))
                VStack(alignment: .leading, spacing: 0) {
                    if let html = a?.description, !html.plain.isEmpty || html.contains("<img") || html.contains("<iframe") {
                        MaterialRow(item: instructions, workspace: workspace)
                    }
                    if let a, a.peerReviews == true { MaterialRow(item: .init(kind: .reviews, context: workspace.context, ref: String(id), title: "Peer reviews"), icon: "people", workspace: workspace) }
                    if a?.rubric?.isEmpty == false { MaterialRow(item: .init(kind: .rubric, context: workspace.context, ref: String(id), title: "Rubric"), workspace: workspace) }
                    ForEach(groups) { group in
                        heading(group.name)
                        ForEach(group.items) { MaterialRow(item: $0, workspace: workspace, hide: { library.desk.hide($0, pinKey) }) }
                    }
                    if finder.loading { ProgressView().controlSize(.small).padding(12) }
                    heading("Yours")
                    if a == nil || a!.takes("online_upload") || a!.takes("online_text_entry") || a!.takesNothing { MaterialRow(item: draft, workspace: workspace) }
                    // Work done on paper has no submission to look at until someone grades it.
                    if a?.takesNothing != true || a?.submission?.grade != nil { MaterialRow(item: submission, workspace: workspace) }
                    Button { adding = true } label: { HStack(spacing: 10) { Icon("plus", size: 18); Text("Add something"); Spacer() }.padding(.horizontal, 10).frame(height: 34).rowHover() }
                        .buttonStyle(.plain)
                        .popover(isPresented: $adding, arrowEdge: .trailing) { AddMaterial(workspace: workspace, shown: $adding) }
                    if !library.desk.hidden(pinKey).isEmpty {
                        Button { library.desk.unhide(pinKey) } label: { HStack(spacing: 10) { Icon("eye", size: 18); Text("Show \(count(library.desk.hidden(pinKey).count, "hidden item"))"); Spacer() }.padding(.horizontal, 10).frame(height: 34).rowHover() }.buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8).padding(.bottom, 16)
            }
        }
        .task { await query.load(maxAge: 60); await finder.gather(workspace, library) }
    }

    private var instructions: Item { .init(kind: .assignment, context: workspace.context, ref: String(id), title: "Instructions") }
    private var submission: Item { .init(kind: .submission, context: workspace.context, ref: String(id), title: "Submission") }
    private var draft: Item { .init(kind: .draft, context: workspace.context, ref: String(id), title: "Draft") }

    private var groups: [Materials.Group] {
        let hidden = library.desk.hidden(pinKey), pins = library.desk.pins(pinKey), always = library.desk.pins(workspace.context)
        var all = [Materials.Group(name: "Added by you", items: pins + always.filter { !pins.contains($0) })] + finder.groups.map { g in .init(name: g.name, items: g.items.filter { !pins.contains($0) && !always.contains($0) }) }
        for i in all.indices { all[i].items.removeAll { hidden.contains($0.id) } }
        return all.filter { !$0.items.isEmpty }
    }

    private func heading(_ t: String) -> some View { Text(t).font(.geist(13)).padding(EdgeInsets(top: 14, leading: 10, bottom: 4, trailing: 8)).lineLimit(1).accessibilityAddTraits(.isHeader) }

    private func facts(_ a: Assignment) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 6) {
            GridRow {
                Text("Due")
                if let due = a.dueAt { Text(due.dueFull).foregroundStyle(a.submission?.isIn != true && due < .now ? Color.late : Color.ink) } else {
                    Button(library.desk.date(course, id)?.dueFull ?? "Set date") { picking = true }.buttonStyle(.plain).foregroundStyle(Color.focus)
                        .popover(isPresented: $picking) { DatePick(start: library.desk.date(course, id)) { library.desk.setDate($0, course, id); picking = false } }
                }
            }
            GridRow { Text("Hand in"); Text(how(a)).foregroundStyle(Color.ink) }
            if a.groupCategoryId != nil, library.query(API.groups).value != nil {
                GridRow {
                    Text("Group")
                    if let g = a.group(library) {
                        let me = library.query(API.me).value?.id, with = (library.query(API.people("groups/\(g.id)")).value ?? []).filter { $0.id != me }.map(\.label)
                        Text((g.name ?? "Your group") + (with.isEmpty ? "" : ", with " + with.formatted())).foregroundStyle(Color.ink).task { await library.query(API.people("groups/\(g.id)")).load(maxAge: 900) }
                    } else { Text("You’re not in one yet").foregroundStyle(Color.soon) }
                }
            }
            if let n = a.allowedAttempts, n > 0 { GridRow { Text("Attempts"); Text("\(max(0, n + (a.submission?.extraAttempts ?? 0) - (a.submission?.attempt ?? 0))) of \(n) left").foregroundStyle(Color.ink) } }
            if let p = a.pointsPossible { GridRow { Text("Points"); Text(p.points).foregroundStyle(Color.ink) } }
            if let lock = a.lockAt, lock > .now || a.submission?.submittedAt != nil { GridRow { Text(lock < .now ? "Closed" : "Closes"); Text(lock.dueFull).foregroundStyle(Color.ink) } }
            if let open = a.unlockAt, open > .now { GridRow { Text("Opens"); Text(open.full).foregroundStyle(Color.ink) } }
            if let s = a.submission, s.isIn { GridRow { Text(s.grade != nil ? "Grade" : "Status"); Text(s.grade != nil ? gradeText(a, s) : s.late == true ? "Handed in late" : "Handed in").foregroundStyle(s.late == true ? Color.soon : Color.done) } }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func how(_ a: Assignment) -> String {
        let names = ["online_text_entry": "Text", "online_upload": "File", "online_url": "Link", "media_recording": "Recording", "student_annotation": "Annotation", "external_tool": "In another tool", "online_quiz": "Quiz", "discussion_topic": "Discussion", "on_paper": "On paper", "none": "Nothing to hand in", "not_graded": "Nothing to hand in"]
        let all = (a.submissionTypes ?? []).compactMap { names[$0] }
        return all.isEmpty ? "Nothing to hand in" : all.formatted(.list(type: .or))
    }

    @ViewBuilder private func actions(_ a: Assignment) -> some View {
        if a.takes("online_quiz"), let quiz = a.quizId { button("Open quiz") { opener.open(.init(kind: .quiz, context: workspace.context, ref: String(quiz), title: a.title), apart: false) } }
        else if a.takes("discussion_topic"), let topic = a.discussionTopic { button("Open discussion") { opener.open(.init(kind: .topic, context: workspace.context, ref: String(topic.id), title: a.title), apart: false) } }
        else if a.takes("external_tool") { button("Open tool") { opener.open(.web(a.htmlUrl ?? "\(origin(library.domain))/courses/\(course)/assignments/\(id)", a.title), apart: false) } }
        else if !a.takesNothing, a.submission?.submittedAt == nil, let why = a.shut(a.submission) { ShutNote(assignment: a, course: course, why: why) }
        else if !a.takesNothing { button(a.submission?.submittedAt == nil ? "Hand in" : "View submission") { opener.open(submission, apart: false) } }
    }
    private func button(_ t: String, _ act: @escaping () -> Void) -> some View { Button(action: act) { Text(t).frame(maxWidth: .infinity) }.buttonStyle(InkButton()) }
}

/// A thing you can open beside the list. Tinted when it is open; the window mark says it has its own.
struct MaterialRow: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var item: Item
    var title: String?
    var icon: String?
    var workspace: Workspace
    var hide: ((Item) -> Void)?
    @State private var over = false

    var body: some View {
        let open = opener.columns(workspace).contains(item), away = library.isApart(item)
        Button { if away { opener.openWindow(.item(item)) } else { opener.open(item, from: nil) } } label: {
            HStack(spacing: 10) {
                Icon(icon ?? item.icon, size: 18, tint: library.color(workspace.context), strength: 0.5).foregroundStyle(Color.ink)
                Text(title ?? item.title).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if away { Icon("openOutside", size: 14) }
            }
            .padding(.horizontal, 10).frame(height: 34).rowHover(open)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if over, !away { IconButton("openOutside", "Open in its own window", size: 28) { opener.open(item, apart: true) }.background(Color.card, in: .rect(cornerRadius: 7)).padding(.trailing, 3) }
        }
        .onHover { over = $0 }
        .help(title ?? item.title)
        .accessibilityValue(away ? "In its own window" : open ? "Open" : "")
        .contextMenu {
            Button("Open in its own window") { opener.open(item, apart: true) }
            if workspace.isWork, ![.submission, .draft, .assignment].contains(item.kind) {
                let pinned = library.desk.isPinned(item, workspace.context)
                Button(pinned ? "Stop keeping for this course" : "Keep for every assignment in this course") { library.desk.pin(item, workspace.context, !pinned) }
                if library.desk.isPinned(item, workspace.id) { Button("Remove") { library.desk.pin(item, workspace.id, false) } } else if let hide { Button("Hide") { hide(item) } }
            }
        }
    }
}

/// Anything in the course, or a link from anywhere, added by hand.
private struct AddMaterial: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var workspace: Workspace
    @Binding var shown: Bool
    @State private var text = ""
    var body: some View {
        VStack(spacing: 10) {
            Field(prompt: "Search the course or paste a link", text: $text, icon: "search") { if let first = found.first { add(first) } }
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(found) { item in
                        Button { add(item) } label: { HStack(spacing: 10) { Icon(item.icon); Text(item.title).foregroundStyle(Color.ink).lineLimit(1); Spacer() }.padding(.horizontal, 8).frame(height: 32).rowHover() }.buttonStyle(.plain)
                    }
                }
            }.frame(height: 280)
        }.padding(12).frame(width: 340).font(.geist()).foregroundStyle(Color.second)
    }
    private var found: [Item] {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("http"), let item = CanvasLink.item(t, title: "", domain: library.domain) { return [item] }
        let course = workspace.course ?? 0
        let all = (library.query(API.modules(course)).value ?? []).flatMap { $0.items ?? [] }.compactMap { Materials.item($0, workspace.context, library.domain) } + (library.query(API.pages(workspace.context)).value ?? []).map { .page($0.url ?? "", $0.title ?? "Page", in: workspace.context) }
        var seen: Set<String> = []
        return Array(all.filter { $0.kind != .assignment && (t.isEmpty || $0.title.localizedCaseInsensitiveContains(t)) && seen.insert($0.id).inserted }.prefix(80))
    }
    private func add(_ item: Item) { library.desk.pin(item, workspace.id, true); opener.open(item, apart: false); shown = false }
}
