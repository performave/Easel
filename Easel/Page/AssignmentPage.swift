import SwiftUI

/// One assignment: what Canvas says about it, then whatever matters most at this point,
/// then everything else on the same page in the order it is likely to be wanted.
struct AssignmentPage: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var workspace: Workspace
    var narrow: Bool
    @State private var picking = false
    private var course: Int { workspace.course ?? 0 }
    private var id: Int { workspace.assignment ?? 0 }
    private var key: String { workspace.id }

    var body: some View {
        let query = library.query(API.assignment(course, id)), own = library.query(API.submission(course, id)), a = query.value
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 20) {
                    PageTitle(a?.title ?? workspace.title, library.name(workspace.context))
                    if let a { FactGrid(facts: facts(a, own.value ?? a.submission), narrow: narrow).popover(isPresented: $picking) { DatePick(start: library.desk.date(course, id)) { library.desk.setDate($0, course, id); picking = false } } }
                }
                if let a {
                    let s = own.value ?? a.submission, graded = s?.grade != nil || s?.excused == true
                    if graded, let s { Feedback(assignment: a, submission: s, context: workspace.context) }
                    if graded { rubric(a, s) }
                    Work(workspace: workspace, assignment: a, submission: s)
                    instructions(a)
                    FileTiles(workspace: workspace, reviews: a.peerReviews == true)
                    if !graded { rubric(a, s); if s?.isIn == true || s?.submissionComments?.isEmpty == false || !a.takesNothing { Part("Comments") { Comments(assignment: a, submission: s, context: workspace.context) } } }
                } else if let error = query.error, !query.loading { Empty(error == .refused ? "lock" : "cloud", error.localizedDescription) { Task { await query.refresh() } } }
                else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 160) }
            }
            .padding(EdgeInsets(top: 28, leading: narrow ? 24 : 32, bottom: 72, trailing: narrow ? 24 : 32))
            .frame(maxWidth: 744).frame(maxWidth: .infinity)
        }
        .onDisappear { library.desk.see(key) }
        .task(id: key) {
            library.desk.see(key)
            async let one: Void = query.load(maxAge: 30), two: Void = own.load(maxAge: 30), three: Void = library.query(API.assignmentGroups(course)).load(maxAge: 600)
            _ = await (one, two, three)
            if query.value?.takes("online_quiz") == true, let quiz = query.value?.quizId { await library.query(API.quiz(course, quiz)).load(maxAge: 300) }
            if let g = query.value?.group(library) { await library.query(API.people("groups/\(g.id)")).load(maxAge: 900) }
            await Materials.of(workspace).gather(workspace, library)
            await library.query(API.allFiles(workspace.context)).load(maxAge: 1800)
        }
    }

    @ViewBuilder private func rubric(_ a: Assignment, _ s: Submission?) -> some View {
        if let rubric = a.rubric, !rubric.isEmpty { Part(title: "Rubric") { Text(RubricList.total(rubric)) } content: { RubricList(rubric: rubric, marks: s?.rubricAssessment) } }
    }
    @ViewBuilder private func instructions(_ a: Assignment) -> some View {
        if a.lockedForUser == true, (a.description ?? "").isEmpty { Part("Instructions") { Text(a.lockExplanation?.plain ?? "These are locked.").foregroundStyle(Color.ink) } }
        else if let html = a.description, !html.plain.isEmpty || html.contains("<img") || html.contains("<iframe") {
            Part("Instructions") { HTMLView(html: html, source: .init(kind: .assignment, context: workspace.context, ref: String(id), title: a.title), fits: true) }
        } else { Part("Instructions") { Text("Your instructor didn’t add any.") } }
    }

    private func facts(_ a: Assignment, _ s: Submission?) -> [Fact] {
        var out: [Fact] = []
        let sent = s?.submittedAt != nil, graded = s?.grade != nil || s?.excused == true, own = library.desk.date(course, id)
        // When it is due, and how long that leaves.
        if let due = a.dueAt {
            let shutNote = sent || graded ? a.lockAt.map { $0 < .now ? "Closed \($0.dueShort)" : "Available until \($0.dueShort)" } : nil
            out.append(Fact(name: "Due", value: due.dueShort, note: shutNote ?? (s?.isIn == true ? "" : s?.missing == true ? "Missing, \(due.left.lowerDay)" : due.left), tone: s?.isIn != true && due < .now ? .late : .ink))
        } else if let own { out.append(Fact(name: "Your date", value: own.dueShort, note: "No due date in Canvas", act: { picking = true })) }
        else if s?.isIn != true { out.append(Fact(name: "Due", value: "Set a date", note: "None in Canvas", act: { picking = true })) }
        else { out.append(Fact(name: "Due", value: "No due date")) }
        let used = a.attemptsUsed(s)
        if let when = s?.submittedAt { out.append(Fact(name: "Submitted", value: when.dueShort, note: s?.late == true ? [s?.lateBy.map { "\($0) late" } ?? "Late", used].compactMap { $0 }.joined(separator: ", ") : used ?? "Attempt \(s?.attempt ?? 1)", tone: s?.late == true ? .soon : .ink)) }
        if graded, let when = s?.gradedAt { out.append(Fact(name: "Graded", value: when.dueShort, note: grader(s).map { "By \($0)" } ?? "")) }
        if let open = a.unlockAt, open > .now { out.append(Fact(name: "Opens", value: open.dueShort, note: open.left)) }
        if !sent, !graded, let lock = a.lockAt { out.append(Fact(name: lock < .now ? "Closed" : "Available until", value: lock.dueShort, note: lock < .now ? "" : lock.left)) }
        if let p = a.pointsPossible, a.gradingType != "not_graded" { out.append(Fact(name: "Points", value: p.points, note: a.omitFromFinalGrade == true ? "Doesn’t count in your grade" : a.weight(library) ?? "")) }
        let quiz = a.takes("online_quiz") ? a.quizId.flatMap { library.query(API.quiz(course, $0)).value } : nil
        if let quiz {
            out.append(Fact(name: "Questions", value: quiz.questionCount.map(String.init) ?? "Not shown", note: quiz.timeLimit.map { "\(count($0, "minute")) to finish" } ?? "No time limit"))
            if !sent, !graded { let n = quiz.allowedAttempts ?? 1; out.append(Fact(name: "Attempts", value: n < 0 ? "Unlimited" : "\(s?.attempt ?? 0) of \(n) used")) }
        } else if !sent, !graded { out.append(Fact(name: "Submit", value: a.how, note: used ?? (a.takesFiles ? "Unlimited attempts" : ""))) }
        if a.groupCategoryId != nil, library.query(API.groups).value != nil {
            if let g = a.group(library) {
                let me = library.query(API.me).value?.id, with = (library.query(API.people("groups/\(g.id)")).value ?? []).filter { $0.id != me }.map(\.label)
                out.append(Fact(name: "Group", value: g.name ?? "Your group", note: with.isEmpty ? "" : "With " + with.formatted()))
            } else { out.append(Fact(name: "Group", value: "You’re not in one yet", tone: .soon)) }
        }
        return out
    }
    private func grader(_ s: Submission?) -> String? {
        guard let id = s?.graderId, id > 0 else { return nil }
        return library.course(course)?.teachers?.first { $0.id == id }?.label ?? s?.submissionComments?.first { $0.authorId == id }?.authorName
    }
}

