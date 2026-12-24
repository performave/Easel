import SwiftUI
import UniformTypeIdentifiers

/// What you have for an assignment: a draft, something to submit, or what Canvas already has.
struct Work: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var workspace: Workspace, assignment: Assignment, submission: Submission?
    /// What the person is being asked to confirm.
    private enum Asking { case draft, form }
    @State private var asking: Asking?
    @State private var again = false
    @State private var other = false
    @State private var over = false
    private var key: String { workspace.id }
    private var going: Submitting { .on(key) }
    private var a: Assignment { assignment }
    private var s: Submission? { submission }
    private var desk: Desk { library.desk }
    private var files: [URL] { get { desk.files(key).wrappedValue } nonmutating set { desk.files(key).wrappedValue = newValue } }
    private var kind: String { let k = desk.words(key + "/kind").wrappedValue; return kinds.contains { $0.0 == k } ? k : kinds.first?.0 ?? "" }
    private var kinds: [(String, String)] { [("online_upload", "File"), ("online_url", "Link"), ("media_recording", "Recording"), ("student_annotation", "Annotation")].filter { a.takes($0.0) } }
    private var address: String { let t = desk.words(key + "/link").wrappedValue.trimmingCharacters(in: .whitespaces); return t.contains("://") || t.isEmpty ? t : "https://" + t }
    private var draft: Item { .init(kind: .draft, context: workspace.context, ref: String(a.id), title: "Draft") }

    var body: some View {
        let sent = s?.submittedAt != nil, graded = s?.grade != nil || s?.excused == true
        VStack(alignment: .leading, spacing: 12) {
            if a.takes("online_quiz"), let quiz = a.quizId { step(sent ? "See quiz" : "Go to quiz", .init(kind: .quiz, context: workspace.context, ref: String(quiz), title: a.title), sent) }
            else if a.takes("discussion_topic"), let topic = a.discussionTopic { step("Open discussion", .init(kind: .topic, context: workspace.context, ref: String(topic.id), title: a.title), sent) }
            else if a.takes("external_tool") { step("Open tool", .web(a.htmlUrl ?? "\(origin(library.domain))/\(workspace.context)/assignments/\(a.id)", a.title), sent) }
            else if sent, let s, !again { if graded { Part("Submission") { has(s) } } else { has(s).padding(22).leadCard() } }
            else if !a.takesNothing, s?.excused != true {
                if let why = a.shut(s) { ShutNote(assignment: a, course: workspace.course ?? 0, why: why) }
                else if kinds.isEmpty, !a.takesDraft { Button("Open in Canvas") { opener.open(.web("\(origin(library.domain))/\(workspace.context)/assignments/\(a.id)", a.title), apart: false) }.buttonStyle(InkButton()) }
                else { making }
            }
        }
        .onChange(of: s?.attempt) { again = false; asking = nil }
        .animation(.snappy(duration: 0.18), value: asking)
    }

    private func step(_ name: String, _ item: Item, _ quiet: Bool) -> some View {
        HStack(spacing: 8) {
            if quiet { Button(name) { opener.open(item) }.buttonStyle(QuietButton()) } else { Button(name) { opener.open(item) }.buttonStyle(InkButton()) }
            ApartButton { opener.open(item, apart: true) }
        }
    }

    // MARK: What Canvas has

    @ViewBuilder private func has(_ s: Submission) -> some View {
        let graded = s.grade != nil || s.excused == true
        VStack(alignment: .leading, spacing: 14) {
            if !graded {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Submitted").font(.geist(20, .semibold)).foregroundStyle(Color.ink)
                    Text([s.submittedAt?.dueShort, a.allowedAttempts.map { $0 > 0 } == true ? "attempt \(s.attempt ?? 1) of \(a.allowedAttempts! + (s.extraAttempts ?? 0))" : "attempt \(s.attempt ?? 1)"].compactMap { $0 }.joined(separator: ", ") + (s.workflowState == "pending_review" ? ". Part of it isn’t graded yet." : ". Not graded yet."))
                }
            }
            attempt(s)
            let older = (s.submissionHistory ?? []).filter { $0.submittedAt != nil && $0.attempt != s.attempt }.sorted { ($0.attempt ?? 0) > ($1.attempt ?? 0) }
            if !older.isEmpty { DisclosureGroup(count(older.count, "earlier attempt")) { ForEach(older, id: \.attempt) { o in VStack(alignment: .leading, spacing: 8) { Text("Attempt \(o.attempt ?? 0), \(o.submittedAt?.dueShort ?? "")").font(.geist(13)); attempt(o) }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10) } }.foregroundStyle(Color.ink) }
            HStack(spacing: 8) {
                if s.excused != true, a.shut(s) == nil, a.takesDraft || !kinds.isEmpty { Button("New attempt") { again = true }.buttonStyle(QuietButton()) }
                if s.gradedAt != nil, let view = s.previewUrl { Button("See marked-up copy") { opener.open(.web(view, "\(a.title), marked"), apart: false) }.buttonStyle(QuietButton()) }
                if graded, let why = a.shut(s) { Text(why).font(.geist(13)).fixedSize(horizontal: false, vertical: true) }
                else if let left = attemptsLeft(s) { Text(left).font(.geist(13)) }
            }
        }
    }
    private func attemptsLeft(_ s: Submission) -> String? {
        let left = a.allowedAttempts.flatMap { $0 > 0 ? count(max(0, $0 + (s.extraAttempts ?? 0) - (s.attempt ?? 0)), "attempt") + " left" : nil }, until = a.lockAt.map { "available until \($0.dueShort)" }
        let line = [left, until].compactMap { $0 }.joined(separator: ", "); return line.isEmpty ? nil : line.prefix(1).uppercased() + line.dropFirst()
    }
    @ViewBuilder private func attempt(_ s: Submission) -> some View {
        ForEach(s.attachments ?? []) { FileRow(file: $0, context: workspace.context) }
        if let url = s.url, s.submissionType == "online_url" {
            let item = Item.web(url, URL(string: url)?.host()?.replacingOccurrences(of: "www.", with: "") ?? "Link")
            Button { opener.open(item) } label: {
                HStack(spacing: 12) { Icon(item.icon, size: 20).foregroundStyle(Color.ink); VStack(alignment: .leading, spacing: 1) { Text(item.about(library)).font(.geist(14, .medium)).foregroundStyle(Color.ink); Text(url).font(.geist(13)).lineLimit(1).truncationMode(.middle) }; Spacer(minLength: 30) }
                    .padding(.horizontal, 12).frame(minHeight: 54).contentShape(.rect).cardSurface(10)
            }.buttonStyle(.plain).overlay(alignment: .trailing) { ApartButton { opener.open(item, apart: true) }.padding(.trailing, 8) }.openMenu(item, opener)
        }
        if let body = s.body, s.submissionType == "online_text_entry" { HTMLView(html: body, source: .init(kind: .assignment, context: workspace.context, ref: String(a.id), title: a.title), fits: true).padding(16).cardSurface(10) }
    }

    // MARK: What is about to be submitted

    @ViewBuilder private var making: some View {
        let words = desk.hasDraft(key) && a.takesDraft, form = !kinds.isEmpty && (!words || other || !files.isEmpty || !address.isEmpty)
        if a.groupCategoryId != nil, library.query(API.groups).value != nil, a.group(library) == nil { PageNote("You’re not in a group for this yet. Ask your instructor before submitting.").clipShape(.rect(cornerRadius: 8)) }
        if words { written }
        if form { taking(words) } else if kinds.isEmpty, !words {
            VStack(alignment: .leading, spacing: 12) { Text("Write it here, then submit it as text.").foregroundStyle(Color.ink); Button("Start writing") { opener.open(draft, apart: false) }.buttonStyle(InkButton()) }.padding(22).leadCard()
        }
        HStack(spacing: 16) {
            if words, !form, !kinds.isEmpty { Button("Submit \(kinds.map { $0.1.lowercased() == "annotation" ? "an annotation" : "a \($0.1.lowercased())" }.formatted(.list(type: .or))) instead") { withAnimation(.snappy(duration: 0.2)) { other = true } }.buttonStyle(.plain).foregroundStyle(Color.focus) }
            if again { Button("Keep attempt \(s?.attempt ?? 1)") { again = false; asking = nil }.buttonStyle(.plain).foregroundStyle(Color.focus) }
        }
    }

    /// The draft, as the thing to carry on with.
    private var written: some View {
        let text = desk.writing(key).text, sure = asking == .draft
        return HStack(alignment: .center, spacing: 22) {
            Miniature(text: text).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 13) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(sure ? "Submit this draft?" : "Draft").font(.geist(20, .semibold)).foregroundStyle(Color.ink)
                    Text(sure ? (["As \(a.takes("online_text_entry") ? "text" : "\(a.fileName).pdf"), \(text.gist)."] + a.submitNotes(s, library)).joined(separator: " ") : count(text.words, "word") + (desk.draftSaved(key).map { ", saved \($0.ago)" } ?? "") + " on this Mac. Nobody else can see it yet.").fixedSize(horizontal: false, vertical: true)
                }
                trouble
                HStack(spacing: 8) {
                    if going.sending { ProgressView().controlSize(.small); Text("Submitting") }
                    else if sure { Button("Submit") { asking = nil; send(draft: true) }.buttonStyle(InkButton()); Button("Cancel") { asking = nil }.buttonStyle(QuietButton()) }
                    else { Button("Continue draft") { opener.open(draft, apart: false) }.buttonStyle(InkButton()); Button("Submit") { asking = .draft }.buttonStyle(QuietButton()); ApartButton { opener.open(draft, apart: true) } }
                }.frame(height: 32)
            }
            Spacer(minLength: 0)
        }.padding(22).leadCard()
    }
    @ViewBuilder private var trouble: some View { if let t = going.trouble, !going.sending { Text(t).foregroundStyle(Color.late).fixedSize(horizontal: false, vertical: true) } }

    private func taking(_ second: Bool) -> some View {
        let kind = kind, sure = asking == .form
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(sure ? "Submit this?" : s?.submittedAt != nil ? "Attempt \((s?.attempt ?? 1) + 1)" : "Submit").font(.geist(20, .semibold)).foregroundStyle(Color.ink)
                Spacer()
                if kinds.count > 1, !sure, !going.sending { Segments(value: .init(get: { kind }, set: { desk.words(key + "/kind").wrappedValue = $0 }), options: kinds) }
            }
            if sure {
                Text(([kind == "online_upload" ? files.map(\.lastPathComponent).formatted() : address] + a.submitNotes(s, library)).joined(separator: "\n")).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) { Button("Submit") { asking = nil; send(draft: false) }.buttonStyle(InkButton()); Button("Cancel") { asking = nil }.buttonStyle(QuietButton()) }
            } else {
                if s?.submittedAt != nil { Text("Your instructor can still open attempt \(s?.attempt ?? 1)." + (kind == "online_upload" ? " Attach every file, not just the changed one." : "")).fixedSize(horizontal: false, vertical: true) }
                switch kind {
                case "online_upload": uploads
                case "online_url": Field(prompt: "https://", text: desk.words(key + "/link"), icon: "link")
                default: Button("Continue on Canvas") { opener.open(.web("\(origin(library.domain))/\(workspace.context)/assignments/\(a.id)", a.title), apart: false) }.buttonStyle(InkButton())
                }
                if ["online_upload", "online_url"].contains(kind) {
                    Field(prompt: "Comment for your instructor", text: desk.words(key + "/note"))
                    trouble
                    HStack(spacing: 8) {
                        let ready = kind == "online_upload" ? !files.isEmpty : URL(string: address)?.host() != nil
                        if going.sending { ProgressView().controlSize(.small); Text("Submitting") } else { Button(going.trouble != nil ? "Try again" : "Submit") { asking = .form }.buttonStyle(InkButton()).disabled(!ready) }
                        if !second, a.takesDraft, !going.sending { Button(a.takes("online_text_entry") ? "Write text instead" : "Write it in Easel") { opener.open(draft, apart: false) }.buttonStyle(QuietButton()) }
                    }.frame(height: 32)
                }
            }
        }.padding(22).leadCard()
    }

    private var uploads: some View {
        VStack(spacing: 1) {
            ForEach(files, id: \.self) { f in
                HStack(spacing: 10) {
                    Icon("page"); Text(f.lastPathComponent).foregroundStyle(Color.ink).lineLimit(1); Spacer()
                    if let p = going.progress[f] { if p < 1 { ProgressView(value: p).frame(width: 90) }; Text(p < 1 ? p.formatted(.percent.precision(.fractionLength(0))) : "Uploaded").font(.geist(13)).monospacedDigit() }
                    else { if let n = (try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize { Text(n.formatted(.byteCount(style: .file))).font(.geist(13)) }; IconButton("close", "Remove \(f.lastPathComponent)", size: 26) { files.removeAll { $0 == f } } }
                }.padding(.leading, 12).padding(.trailing, 6).frame(height: 40)
            }
            Button { pick(many: true, types: a.allowedExtensions ?? []) { add($0) } } label: {
                VStack(spacing: 5) {
                    Icon("importFile", size: 24).foregroundStyle(Color.ink)
                    Text(files.isEmpty ? "Drop files or choose them" : "Add more").foregroundStyle(Color.ink)
                    if let kinds = a.allowedExtensions, !kinds.isEmpty { Text(kinds.map { $0.uppercased() }.formatted(.list(type: .or))).font(.geist(13)) }
                }.frame(maxWidth: .infinity).padding(.vertical, 20).contentShape(.rect)
            }.buttonStyle(.plain)
        }
        .background(over ? Color.focus.opacity(0.1) : Color.card, in: .rect(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(over ? Color.focus : Color.ring, style: .init(lineWidth: over ? 2 : 1)) }
        .dropDestination(for: URL.self) { urls, _ in add(urls); return true } isTargeted: { over = $0 }
    }
    private func add(_ urls: [URL]) {
        let allowed = Set((a.allowedExtensions ?? []).map { $0.lowercased().replacingOccurrences(of: ".", with: "") })
        let good = urls.filter { allowed.isEmpty || allowed.contains($0.pathExtension.lowercased()) }
        if good.count < urls.count { library.problem = "This assignment takes \(allowed.sorted().formatted(.list(type: .or))) files." }
        files += good.filter { !files.contains($0) }
    }

    private func send(draft: Bool) {
        let key = key, desk = desk, kind = kind
        Task {
            let note = desk.words(key + "/note").wrappedValue
            guard draft ? await a.submitDraft(workspace, library) : await a.submit(workspace, library, kind: kind, files: kind == "online_upload" ? files : [], link: address, note: note) else { return }
            if !draft { files = []; desk.words(key + "/link").wrappedValue = ""; desk.words(key + "/note").wrappedValue = "" }
            again = false; other = false
        }
    }
}

/// The first lines of the draft, small, so it is recognized before it is read.
private struct Miniature: View {
    var text: NSAttributedString
    var body: some View {
        let lines = text.string.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.prefix(8)
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(lines.enumerated()), id: \.0) { _, line in
                let short = line.count < 32
                Capsule().fill(short ? Color.ink : Color.faint).frame(width: short ? min(58, CGFloat(line.count) * 3 + 14) : 68, height: short ? 4 : 3)
                if line.count > 70 { Capsule().fill(Color.faint).frame(width: min(68, CGFloat(line.count % 70) + 12), height: 3) }
            }
            Spacer(minLength: 0)
        }.padding(11).frame(width: 90, height: 114, alignment: .topLeading).clipped().background(Color.card, in: .rect(cornerRadius: 5)).overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Color.ring) }.shadow(color: .black.opacity(0.07), radius: 5, y: 3)
    }
}

