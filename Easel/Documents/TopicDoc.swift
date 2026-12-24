import SwiftUI

/// A discussion or announcement. Group discussions have a copy for each group; this opens the person's own.
struct TopicDoc: View {
    @Environment(Library.self) private var library
    var item: Item
    private var topic: Query<Topic> { library.query(API.topic(item.context, item.number)) }
    var body: some View {
        if topic.value == nil, topic.error == .missing || topic.error == .refused { canvas } else { Loaded(topic) { t in
            if t.anonymousState != nil { canvas } else if let copies = t.groupTopicChildren, !copies.isEmpty, item.course != nil {
                if let groups = library.query(API.groups).value {
                    if let own = copies.first(where: { c in groups.contains { $0.id == c.groupId } }) { ThreadDoc(item: .init(kind: .topic, context: "groups/\(own.groupId)", ref: String(own.id), title: item.title), graded: t.assignment).id(own.id) }
                    else { VStack(spacing: 0) { PageNote("You’re not in a group for this yet, so there’s nowhere to post."); HTMLView(html: "<h1>\((t.title ?? "").escapedHTML)</h1>\(t.message ?? "")", source: item, padding: 24) } }
                } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
            } else { ThreadDoc(item: item, graded: t.assignment) }
        }
        .task { await topic.load(maxAge: 60) }
        .task { await library.query(API.groups).load(maxAge: 600) } }
    }
    /// Canvas gives anonymous discussions out only on its own page.
    private var canvas: some View { WebDoc(item: .web("\(origin(library.domain))/\(item.context)/discussion_topics/\(item.ref)", item.title)) }
}

/// A plain line across the top or bottom of a page about its state.
struct PageNote<Trailing: View>: View {
    var text: String
    @ViewBuilder var trailing: Trailing
    init(_ text: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) { self.text = text; self.trailing = trailing() }
    var body: some View {
        HStack(spacing: 12) { Text(text).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true); Spacer(minLength: 0); trailing }
            .padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading).background(Color.tray)
    }
}