extension Assignment {
    /// The person's group for this, when it is group work and they have one.
    @MainActor func group(_ library: Library) -> StudentGroup? { groupCategoryId.flatMap { c in library.query(API.groups).value?.first { $0.groupCategoryId == c } } }
    /// "Lab reports, 60% of grade"
    @MainActor func weight(_ library: Library) -> String? {
        guard let c = courseId, let g = library.query(API.assignmentGroups(c)).value?.first(where: { $0.id == assignmentGroupId || $0.assignments?.contains { $0.id == id } == true }), let name = g.name else { return nil }
        return library.course(c)?.applyAssignmentGroupWeights == true && (g.groupWeight ?? 0) > 0 ? "\(name), \(g.groupWeight!.points)% of grade" : name
    }
    /// "1 of 3 attempts used". Nil when Canvas sets no limit.
    func attemptsUsed(_ s: Submission?) -> String? {
        guard let n = allowedAttempts, n > 0 else { return nil }
        return "\(s?.attempt ?? 0) of \(count(n + (s?.extraAttempts ?? 0), "attempt")) used"
    }
    /// What Canvas takes for this: "A pdf or docx file or text".
    var how: String {
        let file = allowedExtensions?.isEmpty == false ? "A " + allowedExtensions!.map { $0.replacingOccurrences(of: ".", with: "").uppercased() }.formatted(.list(type: .or)) : "A file"
        let names = ["online_upload": file, "online_text_entry": "text", "online_url": "a link", "media_recording": "a recording", "student_annotation": "an annotated file", "external_tool": "in another tool", "online_quiz": "a quiz", "discussion_topic": "a discussion post", "on_paper": "on paper"]
        let all = ["online_upload", "online_text_entry", "online_url", "media_recording", "student_annotation", "external_tool", "online_quiz", "discussion_topic", "on_paper"].filter { takes($0) }.compactMap { names[$0] }
        guard !all.isEmpty else { return "Nothing to submit" }
        let line = all.formatted(.list(type: .or)); return line.prefix(1).uppercased() + line.dropFirst()
    }
    /// Whether the work itself goes to Canvas from here, so attempts mean something.
    var takesFiles: Bool { ["online_upload", "online_text_entry", "online_url", "media_recording", "student_annotation"].contains { takes($0) } }
    /// Whether a draft written in Easel can become the submission.
    var takesDraft: Bool { takes("online_text_entry") || takes("online_upload") && (allowedExtensions?.isEmpty != false || allowedExtensions!.contains { $0.lowercased().contains("pdf") }) }
}
extension Submission {
    var lateBy: String? { (secondsLate ?? 0) >= 60 ? Date.now.addingTimeInterval(-Double(secondsLate!)).late : nil }
}

