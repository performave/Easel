import SwiftUI
import UniformTypeIdentifiers

/// Handing in, what was handed in, the grade, the rubric and the comments.
struct SubmissionDoc: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var item: Item
    private var kind: String { get { library.desk.words(key + "/kind").wrappedValue } nonmutating set { library.desk.words(key + "/kind").wrappedValue = newValue } }
    private var going: HandIn { .on(key) }
    private var key: String { "\(item.context)/\(item.ref)" }
    private var files: [URL] { get { library.desk.files(key).wrappedValue } nonmutating set { library.desk.files(key).wrappedValue = newValue } }
    private var link: String { get { library.desk.words(key + "/link").wrappedValue } nonmutating set { library.desk.words(key + "/link").wrappedValue = newValue } }
    private var note: String { get { library.desk.words(key + "/note").wrappedValue } nonmutating set { library.desk.words(key + "/note").wrappedValue = newValue } }
    @State private var again = false
    @State private var asking = false
    private var sending: Bool { going.sending }
    @State private var toGroup = false
    @State private var over = false
    private var comment: String { get { library.desk.words(key + "/comment").wrappedValue } nonmutating set { library.desk.words(key + "/comment").wrappedValue = newValue } }
    private var draftText: NSAttributedString { library.desk.writing(key).text }

    private var course: Int { item.course ?? 0 }
    private var assignment: Query<Assignment> { library.query(API.assignment(course, item.number)) }
    private var submission: Query<Submission> { library.query(API.submission(course, item.number)) }
    private var path: String { "/api/v1/courses/\(course)/assignments/\(item.number)" }

    var body: some View {
        Loaded(assignment) { a in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    let s = submission.value
                    status(a, s)
                    if let s, s.submittedAt != nil { handed(a, s) }
                    if s?.submittedAt == nil || again || sending {
                        if canSubmit(a, s) { form(a, s) }
                        else if !kinds(a).isEmpty, let why = a.shut(s) { ShutNote(assignment: a, course: course, why: why) }
                    }
                    if let rubric = a.rubric, !rubric.isEmpty { RubricCard(rubric: rubric, marks: s?.rubricAssessment) { opener.open(.init(kind: .rubric, context: item.context, ref: item.ref, title: "Rubric"), from: item, apart: false) } }
                    comments(a, s)
                }.padding(20)
            }
        }
        .onDisappear { library.desk.see(key) }
        .task { library.desk.see(key); await assignment.load(maxAge: 30); await submission.load(maxAge: 30)
            if let a = assignment.value {
                if !kinds(a).contains(where: { $0.0 == kind }), let first = kinds(a).first?.0 { kind = first }
                if let g = a.group(library) { await library.query(API.people("groups/\(g.id)")).load(maxAge: 900) }
            }
        }
    }

    // MARK: Where it stands

    private func status(_ a: Assignment, _ s: Submission?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                if let s, s.grade != nil || s.excused == true {
                    Text(gradeText(a, s)).font(.geist(28, .medium)).foregroundStyle(Color.ink)
                    if a.gradingType == "points" || a.gradingType == nil, let score = s.score, let p = a.pointsPossible, p > 0 { Text((score / p).formatted(.percent.precision(.fractionLength(0...1)))).font(.geist(16)) }
                } else { Text(s?.submittedAt != nil ? "Handed in" : a.takesNothing ? "Nothing to hand in here" : "Not handed in yet").font(.geist(20, .medium)).foregroundStyle(Color.ink) }
                Spacer()
                if s?.late == true { Text("Late").font(.geist(13, .medium)).foregroundStyle(Color.soon) }
                if s?.missing == true { Text("Missing").font(.geist(13, .medium)).foregroundStyle(Color.late) }
            }
            if let cut = s?.pointsDeducted, cut > 0 { Text("\(cut.points) taken off for being late") }
            if let when = s?.submittedAt { Text(when.full + ((s?.attempt ?? 1) > 1 ? ", attempt \(s!.attempt!)" : "")) }
            if let stats = a.scoreStatistics, let mean = stats.mean, let low = stats.min, let high = stats.max { Text("Class average \(mean.points), from \(low.points) to \(high.points)") }
            if let limit = a.allowedAttempts, limit > 0 { Text("\(count(max(0, limit + (s?.extraAttempts ?? 0) - (s?.attempt ?? 0)), "attempt")) left") }
        }
    }

    private func canSubmit(_ a: Assignment, _ s: Submission?) -> Bool {
        !kinds(a).isEmpty && s?.excused != true && a.shut(s) == nil
    }

    @ViewBuilder private func handed(_ a: Assignment, _ s: Submission) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            attempt(s)
            let older = (s.submissionHistory ?? []).filter { $0.submittedAt != nil && $0.attempt != s.attempt }.sorted { ($0.attempt ?? 0) > ($1.attempt ?? 0) }
            if !older.isEmpty { DisclosureGroup("Earlier attempts") { ForEach(older, id: \.attempt) { o in VStack(alignment: .leading, spacing: 8) { Text("Attempt \(o.attempt ?? 0), \(o.submittedAt?.full ?? "")").font(.geist(13)); attempt(o) }.padding(.top, 10) } } }
            HStack {
                if s.gradedAt != nil, let view = s.previewUrl { Button("See marked-up copy") { opener.open(.web(view, "\(a.title), marked"), from: item, apart: false) }.buttonStyle(QuietButton()) }
                if canSubmit(a, s), !again { Button("Replace what you handed in") { again = true }.buttonStyle(QuietButton()) }
            }
        }
    }
    @ViewBuilder private func attempt(_ s: Submission) -> some View {
        ForEach(s.attachments ?? []) { f in fileRow(f) }
        if let url = s.url, s.submissionType == "online_url" { Button { opener.open(.web(url, url), from: item) } label: { HStack { Icon("link"); Text(url).lineLimit(1).foregroundStyle(Color.focus) } }.buttonStyle(.plain) }
        if let body = s.body, s.submissionType == "online_text_entry" { HTMLView(html: body, source: item, fits: true).padding(14).cardSurface() }
    }
    private func fileRow(_ f: CanvasFile) -> some View {
        let i = Item.file(f.id, f.label, in: item.context)
        return Button { opener.open(i, from: item) } label: { HStack(spacing: 10) { Icon(i.icon); Text(f.label).foregroundStyle(Color.ink).lineLimit(1); Spacer(); if let n = f.size { Text(n.formatted(.byteCount(style: .file))).font(.geist(13)) } }.padding(.horizontal, 12).frame(height: 40).contentShape(.rect).cardSurface() }.buttonStyle(.plain)
    }

    // MARK: Handing in

    private func kinds(_ a: Assignment) -> [(String, String)] {
        [("online_upload", "File"), ("online_text_entry", "Text"), ("online_url", "Link"), ("media_recording", "Recording"), ("student_annotation", "Annotation")].filter { a.takes($0.0) }
    }
    private func ready(_ a: Assignment) -> Bool {
        switch kind {
        case "online_upload": !files.isEmpty
        case "online_text_entry": draftText.length > 0
        case "online_url": URL(string: address)?.host() != nil
        default: false
        }
    }
    private var address: String { let t = link.trimmingCharacters(in: .whitespaces); return t.contains("://") || t.isEmpty ? t : "https://" + t }

    @ViewBuilder private func form(_ a: Assignment, _ s: Submission?) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if a.groupCategoryId != nil, library.query(API.groups).value != nil, a.group(library) == nil { PageNote("You’re not in a group for this yet. Ask your instructor before handing in.").clipShape(.rect(cornerRadius: 8)) }
            if s?.submittedAt != nil { Text("This becomes attempt \((s?.attempt ?? 1) + 1). Your instructor can still open the earlier one." + (kind == "online_upload" ? " Attach every file, not just the changed one." : "")).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true) }
            if kinds(a).count > 1 { Segments(value: library.desk.words(key + "/kind"), options: kinds(a)) }
            switch kind {
            case "online_upload":
                VStack(spacing: 1) {
                    ForEach(files, id: \.self) { f in
                        HStack(spacing: 10) { Icon("page"); Text(f.lastPathComponent).foregroundStyle(Color.ink).lineLimit(1); Spacer()
                            if let p = going.progress[f] { if p < 1 { ProgressView(value: p).frame(width: 90) }; Text(p < 1 ? p.formatted(.percent.precision(.fractionLength(0))) : "Uploaded").font(.geist(13)).monospacedDigit() }
                            else { if let n = (try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize { Text(n.formatted(.byteCount(style: .file))).font(.geist(13)) }; IconButton("close", "Remove \(f.lastPathComponent)", size: 26) { files.removeAll { $0 == f } } } }.padding(.leading, 12).padding(.trailing, 6).frame(height: 40)
                    }
                    Button { pick(many: true, types: a.allowedExtensions ?? []) { add($0, a) } } label: {
                        VStack(spacing: 6) {
                            Icon("importFile", size: 24).foregroundStyle(Color.ink)
                            Text(files.isEmpty ? "Drop files or choose them" : "Add more").foregroundStyle(Color.ink)
                            if let kinds = a.allowedExtensions, !kinds.isEmpty { Text(kinds.joined(separator: ", ")).font(.geist(13)) }
                        }.frame(maxWidth: .infinity).padding(.vertical, 22).contentShape(.rect)
                    }.buttonStyle(.plain)
                }
                .background(over ? Color.focus.opacity(0.1) : Color.card, in: .rect(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(over ? Color.focus : Color.ring, style: .init(lineWidth: over ? 2 : 1)) }
                .dropDestination(for: URL.self) { urls, _ in add(urls, a); return true } isTargeted: { over = $0 }
            case "online_text_entry":
                RichEditor(text: Bindable(library.desk.writing(key)).text).frame(minHeight: 260).cardSurface(10)
            case "online_url": Field(prompt: "https://", text: library.desk.words(key + "/link"), icon: "link")
            default: Button("Continue on Canvas") { opener.open(.web("\(origin(library.domain))/\(item.context)/assignments/\(item.ref)", item.title), from: item, apart: false) }.buttonStyle(QuietButton())
            }
            if ["online_upload", "online_text_entry", "online_url"].contains(kind) {
                Field(prompt: "Comment for your instructor", text: library.desk.words(key + "/note"))
                if let t = going.trouble, !sending { Text(t).foregroundStyle(Color.late).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    if again { Button("Cancel") { again = false }.buttonStyle(QuietButton()) }
                    Spacer()
                    if sending { ProgressView().controlSize(.small) }
                    Button(sending ? "Handing in" : going.trouble != nil ? "Try again" : "Hand in") { asking = true }.buttonStyle(InkButton()).disabled(!ready(a) || sending)
                }
                .confirmationDialog("Hand in \(a.title)?", isPresented: $asking) { Button("Hand in") { send(a) } } message: { Text(what(a, s)) }
            }
        }
    }
    private func what(_ a: Assignment, _ s: Submission?) -> String {
        let thing = kind == "online_upload" ? files.map(\.lastPathComponent).formatted() : kind == "online_url" ? address : Self.gist(draftText)
        return ([thing] + a.handInNotes(s, library)).joined(separator: "\n")
    }
    /// "412 words and 2 pictures, starting “We heated the…”"
    private static func gist(_ t: NSAttributedString) -> String {
        let n = t.pictures.count, words = t.string.replacingOccurrences(of: "\u{fffc}", with: " ").split { $0.isWhitespace }, start = String(words.joined(separator: " ").prefix(60))
        return count(words.count, "word") + (n > 0 ? " and " + count(n, "picture") : "") + (start.isEmpty ? "" : ", starting “\(start)”")
    }
    private func add(_ urls: [URL], _ a: Assignment) {
        let allowed = Set((a.allowedExtensions ?? []).map { $0.lowercased().replacingOccurrences(of: ".", with: "") })
        let good = urls.filter { allowed.isEmpty || allowed.contains($0.pathExtension.lowercased()) }
        if good.count < urls.count { library.problem = "This assignment takes \(allowed.sorted().formatted(.list(type: .or))) files." }
        files += good.filter { !files.contains($0) }
    }
    private func send(_ a: Assignment) {
        let kind = kind, text = draftText, address = address, note = note, me = library.query(API.me).value?.id ?? 0
        Task {
            let ok = await going.send(files: kind == "online_upload" ? files : [], path: path, submission: submission) { ids in
                var form: CanvasClient.Form = [("submission[submission_type]", kind)]
                switch kind {
                case "online_upload": form += ids.map { ("submission[file_ids][]", String($0)) }
                case "online_url": form.append(("submission[url]", address))
                default: form.append(("submission[body]", try await text.canvasHTMLWithPictures(me)))
                }
                if !note.isEmpty { form.append(("comment[text_comment]", note)) }
                return form
            }
            guard ok else { return }
            files = []; link = ""; self.note = ""; again = false
            await submission.refresh(); await assignment.refresh()
            library.say("Handed in \(a.title)" + (submission.value?.submittedAt.map { " at \($0.time)" } ?? ""))
        }
    }

    // MARK: Rubric and comments

    private func comments(_ a: Assignment, _ s: Submission?) -> some View {
        let group = a.group(library)
        return Tray("Comments") {
            ForEach(s?.submissionComments ?? []) { c in
                VStack(alignment: .leading, spacing: 4) {
                    HStack { Text(c.authorId != nil && c.authorId == library.query(API.me).value?.id ? "You" : c.authorName ?? "Anonymous").font(.geist(14, .medium)).foregroundStyle(Color.ink); if let r = part(c, group) { Text(r).font(.geist(13)) }; Spacer(); Text(c.createdAt?.ago ?? "").font(.geist(13)) }
                    Text((c.comment ?? "").contains("<") ? (c.comment ?? "").plain : c.comment ?? "").foregroundStyle(Color.ink).textSelection(.enabled)
                    ForEach(c.attachments ?? []) { fileRow($0) }
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading).hairline(.bottom)
            }
            let enclosed = library.desk.files(key + "/comment")
            ForEach(enclosed.wrappedValue, id: \.self) { f in HStack(spacing: 6) { Icon("paperclip", size: 15); Text(f.lastPathComponent).font(.geist(13)).lineLimit(1); IconButton("close", "Remove \(f.lastPathComponent)", size: 22) { enclosed.wrappedValue.removeAll { $0 == f } }; Spacer() }.padding(.horizontal, 12).padding(.top, 8) }
            HStack {
                IconButton("paperclip", "Attach files", size: 28) { pick(many: true) { enclosed.wrappedValue += $0 } }
                TextField("", text: library.desk.words(key + "/comment"), prompt: .quiet(toGroup && group != nil ? "Write to your group and instructor" : "Write to your instructor"), axis: .vertical).labelsHidden().accessibilityLabel("Comment").textFieldStyle(.plain).lineLimit(1...6).foregroundStyle(Color.ink)
                Button("Send") {
                    let text = comment
                    Task {
                        if await library.change({
                            var form: CanvasClient.Form = [("comment[text_comment]", text)] + (toGroup && group != nil ? [("comment[group_comment]", "true")] : [])
                            for f in enclosed.wrappedValue { form.append(("comment[file_ids][]", String(try await CanvasClient.shared.upload(f, to: path + "/submissions/self/comments/files")))) }
                            try await CanvasClient.shared.send("PUT", path + "/submissions/self", form)
                        }) { comment = ""; enclosed.wrappedValue = []; await submission.refresh() }
                    }
                }.buttonStyle(QuietButton(height: 28)).disabled(comment.trimmingCharacters(in: .whitespaces).isEmpty)
            }.padding(10)
            if let group { Toggle("Also send to everyone in \(group.name ?? "your group")", isOn: $toGroup).font(.geist(13)).foregroundStyle(Color.ink).padding(.horizontal, 14).padding(.bottom, 10) }
        }
    }
    /// Who a comment is from, when it isn't obvious.
    private func part(_ c: Submission.Comment, _ group: StudentGroup?) -> String? {
        guard let id = c.authorId, id != library.query(API.me).value?.id else { return nil }
        if library.course(course)?.teachers?.contains(where: { $0.id == id }) == true { return "Instructor" }
        if let known = library.query(API.people(item.context)).value?.first(where: { $0.id == id })?.part, known != .student { return known.rawValue }
        if let group, library.query(API.people("groups/\(group.id)")).value?.contains(where: { $0.id == id }) == true { return group.name }
        return assignment.value?.peerReviews == true ? "Peer reviewer" : nil
    }
}