/// The thread itself, and a place to answer.
private struct ThreadDoc: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var item: Item
    var graded: Assignment?
    private var reply: String { get { library.desk.words(item.id).wrappedValue } nonmutating set { library.desk.words(item.id).wrappedValue = newValue } }
    /// Kept with the words: a reply to one person must not turn into a reply to everyone.
    private var to: Int? { get { Int(library.desk.words(item.id + "/to").wrappedValue) } nonmutating set { library.desk.words(item.id + "/to").wrappedValue = newValue.map(String.init) ?? "" } }
    @State private var landed: Int?
    /// Canvas is slow to list a file that has just been posted.
    @State private var mineAttached: [Int: CanvasFile] = [:]
    @State private var sending = false
    @State private var editing: Int?
    @State private var heading = ""
    @State private var folded: Set<Int> = []
    @State private var newest = false
    /// What was new on arrival. The marks stay while reading, so a place is never lost.
    @State private var fresh: Set<Int>?
    @State private var seen: Set<Int> = []
    @State private var edited = NSAttributedString()
    private var file: URL? { get { library.desk.files(item.id).wrappedValue.first } nonmutating set { library.desk.files(item.id).wrappedValue = newValue.map { [$0] } ?? [] } }
    @FocusState private var writing: Bool

    private var topic: Query<Topic> { library.query(API.topic(item.context, item.number)) }
    private var thread: Query<Thread> { library.query(API.thread(item.context, item.number)) }
    private var path: String { "/api/v1/\(item.context)/discussion_topics/\(item.ref)" }

    var body: some View {
        Loaded(topic) { t in
            VStack(spacing: 0) {
                if let graded { Tally(assignment: graded, topic: t, mine: mine) }
                if thread.value == nil, let e = thread.error, !hides(t) { PageNote("Couldn’t load the replies. \(e.localizedDescription)") { Button("Try again") { Task { await thread.refresh() } }.buttonStyle(QuietButton(height: 28)) } }
                HTMLView(html: page(t), source: item, padding: 24) { act($0) }
                if let why = closed(t) { Text(why).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.vertical, 12).hairline() }
                else if thread.value != nil || hides(t) { composer(t) }
            }
        }
        .sheet(isPresented: .init(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            VStack(spacing: 0) {
                if editing == 0 { Field(prompt: "Title", text: $heading).padding([.horizontal, .top], 12) }
                RichEditor(text: $edited)
                HStack {
                    Spacer()
                    Button("Cancel") { editing = nil }.buttonStyle(QuietButton())
                    Button("Save") {
                        guard let id = editing else { return }
                        if id == 0 { Task { if await library.change({ try await CanvasClient.shared.send("PUT", path, [("title", heading), ("message", edited.canvasHTML)]) }) { editing = nil; await topic.refresh(); await library.query(API.topics(item.context, announcements: topic.value?.isAnnouncement == true)).refresh() } }; return }
                        Task { if await library.change({ try await CanvasClient.shared.send("PUT", "\(path)/entries/\(id)", [("message", edited.canvasHTML)]) }) { editing = nil; await thread.refresh() } }
                    }.buttonStyle(InkButton()).disabled(edited.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }.padding(12).hairline()
            }.frame(width: 560, height: 360).background(Color.card)
        }
        .task {
            await topic.load(maxAge: 60); await thread.load(maxAge: 30); await library.query(API.settings).load(maxAge: 3600)
            if fresh == nil { fresh = Set(thread.value?.unreadEntries ?? []) }
            if topic.value?.readState == "unread" { _ = try? await CanvasClient.shared.send("PUT", path + "/read"); topic.patch { $0.readState = "read" } }
        }
        .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(60)); if !Task.isCancelled, NSApp.isActive { await thread.refresh() } } }
    }

    private var place: String { library.name(item.context) }
    /// Answers stay out of sight until the person has posted.
    private func hides(_ t: Topic) -> Bool { t.requireInitialPost == true && t.userCanSeePosts == false }
    /// Why nobody can post, when nobody can.
    private func closed(_ t: Topic) -> String? {
        if t.locked == true || t.lockedForUser == true { return t.isAnnouncement == true ? "Replies are off for this announcement." : (t.lockAt.flatMap { $0 < .now ? "Closed \($0.full)." : nil } ?? "This discussion is closed.") + " You can read but not reply." }
        if t.permissions?.reply == false { return t.isAnnouncement == true ? "Replies are off for this announcement." : "You can read this but not reply." }
        return nil
    }
    private var every: [Thread.Entry] {
        var out: [Thread.Entry] = [], ids = Set<Int>()
        func walk(_ l: [Thread.Entry]) { for e in l { if ids.insert(e.id).inserted { out.append(e) }; walk(e.replies ?? []) } }
        walk((thread.value?.view ?? []) + (thread.value?.newEntries ?? []))
        return out
    }
    /// The person's own posts, and how many people they answered.
    private var mine: (posts: Int, answers: Int) {
        let me = library.query(API.me).value?.id, all = every, own = all.filter { $0.userId == me && $0.deleted != true }
        return (own.filter { $0.parentId == nil }.count, own.filter { e in e.parentId != nil && all.first { $0.id == e.parentId }?.userId != me }.count)
    }

    private func composer(_ t: Topic) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let to {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Answering \(author(of: to) ?? "a post"). Everyone in \(place) can see it.").font(.geist(13)).foregroundStyle(Color.ink)
                        if let words = find(to)?.message?.plain, !words.isEmpty { Text(words).font(.geist(13)).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                    IconButton("close", "Post to the discussion instead", size: 22) { self.to = nil }
                }
            }
            if let file { HStack { Icon("paperclip", size: 15); Text(file.lastPathComponent).font(.geist(13)).lineLimit(1); IconButton("close", "Remove file", size: 22) { self.file = nil } } }
            HStack(alignment: .bottom, spacing: 8) {
                if t.permissions?.attach != false { IconButton("paperclip", "Attach a file", size: 32) { pick { file = $0.first } } }
                TextField("", text: library.desk.words(item.id), prompt: .quiet(to != nil ? "Your reply" : hides(t) ? "Post your answer to see everyone else’s" : "Post to everyone in \(place)"), axis: .vertical).labelsHidden().accessibilityLabel(to != nil ? "Your reply" : "Post to everyone in \(place)").textFieldStyle(.plain).lineLimit(1...8).foregroundStyle(Color.ink).focused($writing).padding(.vertical, 7)
                Button(to != nil ? "Post reply" : "Post") { send() }.buttonStyle(InkButton()).disabled(sending || reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).keyboardShortcut(.return, modifiers: .command)
            }
        }.padding(10).hairline()
    }

    private func find(_ entry: Int) -> Thread.Entry? {
        func look(_ list: [Thread.Entry]) -> Thread.Entry? { for e in list { if e.id == entry { return e }; if let f = look(e.replies ?? []) { return f } }; return nil }
        return look((thread.value?.view ?? []) + (thread.value?.newEntries ?? []))
    }
    private func author(of entry: Int) -> String? {
        guard let e = find(entry) else { return nil }
        return thread.value?.participants?.first { $0.id == e.userId }?.label
    }

    private static let rich = "<(img|iframe|table|video|math)"
    private func words(_ html: String) -> NSAttributedString { NSAttributedString(html: Data("<meta charset='utf-8'><style>body{font:15px Geist-Regular}</style>\(html)".utf8), documentAttributes: nil) ?? NSAttributedString(string: html.plain) }

    private func act(_ url: URL) {
        guard let id = Int(url.lastPathComponent) else { return }
        switch url.host() {
        case "reply": to = id; writing = true
        case "fold": folded.formSymmetricDifference([id])
        case "order": newest.toggle()
        case "seen":
            guard library.query(API.settings).value?.manualMarkAsRead != true, seen.insert(id).inserted else { return }
            Task { _ = try? await CanvasClient.shared.send("PUT", "\(path)/entries/\(id)/read"); topic.patch { $0.unreadCount = max(0, ($0.unreadCount ?? 1) - 1) } }
        case "read":
            Task { if await library.change({ try await CanvasClient.shared.send("PUT", path + "/read_all") }) { fresh = []; await topic.refresh() } }
        case "rework":
            guard let t = topic.value else { return }
            if (t.message ?? "").range(of: Self.rich, options: .regularExpression) != nil { opener.open(.web("\(origin(library.domain))/\(item.context)/discussion_topics/\(item.ref)/edit", t.title ?? item.title), from: item, apart: false); return }
            heading = t.title ?? ""; edited = words(t.message ?? ""); editing = 0
        case "remove":
            let ask = NSAlert(); ask.messageText = "Delete “\(topic.value?.title ?? item.title)”?"; ask.informativeText = "Everyone’s replies go with it."; ask.addButton(withTitle: "Delete"); ask.addButton(withTitle: "Cancel")
            guard ask.runModal() == .alertFirstButtonReturn else { return }
            Task { if await library.change({ try await CanvasClient.shared.send("DELETE", path) }) { if let w = opener.workspace { withAnimation(.snappy(duration: 0.25)) { opener.take(item, from: w) } } else { opener.window?.performClose(nil) }; await library.query(API.topics(item.context, announcements: false)).refresh() } }
        case "edit":
            guard let html = find(id)?.message else { return }
            // Pictures, tables and equations would not survive a trip through a text editor.
            if html.range(of: Self.rich, options: .regularExpression) != nil { opener.open(.web("\(origin(library.domain))/\(item.context)/discussion_topics/\(item.ref)", item.title), from: item, apart: false); return }
            edited = words(html); editing = id
        case "like":
            let on = (thread.value?.entryRatings?[String(id)] ?? 0) == 0
            Task { await library.change { try await CanvasClient.shared.send("POST", "\(path)/entries/\(id)/rating", [("rating", on ? "1" : "0")]) }; await thread.refresh() }
        case "delete":
            let ask = NSAlert(); ask.messageText = "Delete your reply?"; ask.informativeText = "It can’t be brought back."; ask.addButton(withTitle: "Delete"); ask.addButton(withTitle: "Cancel")
            guard ask.runModal() == .alertFirstButtonReturn else { return }
            Task { await library.change { try await CanvasClient.shared.send("DELETE", "\(path)/entries/\(id)") }; await thread.refresh() }
        case "follow":
            let on = topic.value?.subscribed != true
            topic.patch { $0.subscribed = on }
            Task { await library.change { try await CanvasClient.shared.send(on ? "PUT" : "DELETE", path + "/subscribed") } }
        default: break
        }
    }

    private func send() {
        sending = true
        Task {
            var missed: URL?
            let html = reply.escapedHTML.components(separatedBy: "\n").map { "<p>\($0)</p>" }.joined()
            let ok = await library.change {
                struct Made: Decodable { var id: Int; var attachment: CanvasFile?; var attachments: [CanvasFile]? }
                let sent = try await CanvasClient.shared.send("POST", to.map { "\(path)/entries/\($0)/replies" } ?? "\(path)/entries", [("message", html)], file: file.map { ("attachment", $0) })
                let made = try? Wire.decoder.decode(Made.self, from: sent)
                landed = made?.id
                if let a = made?.attachment ?? made?.attachments?.first, let id = made?.id { mineAttached[id] = a }
                // Canvas can take the words and quietly leave the file behind.
                if let file, let made, made.attachment == nil, made.attachments?.isEmpty != false { missed = file }
            }
            sending = false
            if ok {
                reply = ""; to = nil; file = missed
                if let missed { library.problem = "Your reply was posted, but Canvas didn’t take \(missed.lastPathComponent). It’s still in the box." }
                await thread.refresh(); await topic.refresh()
                if let a = graded, let c = a.courseId ?? item.course { await library.query(API.assignment(c, a.id)).refresh() }
            }
        }
    }

    // One document for the whole thread keeps long ones quick, and lets text be selected across posts.
    private func page(_ t: Topic) -> String {
        let people = Dictionary((thread.value?.participants ?? []).map { ($0.id, $0) }) { a, _ in a }
        let me = library.query(API.me).value?.id, fresh = (fresh ?? []).union(thread.value?.unreadEntries ?? []), open = closed(t) == nil, rated = thread.value?.entryRatings ?? [:]
        func face(_ u: User?) -> String {
            if let p = u?.picture { return "<img class='av' src='\(p.escapedHTML)' alt=''>" }
            return "<div class='av'>\((u?.label ?? "?").split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().escapedHTML)</div>"
        }
        func attached(_ f: CanvasFile?) -> String { f.map { "<p><a href='/files/\($0.id)'>\($0.label.escapedHTML)</a></p>" } ?? "" }
        // Canvas lists what is new since it last built the thread on the side: new posts, replies and edits.
        let fresher = thread.value?.newEntries ?? [], edits = Dictionary(fresher.map { ($0.id, $0) }) { $1 }, later = Dictionary(grouping: fresher.filter { $0.parentId != nil }) { $0.parentId! }
        var original: [Int: Thread.Entry] = [:]
        func note(_ list: [Thread.Entry]) { for e in list { original[e.id] = e; note(e.replies ?? []) } }
        note(thread.value?.view ?? [])
        func entry(_ e: Thread.Entry, _ first: Bool) -> String {
            let e = edits[e.id] ?? e, shown = original[e.id]?.replies ?? e.replies ?? [], ids = Set(shown.map(\.id))
            let under = shown + (later[e.id] ?? []).filter { !ids.contains($0.id) }, hidden = folded.contains(e.id)
            let kids = hidden ? "" : under.map { entry($0, false) }.joined()
            if e.deleted == true { return kids.isEmpty ? "" : "<div class='e\(first ? " first" : "")'><div class='gone'>Deleted</div>\(kids)</div>" }
            let u = e.userId.flatMap { people[$0] }
            var acts: [String] = []
            if open { acts.append("<a href='easel://reply/\(e.id)'>Reply</a>") }
            if t.allowRating == true { acts.append("<a href='easel://like/\(e.id)'>\((rated[String(e.id)] ?? 0) > 0 ? "Liked" : "Like")\((e.ratingSum ?? 0) > 0 ? " · \(e.ratingSum!)" : "")</a>") }
            if e.userId == me, open { acts.append("<a href='easel://edit/\(e.id)'>Edit</a>") }
            if e.userId == me { acts.append("<a href='easel://delete/\(e.id)'>Delete</a>") }
            if under.count > 1 || hidden { acts.append("<a href='easel://fold/\(e.id)'>\(hidden ? "Show" : "Hide") \(count(under.count, "reply", "replies"))</a>") }
            let new = fresh.contains(e.id), waiting = new && !seen.contains(e.id)
            return "<div class='e\(first ? " first" : "")\(new ? " fresh" : "")\(e.userId == me ? " mine" : "")\(e.id == landed ? " landed" : "")'>\(face(u))<div class='who\(new ? " new" : "")'\(waiting ? " data-seen='\(e.id)'" : "")>\((u?.label ?? "Someone").escapedHTML)<span class='when'>\(e.createdAt?.ago ?? "")</span></div>\(e.message ?? "")\(attached(e.attachment ?? e.attachments?.first ?? mineAttached[e.id]))<div class='act'>\(acts.joined())</div>\(kids)</div>"
        }
        var html = "<h1>\((t.title ?? item.title).escapedHTML)</h1><p class='gone'>\([t.author?.label, (t.postedAt ?? t.delayedPostAt)?.full].compactMap { $0 }.joined(separator: ", ").escapedHTML)</p>\(t.message ?? "")\((t.attachments ?? []).map { attached($0) }.joined())"
        var acts: [String] = []
        if t.isAnnouncement != true { acts.append("<a href='easel://follow/0'>\(t.subscribed == true ? "Following" : "Follow")</a>") }
        if t.author?.id == me, me != nil {
            if t.permissions?.update == true { acts.append("<a href='easel://rework/0'>Edit</a>") }
            if t.permissions?.delete == true { acts.append("<a href='easel://remove/0'>Delete</a>") }
        }
        if !acts.isEmpty { html += "<div class='act'>\(acts.joined())</div>" }
        if hides(t) { return html + "<p class='gone'>Everyone else’s replies appear once you’ve posted.</p>" }
        let v = thread.value, all = v?.view ?? [], known = Set(all.map(\.id))
        let whole = all + fresher.filter { $0.parentId == nil && !known.contains($0.id) }
        let posts = (newest ? whole.reversed() : whole).enumerated().map { entry($1, $0 == 0) }.joined()
        if !posts.isEmpty {
            let standing = every.filter { $0.deleted != true }.count, own = mine.posts + mine.answers
            let bar = (fresh.isEmpty ? "" : "<a href='#next-new'>Next of \(fresh.count) new</a>\(library.query(API.settings).value?.manualMarkAsRead == true ? "<a href='easel://read/0'>Mark all read</a>" : "")") + (own > 0 ? "<a href='#next-mine'>Yours</a>" : "") + (whole.count > 1 ? "<a href='easel://order/0'>\(newest ? "Newest first" : "Oldest first")</a>" : "")
            html += "<div class='bar'><b>\(count(standing, "reply", "replies"))</b>\(bar)</div>" + posts
        }
        return html
    }
}