// MARK: Files

/// Everything the assignment depends on, wherever in the course it was found.
struct FileTiles: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var workspace: Workspace
    var reviews: Bool
    @State private var adding = false
    private var finder: Materials { Materials.of(workspace) }
    private var pinKey: String { workspace.id }

    var body: some View {
        let all = groups, hidden = library.desk.hidden(pinKey).count
        Part(title: "Files") {
            HStack(spacing: 8) {
                if finder.loading { ProgressView().controlSize(.mini) }
                if hidden > 0 { Button("Show \(hidden) hidden") { library.desk.unhide(pinKey) }.buttonStyle(.plain).foregroundStyle(Color.focus) }
                Button { adding = true } label: { HStack(spacing: 5) { Icon("plus", size: 14); Text("Add") } }.buttonStyle(QuietButton(height: 28)).popover(isPresented: $adding, arrowEdge: .bottom) { AddMaterial(workspace: workspace, shown: $adding) }
            }
        } content: {
            if all.isEmpty, !reviews, !finder.loading { Text("No related files found in this course.").fixedSize(horizontal: false, vertical: true) }
            if reviews { grid([.init(kind: .reviews, context: workspace.context, ref: String(workspace.assignment ?? 0), title: "Peer reviews")]) }
            ForEach(all) { g in
                VStack(alignment: .leading, spacing: 6) {
                    if all.count > 1 { Text(g.name).font(.geist(13)).lineLimit(1).accessibilityAddTraits(.isHeader) }
                    grid(g.items)
                }
            }
        }
    }
    private func grid(_ items: [Item]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 236), spacing: 8)], spacing: 8) { ForEach(items) { item in Tile(item: item, workspace: workspace) } }
    }
    private var groups: [Materials.Group] { finder.shown(workspace, library) }

    private struct Tile: View {
        @Environment(Library.self) private var library
        @Environment(Opener.self) private var opener
        var item: Item, workspace: Workspace
        var body: some View {
            let open = opener.columns(workspace).contains(item), front = open && opener.current == item.id, away = library.isApart(item)
            Button { if away { opener.openWindow(.item(item)) } else { opener.open(item) } } label: {
                HStack(spacing: 12) {
                    Icon(item.icon, size: 20, tint: library.color(workspace.context), strength: 0.5).foregroundStyle(Color.ink)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(.geist(14, .medium)).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle)
                        Text(away ? "In its own window" : open ? "Open beside" : item.about(library)).font(.geist(13)).foregroundStyle(away || open ? Color.focus : Color.second).lineLimit(1)
                    }
                    Spacer(minLength: 30)
                }
                .padding(.leading, 12).frame(maxWidth: .infinity, minHeight: 54, alignment: .leading).rowHover(front, radius: 10)
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.ring) }
            }
            .buttonStyle(.plain).help(item.title)
            .overlay(alignment: .trailing) { ApartButton { opener.open(item, apart: true) }.padding(.trailing, 8) }
            .contextMenu {
                Button("Open beside") { opener.open(item, apart: false) }
                Button("Open in a new window") { opener.open(item, apart: true) }
                if item.kind != .reviews {
                    Divider()
                    let kept = library.desk.isPinned(item, workspace.context)
                    Button(kept ? "Stop keeping for this course" : "Keep for every assignment in this course") { library.desk.pin(item, workspace.context, !kept) }
                    if library.desk.isPinned(item, workspace.id) { Button("Remove") { library.desk.pin(item, workspace.id, false) } } else { Button("Hide") { library.desk.hide(item, workspace.id) } }
                }
            }
        }
    }
}