struct FileRow: View {
    @Environment(Opener.self) private var opener
    var file: CanvasFile, context: String
    var body: some View {
        let item = Item.file(file.id, file.label, in: context)
        Button { opener.open(item) } label: {
            HStack(spacing: 12) {
                Icon(item.icon, size: 20).foregroundStyle(Color.ink)
                VStack(alignment: .leading, spacing: 1) { Text(file.label).font(.geist(14, .medium)).foregroundStyle(Color.ink).lineLimit(1).truncationMode(.middle); if let n = file.size { Text(n.formatted(.byteCount(style: .file))).font(.geist(13)) } }
                Spacer(minLength: 30)
            }.padding(.horizontal, 12).frame(minHeight: 54).contentShape(.rect).cardSurface(10)
        }.buttonStyle(.plain).overlay(alignment: .trailing) { ApartButton { opener.open(item, apart: true) }.padding(.trailing, 8) }.openMenu(item, opener)
    }
}

// MARK: Sending it

extension Assignment {
    var fileName: String { title.replacingOccurrences(of: "[/:]", with: "-", options: .regularExpression) }

    /// Sends a submission, then shows what Canvas has.
    @MainActor func submit(_ w: Workspace, _ library: Library, kind: String, files: [URL] = [], link: String = "", text: NSAttributedString? = nil, note: String = "") async -> Bool {
        let course = w.course ?? 0, own = library.query(API.submission(course, id)), me = library.query(API.me).value?.id ?? 0
        guard await Submitting.on(w.id).send(files: files, path: "/api/v1/courses/\(course)/assignments/\(id)", submission: own, { ids in
            var form: CanvasClient.Form = [("submission[submission_type]", kind)]
            switch kind {
            case "online_upload": form += ids.map { ("submission[file_ids][]", String($0)) }
            case "online_url": form.append(("submission[url]", link))
            default: form.append(("submission[body]", try await text?.canvasHTMLWithPictures(me) ?? ""))
            }
            if !note.isEmpty { form.append(("comment[text_comment]", note)) }
            return form
        }) else { return false }
        await own.refresh(); await library.query(API.assignment(course, id)).refresh()
        library.say("Submitted \(title)" + (own.value?.submittedAt.map { " at \($0.time)" } ?? ""))
        return true
    }
    /// Submits the draft as text, or as a PDF when files are all this takes.
    @MainActor func submitDraft(_ w: Workspace, _ library: Library) async -> Bool {
        let text = library.desk.writing(w.id).text
        if takes("online_text_entry") { return await submit(w, library, kind: "online_text_entry", text: text) }
        let to = URL.temporaryDirectory.appending(path: fileName + ".pdf")
        guard text.pdf(to: to) else { library.problem = "Easel couldn’t make a PDF of this draft."; return false }
        return await submit(w, library, kind: "online_upload", files: [to])
    }
}
extension NSAttributedString {
    var words: Int { string.replacingOccurrences(of: "\u{fffc}", with: " ").split { $0.isWhitespace }.count }
    /// "412 words and 2 pictures"
    var gist: String { let n = pictures.count; return count(words, "word") + (n > 0 ? " and " + count(n, "picture") : "") }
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

extension Date {
    /// "3 hours", "2 days": how long ago this passed.
    var late: String { let m = Int(Date.now.timeIntervalSince(self) / 60); return m < 60 ? count(max(m, 1), "minute") : m < 2880 ? count(m / 60, "hour") : count(m / 1440, "day") }
}