/// What a graded discussion asks for, and what the person has done so far.
private struct Tally: View {
    @Environment(Library.self) private var library
    var assignment: Assignment, topic: Topic, mine: (posts: Int, answers: Int)
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            let whole = [assignment.pointsPossible.map { count(Int($0), "point") }, assignment.dueAt.map { "due " + $0.dueFull }].compactMap { $0 }.joined(separator: ", ")
            if let parts = assignment.checkpoints, !parts.isEmpty {
                ForEach(parts, id: \.self) { p in
                    let first = p.tag == "reply_to_topic", need = topic.replyToEntryRequiredCount ?? 1
                    HStack(spacing: 8) {
                        Text(first ? "Your post" : "Replies to others").foregroundStyle(Color.ink)
                        if let due = p.dueAt { Text("due " + due.dueFull) }
                        Spacer(minLength: 6)
                        Text(first ? (mine.posts > 0 ? "Posted" : "Not yet") : "\(min(mine.answers, need)) of \(need)").font(.geist(14, .medium)).foregroundStyle(Color.ink)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Text(whole.sentence)
                    Spacer(minLength: 6)
                    Text(mine.posts + mine.answers == 0 ? "You haven’t posted" : [mine.posts > 0 ? count(mine.posts, "post") : nil, count(mine.answers, "reply to others", "replies to others")].compactMap { $0 }.joined(separator: ", ")).font(.geist(14, .medium)).foregroundStyle(Color.ink)
                }
            }
        }.lineLimit(1).padding(.horizontal, 24).padding(.vertical, 10).background(Color.tray).hairline(.bottom)
    }
}

/// The system file chooser.
@MainActor func pick(many: Bool = false, types: [String] = [], _ done: @escaping ([URL]) -> Void) {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = many
    panel.canChooseDirectories = false
    if !types.isEmpty { panel.allowedContentTypes = types.compactMap { UTType(filenameExtension: $0) } }
    panel.begin { if $0 == .OK { done(panel.urls) } }
}
import UniformTypeIdentifiers