/// Why the button isn't there, and who to ask.
struct ShutNote: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var assignment: Assignment, course: Int, why: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(why).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
            if let t = library.course(course)?.teachers?.first, assignment.unlockAt.map({ $0 < .now }) ?? true { Button("Message \(t.label)") { opener.openWindow(.compose("\(t.id)|\(t.label)", "course_\(course)")) }.buttonStyle(QuietButton(height: 28)) }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Color.tray, in: .rect(cornerRadius: 8))
    }
}

extension Assignment {
    /// The person's group for this, when it is group work and they have one.
    @MainActor func group(_ library: Library) -> StudentGroup? { groupCategoryId.flatMap { c in library.query(API.groups).value?.first { $0.groupCategoryId == c } } }
}
extension Date {
    /// "3 hours", "2 days": how long ago this passed.
    var late: String { let m = Int(Date.now.timeIntervalSince(self) / 60); return m < 60 ? count(max(m, 1), "minute") : m < 2880 ? count(m / 60, "hour") : count(m / 1440, "day") }
}

struct RubricCard: View {
    var rubric: [Rubric], marks: [String: Submission.Mark]?
    /// Opens the whole rubric. Nil when this is it.
    var more: (() -> Void)?
    var body: some View {
        Tray("Rubric, \(rubric.reduce(0) { $0 + ($1.points ?? 0) }.points) points") {
            Rows(rubric) { r in
                let mark = marks?[r.id]
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) { Text(r.description ?? "").font(.geist(14, .medium)).foregroundStyle(Color.ink); Spacer(); Text("\(mark?.points.map { $0.points + " / " } ?? "")\((r.points ?? 0).points)") }
                    if let d = r.longDescription, !d.plain.isEmpty { Text(d.plain).font(.geist(13)) }
                    if more == nil {
                        Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 8) {
                            ForEach(r.ratings ?? [], id: \.self) { rate in
                                let on = mark != nil && (mark?.ratingId == rate.id || (mark?.ratingId == nil && mark?.points == rate.points))
                                GridRow {
                                    Text((rate.points ?? 0).points).monospacedDigit().gridColumnAlignment(.trailing)
                                    VStack(alignment: .leading, spacing: 2) { Text(rate.description ?? "").font(.geist(14, .medium)).foregroundStyle(on ? Color.done : Color.ink); if let d = rate.longDescription?.plain, !d.isEmpty { Text(d).font(.geist(13)).fixedSize(horizontal: false, vertical: true) } }.frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    } else { FlowRow(spacing: 6) {
                        ForEach(r.ratings ?? [], id: \.self) { rate in
                            let on = mark != nil && (mark?.ratingId == rate.id || (mark?.ratingId == nil && mark?.points == rate.points))
                            Text("\((rate.points ?? 0).points)  \(rate.description ?? "")").font(.geist(12, on ? .medium : .regular)).foregroundStyle(on ? Color.ink : Color.second).padding(.horizontal, 8).padding(.vertical, 4)
                                .background(on ? Color.done.opacity(0.18) : Color.tray, in: .rect(cornerRadius: 6)).help(rate.longDescription?.plain ?? "")
                        }
                    } }
                    if let c = mark?.comments, !c.isEmpty { Text(c).foregroundStyle(Color.ink) }
                }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let more { Button("Read the full rubric", action: more).buttonStyle(.plain).foregroundStyle(Color.focus).padding(12) }
        }
    }
}

/// The rubric beside whatever is being written.
struct RubricDoc: View {
    @Environment(Library.self) private var library
    var item: Item
    var body: some View {
        Loaded(library.query(API.assignment(item.course ?? 0, item.number))) { a in
            ScrollView { RubricCard(rubric: a.rubric ?? [], marks: library.query(API.submission(item.course ?? 0, item.number)).value?.rubricAssessment).padding(16) }
        }
    }
}

/// Lays children in rows, wrapping where they run out of room.
struct FlowRow: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { place(proposal.width ?? .infinity, subviews).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (i, p) in place(bounds.width, subviews).points.enumerated() { subviews[i].place(at: .init(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .init(width: min(bounds.width, subviews[i].sizeThatFits(.unspecified).width), height: nil)) }
    }
    private func place(_ width: CGFloat, _ views: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, most: CGFloat = 0, points: [CGPoint] = []
        for v in views {
            var s = v.sizeThatFits(.unspecified)
            if s.width > width { s = v.sizeThatFits(.init(width: width, height: nil)) }
            if x > 0, x + s.width > width { x = 0; y += row + spacing; row = 0 }
            points.append(.init(x: x, y: y)); x += s.width + spacing; row = max(row, s.height); most = max(most, x - spacing)
        }
        return (.init(width: most, height: y + row), points)
    }
}

// MARK: Drafts

struct DraftDoc: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var item: Item
    private var text: NSAttributedString { library.desk.writing(key).text }
    private var key: String { "\(item.context)/\(item.ref)" }
    var body: some View {
        VStack(spacing: 0) {
            RichEditor(text: Bindable(library.desk.writing(key)).text)
            HStack {
                Text(count(text.string.split { $0.isWhitespace }.count, "word")).font(.geist(13))
                Spacer()
                Button("Export") { export() }.buttonStyle(QuietButton(height: 28))
                let a = library.query(API.assignment(item.course ?? 0, item.number)).value
                if let a, a.shut(a.submission) == nil, a.takes("online_text_entry") || a.takes("online_upload") {
                    Button(a.takes("online_text_entry") ? "Hand in" : "Hand in as PDF") { handIn(a) }.buttonStyle(QuietButton(height: 28)).disabled(text.length == 0)
                }
            }.padding(8).padding(.leading, 10).hairline()
        }
        .onDisappear { library.desk.writing(key).keep() }
    }
    /// Takes the draft along: as the text itself, or as a file when that is all the assignment takes. Nothing is sent yet.
    private func handIn(_ a: Assignment) {
        let kind = library.desk.words(key + "/kind")
        if a.takes("online_text_entry") { kind.wrappedValue = "online_text_entry" } else {
            let to = URL.temporaryDirectory.appending(path: a.title.replacingOccurrences(of: "[/:]", with: "-", options: .regularExpression) + ".pdf")
            guard text.pdf(to: to) else { library.problem = "Easel couldn’t make a PDF of this draft."; return }
            let files = library.desk.files(key); kind.wrappedValue = "online_upload"
            files.wrappedValue = files.wrappedValue.filter { $0 != to } + [to]
        }
        opener.open(.init(kind: .submission, context: item.context, ref: item.ref, title: "Submission"), from: item, apart: false)
    }
    private func export() {
        // Word files made here can't carry pictures, so drafts with any go out as PDF first.
        let word = UTType("org.openxmlformats.wordprocessingml.document") ?? .rtf, some = !text.pictures.isEmpty
        let panel = NSSavePanel(); panel.allowedContentTypes = some ? [.pdf] : [word, .pdf]; panel.showsContentTypes = !some; panel.nameFieldStringValue = "Draft"
        panel.begin { if $0 == .OK, let to = panel.url {
            if to.pathExtension.lowercased() == "pdf" { _ = text.pdf(to: to) }
            else if let data = try? text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML]) { try? data.write(to: to) }
        } }
    }
}