extension Materials {
    /// What was found, with what the person added first and what they hid left out.
    func shown(_ w: Workspace, _ library: Library) -> [Group] {
        let hidden = library.desk.hidden(w.id), pins = library.desk.pins(w.id), always = library.desk.pins(w.context)
        var all = [Group(name: "Added by you", items: pins + always.filter { !pins.contains($0) })] + groups.map { g in .init(name: g.name, items: g.items.filter { !pins.contains($0) && !always.contains($0) }) }
        for i in all.indices { all[i].items.removeAll { hidden.contains($0.id) } }
        return all.filter { !$0.items.isEmpty }
    }
}

extension Item {
    /// "PDF, 240 KB", "Page, edited Sep 3": what it is, and what else Canvas has said about it so far.
    @MainActor func about(_ library: Library) -> String {
        switch kind {
        case .file:
            let f = library.query(API.allFiles(context)).value?.first { $0.id == number } ?? library.query(API.file(number)).value, type = ((f?.label ?? title) as NSString).pathExtension.uppercased()
            return [type.isEmpty ? "File" : type, f?.size.map { $0.formatted(.byteCount(style: .file)) }].compactMap { $0 }.joined(separator: ", ")
        case .page: return ["Page", library.query(API.pages(context)).value?.first { $0.url == ref }?.updatedAt.map { "edited \($0.formatted(.dateTime.month(.abbreviated).day()))" }].compactMap { $0 }.joined(separator: ", ")
        case .topic: return "Discussion"
        case .quiz: return "Quiz"
        case .assignment: return "Assignment"
        case .reviews: return "Read and score your classmates’ work"
        case .web: let host = URL(string: ref)?.host()?.replacingOccurrences(of: "www.", with: "") ?? "Link"; return host.contains("youtu") ? "YouTube" : host
        default: return ""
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