/// A writing surface with bold, italic, lists and pasted pictures, through the system's own shortcuts and Format commands.
struct RichEditor: View {
    @Binding var text: NSAttributedString
    @State private var scroll = Self.make()
    private var view: NSTextView { scroll.documentView as! NSTextView }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                IconButton("heading", "Heading", size: 28) { heading() }
                IconButton("bold", "Bold", size: 28) { trait(.boldFontMask) }
                IconButton("italic", "Italic", size: 28) { trait(.italicFontMask) }
                IconButton("underline", "Underline", size: 28) { view.underline(nil) }
                IconButton("list", "Bulleted list", size: 28) { list(.disc) }
                IconButton("list.number", "Numbered list", size: 28) { list(.decimal) }
                IconButton("table", "Table", size: 28) { view.window?.makeFirstResponder(view); view.orderFrontTablePanel(nil) }
                Spacer()
            }.padding(.horizontal, 8).frame(height: 36).hairline(.bottom)
            Surface(scroll: scroll, text: $text)
        }
    }
    static let body = NSFont(name: "Geist-Regular", size: 15) ?? .systemFont(ofSize: 15)
    private static func make() -> NSScrollView {
        let scroll = NSScrollView(), v = Paper(frame: .init(x: 0, y: 0, width: 400, height: 200))
        v.minSize = .zero; v.maxSize = .init(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        v.isVerticallyResizable = true; v.isHorizontallyResizable = false; v.autoresizingMask = [.width]; v.textContainer?.widthTracksTextView = true
        scroll.documentView = v
        v.isRichText = true; v.importsGraphics = true; v.allowsUndo = true; v.usesFindBar = true; v.isAutomaticLinkDetectionEnabled = true; v.isContinuousSpellCheckingEnabled = true
        v.drawsBackground = false; v.textContainerInset = .init(width: 18, height: 18); v.font = body; v.textColor = .labelColor
        v.typingAttributes = [.font: body, .foregroundColor: NSColor.labelColor]
        return scroll
    }
    private func change(_ range: NSRange, _ edit: (NSTextStorage) -> Void) {
        guard let storage = view.textStorage, view.shouldChangeText(in: range, replacementString: nil) else { return }
        storage.beginEditing(); edit(storage); storage.endEditing(); view.didChangeText()
        view.window?.makeFirstResponder(view)
    }
    private func trait(_ mask: NSFontTraitMask) {
        let range = view.selectedRange(), fonts = NSFontManager.shared
        func flip(_ f: NSFont) -> NSFont { fonts.traits(of: f).contains(mask) ? fonts.convert(f, toNotHaveTrait: mask) : fonts.convert(f, toHaveTrait: mask) }
        if range.length == 0 { view.typingAttributes[.font] = flip(view.typingAttributes[.font] as? NSFont ?? Self.body); view.window?.makeFirstResponder(view); return }
        let to = flip(view.textStorage?.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont ?? Self.body), on = fonts.traits(of: to).contains(mask)
        change(range) { s in s.enumerateAttribute(.font, in: range) { v, r, _ in let f = v as? NSFont ?? Self.body; s.addAttribute(.font, value: on ? fonts.convert(f, toHaveTrait: mask) : fonts.convert(f, toNotHaveTrait: mask), range: r) } }
    }
    private func heading() {
        let range = (view.string as NSString).paragraphRange(for: view.selectedRange()), big = NSFont(name: "Geist-Medium", size: 20) ?? .boldSystemFont(ofSize: 20)
        guard range.length > 0 else { view.typingAttributes[.font] = big; view.window?.makeFirstResponder(view); return }
        let isOn = (view.textStorage?.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont)?.pointSize == 20
        change(range) { $0.addAttribute(.font, value: isOn ? Self.body : big, range: range) }
    }
    private func list(_ mark: NSTextList.MarkerFormat) {
        let range = (view.string as NSString).paragraphRange(for: view.selectedRange()), list = NSTextList(markerFormat: mark, options: 0)
        change(range) { s in
            let lines = (s.string as NSString).substring(with: range).components(separatedBy: "\n"), style = NSMutableParagraphStyle()
            style.textLists = [list]; style.headIndent = 28; style.tabStops = [NSTextTab(textAlignment: .left, location: 10), NSTextTab(textAlignment: .left, location: 28)]
            let made = lines.enumerated().map { i, line in line.isEmpty && i == lines.count - 1 && lines.count > 1 ? "" : "\t\(list.marker(forItemNumber: i + 1))\t\(line)" }.joined(separator: "\n")
            s.replaceCharacters(in: range, with: NSAttributedString(string: made, attributes: [.font: Self.body, .foregroundColor: NSColor.labelColor, .paragraphStyle: style]))
        }
    }

    /// Takes the first click even when another window is in front, so writing beside a source needs one click.
    private final class Paper: NSTextView { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }

    private struct Surface: NSViewRepresentable {
        var scroll: NSScrollView
        var view: NSTextView { scroll.documentView as! NSTextView }
        @Binding var text: NSAttributedString
        func makeCoordinator() -> Coordinator { Coordinator(self) }
        func makeNSView(context: Context) -> NSScrollView {
            view.delegate = context.coordinator
            view.textStorage?.setAttributedString(text)
            view.textStorage?.addAttribute(.foregroundColor, value: NSColor.labelColor, range: .init(location: 0, length: view.textStorage?.length ?? 0))
            scroll.drawsBackground = false; scroll.hasVerticalScroller = true
            return scroll
        }
        func updateNSView(_ v: NSScrollView, context: Context) {
            context.coordinator.parent = self
            guard !context.coordinator.typing, !text.isEqual(to: context.coordinator.shown) else { return }
            // Changed somewhere else, such as the same draft in another window.
            context.coordinator.shown = text
            let place = view.selectedRange()
            view.textStorage?.setAttributedString(text)
            view.textStorage?.addAttribute(.foregroundColor, value: NSColor.labelColor, range: .init(location: 0, length: text.length))
            view.setSelectedRange(.init(location: min(place.location, text.length), length: 0))
        }
        final class Coordinator: NSObject, NSTextViewDelegate {
            var parent: Surface, typing = false, shown: NSAttributedString
            init(_ p: Surface) { parent = p; shown = p.text }
            func textDidChange(_ n: Notification) { typing = true; shown = NSAttributedString(attributedString: parent.view.attributedString()); parent.text = shown; typing = false }
        }
    }
}

extension NSAttributedString {
    /// Clean HTML for Canvas: structure kept, fonts and colors left to Canvas.
    var canvasHTML: String {
        let setup: [DocumentAttributeKey: Any] = [.documentType: DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue, .excludedElements: ["doctype", "html", "head", "body", "xml", "meta", "style", "font", "span"]]
        guard let data = try? data(from: NSRange(location: 0, length: length), documentAttributes: setup) else { return "<p>\(string.escapedHTML)</p>" }
        return String(decoding: data, as: UTF8.self).replacingOccurrences(of: #" (class|style)="[^"]*""#, with: "", options: .regularExpression)
    }
}
