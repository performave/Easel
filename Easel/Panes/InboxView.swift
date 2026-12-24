import SwiftUI

struct InboxView: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    enum Scope: String, Hashable, CaseIterable { case inbox, unread, starred, sent, archived
        var none: String { switch self { case .inbox: "No messages"; case .unread: "Nothing unread"; case .starred: "Nothing starred"; case .sent: "Nothing sent yet"; case .archived: "Nothing archived" } }
    }
    @State private var scope = Scope.inbox
    @State private var course: Int?
    @State private var chosen: Int?
    @State private var find = ""
    @State private var writing = false
    private var list: Query<[Conversation]> { library.query(API.conversations(scope.rawValue, course: course)) }

    var body: some View {
        GeometryReader { frame in
            let split = frame.size.width > 760
            HStack(spacing: 0) {
                if split || (chosen == nil && !writing) { column.frame(width: split ? 360 : nil).overlay(alignment: .trailing) { if split { Color.hairline.frame(width: 1) } } }
                if split || chosen != nil || writing {
                    VStack(spacing: 0) {
                        if !split { HStack { IconButton("chevronLeft", "All messages") { chosen = nil; writing = false }; Spacer() }.padding(6) }
                        if writing { ComposeView(to: "", context: course.map { "course_\($0)" } ?? "") { made in writing = false; chosen = made; Task { await list.refresh() } } }
                        else if let chosen { ConversationView(id: chosen, changed: { Task { await list.refresh(); await library.query(API.unread).refresh() } }, gone: { self.chosen = nil }).id(chosen) }
                        else { Empty("note", "No message chosen") }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.card)
                }
            }
        }.task(id: list.endpoint.path) { await list.load(maxAge: 30) }
    }

    /// "Jo Park", "Jo Park and Alex Chen", "Dr. Okafor, Jo Park and 22 others".
    static func names(_ all: [String], of total: Int) -> String {
        if total <= 2 || total <= all.count && all.count <= 3 { return all.formatted() }
        return all.prefix(2).joined(separator: ", ") + " and \(count(total - min(2, all.count), "other"))"
    }

    /// Who wrote, and to how many: "Dr. Okafor, to 24 people".
    private func who(_ c: Conversation, _ others: [User]) -> String {
        guard let first = others.first else { return "You" }
        let n = max(others.count, c.audience?.count ?? 0)
        if scope == .sent { return "To " + Self.names(others.map(\.label), of: n) }
        return n < 4 ? others.map(\.label).formatted() : "\(first.label), to \(n) people"
    }
    private func place(_ c: Conversation) -> String? { c.contextCode.map { $0.replacingOccurrences(of: "course_", with: "courses/").replacingOccurrences(of: "group_", with: "groups/") }.flatMap { $0.hasPrefix("courses/") || $0.hasPrefix("groups/") ? $0 : nil } }

    private var column: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Choice(label: "Folder", value: $scope, options: Scope.allCases.map { ($0, $0.rawValue.capitalized) }).fixedSize()
                Choice(label: "Course", value: $course, options: [(nil, "Every course")] + library.active.map { ($0.id, library.shortName($0)) })
                Spacer(minLength: 0)
                IconButton("write", "New message") { writing = true }.keyboardShortcut("n", modifiers: [.command, .shift])
            }.padding(.horizontal, 12).frame(height: 50)
            Field(prompt: "Find by subject or name", text: $find, icon: "search").padding([.horizontal, .bottom], 12)
            Loaded(list) { all in
                let me = library.query(API.me).value?.id
                let shown = all.filter { c in find.isEmpty || "\(c.subject ?? "") \(c.lastMessage ?? "") \((c.participants ?? []).map(\.label).joined())".localizedCaseInsensitiveContains(find) }
                ScrollView {
                    LazyVStack(spacing: 1) {
                        if shown.isEmpty { Empty("note", find.isEmpty ? scope.none : "No matches in \(scope.rawValue.capitalized)") }
                        if !writing, !["message", "subject", "people"].allSatisfy({ library.desk.words("compose//" + $0).wrappedValue.isEmpty }) {
                            Button { writing = true } label: {
                                HStack(spacing: 11) {
                                    Icon("write", size: 18).foregroundStyle(Color.ink).frame(width: 32)
                                    VStack(alignment: .leading, spacing: 2) { Text("Draft").font(.geist(14, .medium)).foregroundStyle(Color.ink); Text(["subject", "message"].map { library.desk.words("compose//" + $0).wrappedValue }.first { !$0.isEmpty } ?? "Not written yet").font(.geist(13)).lineLimit(1) }
                                    Spacer(minLength: 0)
                                }.padding(10).rowHover()
                            }.buttonStyle(.plain)
                        }
                        ForEach(shown) { c in
                            let others = (c.participants ?? []).filter { $0.id != me }, unread = c.workflowState == "unread"
                            Button { chosen = c.id; writing = false; if unread { list.patch { l in if let i = l.firstIndex(where: { $0.id == c.id }) { l[i].workflowState = "read" } } } } label: {
                                HStack(alignment: .top, spacing: 11) {
                                    Avatar(user: others.first ?? c.participants?.first, size: 32)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack { Text(who(c, others)).font(.geist(14, unread ? .medium : .regular)).foregroundStyle(Color.ink).lineLimit(1); Spacer(minLength: 4); if unread { Circle().fill(Color.focus).frame(width: 7, height: 7).accessibilityLabel("Unread") }; Text([c.lastMessageAt, c.lastAuthoredMessageAt].compactMap { $0 }.max()?.ago ?? "").font(.geist(12)) }
                                        HStack(spacing: 6) { Text(c.subject?.isEmpty == false ? c.subject! : "No subject").font(.geist(13, unread ? .medium : .regular)).foregroundStyle(Color.ink).lineLimit(1); if c.properties?.contains("attachments") == true { Icon("paperclip", size: 13).accessibilityLabel("Has a file") } }
                                        HStack { Text(c.lastMessage ?? c.lastAuthoredMessage ?? "").font(.geist(13)).lineLimit(1); Spacer(minLength: 0); if c.starred == true { Icon("favoriteOn", size: 14) }; if course == nil, let from = place(c) { ContextMark(context: from, size: 14).help(library.name(from)).accessibilityLabel(library.name(from)) } }
                                    }
                                }.padding(10).rowHover(chosen == c.id)
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 6).padding(.bottom, 10)
                }
            }
        }
    }
}

private struct ConversationView: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var id: Int, changed: () -> Void, gone: () -> Void
    private var key: String { "conversation/\(id)" }
    private var reply: String { get { library.desk.words(key).wrappedValue } nonmutating set { library.desk.words(key).wrappedValue = newValue } }
    private var files: [URL] { get { library.desk.files(key).wrappedValue } nonmutating set { library.desk.files(key).wrappedValue = newValue } }
    @State private var sending = false
    /// Who the reply goes to. Kept with the words, and settled at the first of them, so it never changes underneath someone.
    private var chosen: Set<Int>? {
        get { let ids = library.desk.words(key + "/to").wrappedValue.split(separator: ",").compactMap { Int($0) }; return ids.isEmpty ? nil : Set(ids) }
        nonmutating set { library.desk.words(key + "/to").wrappedValue = (newValue ?? []).sorted().map(String.init).joined(separator: ",") }
    }
    /// The newest message when the reply was begun.
    private var since: Int? { get { Int(library.desk.words(key + "/at").wrappedValue) } nonmutating set { library.desk.words(key + "/at").wrappedValue = newValue.map(String.init) ?? "" } }
    @Environment(\.controlActiveState) private var active
    private var standing: ControlActiveState {
        #if DEBUG
        if Quiet.on { return .key }
        #endif
        return active
    }
    @State private var showing: Int?
    @State private var picking = false
    private var query: Query<Conversation> { library.query(API.conversation(id)) }
    var body: some View {
        Loaded(query) { c in
            let people = Dictionary((c.participants ?? []).map { ($0.id, $0) }) { a, _ in a }, me = library.query(API.me).value?.id, all = others(c), to = target(c)
            VStack(spacing: 0) {
                HStack(spacing: 2) {
                    VStack(alignment: .leading, spacing: 1) { Text(c.subject?.isEmpty == false ? c.subject! : "No subject").font(.geist(16, .medium)).foregroundStyle(Color.ink).lineLimit(1); HStack(spacing: 6) {
                            Audience(people: others(c), id: 0, showing: $showing) { Text("You and " + InboxView.names(others(c).map(\.label), of: others(c).count)).lineLimit(1) }
                            if let where_ = c.contextName, !where_.isEmpty { Text("in " + where_).lineLimit(1) }
                        }.font(.geist(13)) }
                    Spacer()
                    IconButton(c.starred == true ? "favoriteOn" : "favorite", c.starred == true ? "Remove star" : "Star") { put([("conversation[starred]", c.starred == true ? "false" : "true")]) }
                    IconButton("envelope.badge", "Mark unread") { put([("conversation[workflow_state]", "unread")], leave: true) }
                    IconButton("archive", c.workflowState == "archived" ? "Move to inbox" : "Archive") { put([("conversation[workflow_state]", c.workflowState == "archived" ? "read" : "archived")], leave: true) }
                    IconButton("trash", "Delete") {
                        let ask = NSAlert(); ask.messageText = "Delete this conversation?"; ask.informativeText = "It’s removed from your inbox for good. Other people keep their copy."; ask.addButton(withTitle: "Delete"); ask.addButton(withTitle: "Cancel")
                        guard ask.runModal() == .alertFirstButtonReturn else { return }
                        Task { if await library.change({ try await CanvasClient.shared.send("DELETE", "/api/v1/conversations/\(id)") }) { gone(); changed() } }
                    }
                }.padding(.leading, 20).padding(.trailing, 10).frame(height: 58).hairline(.bottom)
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        ForEach((c.messages ?? []).reversed()) { m in
                            HStack(alignment: .top, spacing: 12) {
                                Avatar(user: m.authorId.flatMap { people[$0] }, size: 32)
                                VStack(alignment: .leading, spacing: 5) {
                                    let to = (m.participatingUserIds ?? []).filter { $0 != m.authorId }.map { people[$0] ?? User(id: $0) }
                                    HStack(spacing: 6) {
                                        Text(m.authorId == me ? "You" : m.authorId.flatMap { people[$0]?.label } ?? "Someone").font(.geist(14, .medium)).foregroundStyle(Color.ink)
                                        if !to.isEmpty { Audience(people: to, id: m.id, showing: $showing) { Text(sent(to, me, group: all.count > 1)).lineLimit(1) }.font(.geist(13)) }
                                        Spacer(minLength: 6)
                                        Text(m.createdAt?.ago ?? "").font(.geist(13)).fixedSize()
                                    }
                                    if let media = m.mediaComment { elsewhere(media.mediaType == "audio" ? "Voice message" : "Video message") }
                                    if !(m.body ?? "").isEmpty {
                                    Text(Self.linked(m.body ?? "")).foregroundStyle(Color.ink).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                    }
                                    ForEach(m.forwardedMessages ?? []) { f in
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text("Forwarded from " + (f.authorId.flatMap { people[$0]?.label } ?? "someone else")).font(.geist(13))
                                            Text(Self.linked(f.body ?? "")).foregroundStyle(Color.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                        }.padding(12).background(Color.tray, in: .rect(cornerRadius: 8))
                                    }
                                    ForEach(m.attachments ?? []) { f in Button { opener.openWindow(.item(.file(f.id, f.label, in: ""))) } label: { HStack { Icon("paperclip", size: 15); Text(f.label).foregroundStyle(Color.focus) } }.buttonStyle(.plain) }
                                }
                            }
                        }
                    }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
                }.defaultScrollAnchor(.bottom).defaultScrollAnchor(.top, for: .alignment)
                if c.cannotReply != true {
                    VStack(alignment: .leading, spacing: 8) {
                        Attached(files: library.desk.files(key))
                        if all.count > 1 {
                            if let since, let new = c.messages?.first, new.id > since, let from = new.authorId, from != me, !to.contains(from) {
                                Text("\(people[from]?.label ?? "Someone") just wrote. You’re still writing to \(name(to, all)).").font(.geist(13)).foregroundStyle(Color.ink)
                            }
                            HStack(spacing: 4) {
                                Text("To").padding(.trailing, 2)
                                let writer = author(c)
                                if let writer, let who = people[writer] { Pill(who.label, on: to == [writer]) { settle(c, [writer]) } }
                                Pill("Everyone, \(all.count) people", on: to.count == all.count) { settle(c, Set(all.map(\.id))) }
                                Pill(to.count == all.count || writer.map { to == [$0] } == true ? "Choose…" : name(to, all).sentence, on: !(to.count == all.count || writer.map { to == [$0] } == true)) { picking = true }
                                    .popover(isPresented: $picking, arrowEdge: .top) { Pick(people: all, chosen: .init(get: { to }, set: { settle(c, $0) })) }
                            }
                        }
                        HStack(alignment: .bottom, spacing: 8) {
                            IconButton("paperclip", "Attach files", size: 32) { pick(many: true) { files += $0 } }
                            TextField("", text: library.desk.words(key), prompt: .quiet("Reply"), axis: .vertical).labelsHidden().accessibilityLabel("Reply").textFieldStyle(.plain).lineLimit(1...10).foregroundStyle(Color.ink).padding(.vertical, 7)
                            Button(all.count < 2 ? "Send" : to.isEmpty ? "Choose who gets this" : to.count > 1 ? "Send to \(to.count) people" : "Send to \(name(to, all))") { send(c) }.buttonStyle(InkButton()).disabled(sending || to.isEmpty || reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).keyboardShortcut(.return, modifiers: .command)
                        }
                    }.padding(12).hairline()
                }
            }
            .onChange(of: reply.isEmpty) { if !reply.isEmpty, chosen == nil { settle(c, target(c)) } else if reply.isEmpty, files.isEmpty { chosen = nil; since = nil } }
            // Read only once it is really in front of someone.
            .task(id: "\(c.messages?.first?.id ?? 0)\(standing == .inactive)") {
                guard standing != .inactive, c.workflowState == "unread" else { return }
                if (try? await CanvasClient.shared.send("PUT", "/api/v1/conversations/\(id)", [("conversation[workflow_state]", "read")])) != nil { query.patch { $0.workflowState = "read" }; library.query(API.unread).patch { $0.unreadCount = $0.unreadCount.flatMap { Int($0) }.map { String(max(0, $0 - 1)) } }; try? await Task.sleep(for: .seconds(2)); changed() }
            }
        }
        .task { await query.refresh() }
        // Answers arrive while it is open.
        .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(45)); if standing != .inactive, !Task.isCancelled { await query.refresh() } } }
    }
    private func settle(_ c: Conversation, _ to: Set<Int>) { chosen = to; if since == nil { since = c.messages?.first?.id ?? 0 } }
    /// "Dr. Okafor", "everyone except Ada Brandt", "Jo Park, Ben Cole and 3 others".
    private func name(_ to: Set<Int>, _ all: [User]) -> String {
        if to.count == all.count { return "everyone" }
        let out = all.filter { !to.contains($0.id) }
        if out.count < 4, to.count > out.count { return "everyone except " + out.map(\.label).formatted() }
        return InboxView.names(all.filter { to.contains($0.id) }.map(\.label), of: to.count)
    }
    private func elsewhere(_ what: String) -> some View { Button { opener.openWindow(.item(.web("\(origin(library.domain))/conversations?#filter=type=inbox&id=\(id)", "Inbox on Canvas"))) } label: { HStack { Icon("play", size: 15); Text(what + ", open on Canvas").foregroundStyle(Color.focus) } }.buttonStyle(.plain) }
    private func others(_ c: Conversation) -> [User] { let me = library.query(API.me).value?.id; return (c.participants ?? []).filter { $0.id != me } }
    private func author(_ c: Conversation) -> Int? { let ids = Set(others(c).map(\.id)); return c.messages?.first { $0.authorId.map(ids.contains) ?? false }?.authorId }
    /// An announcement gets a private answer; a handful of people talking keep talking to each other.
    private func target(_ c: Conversation) -> Set<Int> {
        let all = Set(others(c).map(\.id)), me = library.query(API.me).value?.id
        if let chosen { return chosen.intersection(all) }
        let led = c.participants?.first { $0.id == author(c) }?.part?.leads == true
        if all.count <= 7, !led || all.count < 3 { let last = Set((c.messages?.first?.participatingUserIds ?? []).filter { $0 != me }).intersection(all); return last.isEmpty ? all : last }
        return author(c).map { [$0] } ?? []
    }
    /// "to you", "to you and 23 others", "to Jo Park".
    private func sent(_ to: [User], _ me: Int?, group: Bool) -> String {
        let rest = to.filter { $0.id != me }
        if rest.count == to.count { return "to " + InboxView.names(rest.map(\.label), of: rest.count) }
        return rest.isEmpty ? (group ? "to you, not the group" : "to you") : rest.count == 1 ? "to you and \(rest[0].label)" : "to you and \(rest.count) others"
    }
    private static func linked(_ t: String) -> AttributedString {
        var out = AttributedString(t)
        let finder = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for m in finder?.matches(in: t, range: NSRange(t.startIndex..., in: t)) ?? [] { if let r = Range(m.range, in: out), let url = m.url { out[r].link = url; out[r].foregroundColor = .focus } }
        return out
    }
    private func put(_ form: CanvasClient.Form, leave: Bool = false) {
        let before = query.value?.workflowState == "archived" ? "archived" : "read"
        Task {
            guard await library.change({ try await CanvasClient.shared.send("PUT", "/api/v1/conversations/\(id)", form) }) else { return }
            if leave { gone() }
            await query.refresh(); changed()
            if leave, let to = form.first?.1, to != "unread" {
                library.say(to == "archived" ? "Archived" : "Moved to inbox") { Task { await library.change { try await CanvasClient.shared.send("PUT", "/api/v1/conversations/\(id)", [("conversation[workflow_state]", before)]) }; await query.refresh(); changed() } }
            }
        }
    }
    private func send(_ c: Conversation) {
        sending = true
        Task {
            let ok = await library.change {
                var form: CanvasClient.Form = [("body", reply)]
                if others(c).count > 1 { for who in target(c).sorted() { form.append(("recipients[]", String(who))) } }
                for f in files { form.append(("attachment_ids[]", String(try await CanvasClient.shared.upload(f, to: "/api/v1/users/self/files", extra: [("parent_folder_path", "conversation attachments")])))) }
                try await CanvasClient.shared.send("POST", "/api/v1/conversations/\(id)/add_message", form)
            }
            sending = false
            if ok { reply = ""; files = []; chosen = nil; since = nil; await query.refresh(); changed() }
        }
    }
}

/// A short line about who can see something, opening the full list.
private struct Audience<L: View>: View {
    var people: [User], id: Int
    @Binding var showing: Int?
    @ViewBuilder var label: L
    var body: some View {
        Button { showing = id } label: { label.contentShape(.rect) }.buttonStyle(.plain).allowsHitTesting(people.count > 1).help(people.count < 2 ? "" : "See everyone")
            .popover(isPresented: .init(get: { showing == id }, set: { if !$0 { showing = nil } }), arrowEdge: .bottom) {
                ScrollView { LazyVStack(alignment: .leading, spacing: 2) { ForEach(people) { p in HStack(spacing: 9) { Avatar(user: p, size: 24); Text(p.label).foregroundStyle(Color.ink); Spacer(minLength: 0) }.padding(.horizontal, 8).frame(height: 32) } }.padding(8) }
                    .frame(width: 260, height: min(CGFloat(people.count) * 34 + 16, 360)).font(.geist())
            }
    }
}

private struct Pill: View {
    var text: String, on: Bool, act: () -> Void
    init(_ text: String, on: Bool, act: @escaping () -> Void) { self.text = text; self.on = on; self.act = act }
    var body: some View {
        Button(action: act) { Text(text).font(.geist(13, on ? .medium : .regular)).foregroundStyle(on ? Color.ink : Color.second).lineLimit(1).padding(.horizontal, 10).frame(height: 28).background(on ? Color.focus.opacity(0.16) : Color.tray, in: .rect(cornerRadius: 7)).contentShape(.rect) }
            .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct Pick: View {
    var people: [User]
    @Binding var chosen: Set<Int>
    @State private var find = ""
    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                if people.count > 8 { Field(prompt: "Find someone", text: $find, icon: "search") } else { Text(count(chosen.count, "person", "people")).padding(.leading, 6); Spacer(minLength: 0) }
                Button(chosen.count == people.count ? "Clear" : "All") { chosen = chosen.count == people.count ? [] : Set(people.map(\.id)) }.buttonStyle(QuietButton(height: 32))
            }.padding([.horizontal, .top], 10)
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(people.filter { find.isEmpty || $0.label.localizedCaseInsensitiveContains(find) }) { p in
                        let on = chosen.contains(p.id)
                        Button { chosen = chosen.symmetricDifference([p.id]) } label: {
                            HStack(spacing: 9) { Image(systemName: on ? "checkmark.square.fill" : "square").foregroundStyle(on ? Color.focus : Color.second); Avatar(user: p, size: 24); Text(p.label).foregroundStyle(Color.ink); Spacer(minLength: 0); if let part = p.part, part != .student { Text(part.rawValue).font(.geist(13)) } }.padding(.horizontal, 8).frame(height: 34).rowHover()
                        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }.padding(.horizontal, 6).padding(.bottom, 8)
            }.frame(height: min(CGFloat(people.count) * 35 + 8, 300))
        }.frame(width: 340).font(.geist())
    }
}

private struct Attached: View {
    @Binding var files: [URL]
    var body: some View {
        if !files.isEmpty { FlowRow { ForEach(files, id: \.self) { f in HStack(spacing: 4) { Icon("paperclip", size: 14); Text(f.lastPathComponent).font(.geist(13)).lineLimit(1); IconButton("close", "Remove \(f.lastPathComponent)", size: 20) { files.removeAll { $0 == f } } }.padding(.leading, 8).padding(.trailing, 3).frame(height: 28).background(Color.tray, in: .rect(cornerRadius: 7)) } } }
    }
}

struct ComposeView: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    @Environment(\.dismiss) private var dismiss
    /// "id|name", or empty.
    var to: String, context: String
    /// Called with the conversation that was made, or nothing if the message was dropped.
    var done: ((Int?) -> Void)?
    private var key: String { "compose/" + to }
    private func kept(_ part: String) -> Binding<String> { library.desk.words(key + "/" + part) }
    /// "courses/12" or "groups/3": who can be written to, and where the conversation is filed.
    private var place: String? { get { let c = kept("course").wrappedValue; return c.isEmpty ? nil : Int(c) != nil ? "courses/" + c : c } nonmutating set { kept("course").wrappedValue = newValue ?? "" } }
    private var people: [Recipient] {
        get { kept("people").wrappedValue.split(separator: "\n").compactMap { let p = $0.split(separator: "|", maxSplits: 2).map(String.init); return p.count >= 2 ? Recipient(id: p[0], name: p[1], userCount: p.count > 2 ? Int(p[2]) : nil) : nil } }
        nonmutating set { kept("people").wrappedValue = newValue.map { "\($0.id)|\($0.name ?? "")" + ($0.userCount.map { "|\($0)" } ?? "") }.joined(separator: "\n") }
    }
    @State private var find = ""
    @State private var found: [Recipient] = []
    @State private var looking = false
    @State private var browsing = false
    @FocusState private var typing: Bool
    private var subject: String { kept("subject").wrappedValue }
    private var message: String { kept("message").wrappedValue }
    private var files: [URL] { get { library.desk.files(key).wrappedValue } nonmutating set { library.desk.files(key).wrappedValue = newValue } }
    private func clear() { for p in ["course", "people", "subject", "message"] { kept(p).wrappedValue = "" }; files = [] }
    @State private var sending = false
    @State private var apart = false
    @State private var sent: Int?
    var body: some View {
        if let sent { ConversationView(id: sent, changed: {}, gone: { dismiss() }) } else { form }
    }
    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            Choice(label: "Course or group", value: .init(get: { place }, set: { place = $0; people = []; browsing = $0 != nil }), options: [(nil, "Choose a course")] + ((library.active + library.past.filter { "courses/\($0.id)" == place }).map { ("courses/\($0.id)", library.shortName($0)) }) + (library.query(API.groups).value ?? []).filter { $0.concluded != true }.map { ("groups/\($0.id)", $0.name ?? "Group") }).fixedSize().padding(.leading, -9)
            if !people.isEmpty { FlowRow { ForEach(people) { p in HStack(spacing: 2) { Text((p.name ?? "") + (p.userCount.map { ", " + count($0, "person", "people") } ?? "")).font(.geist(13)).foregroundStyle(Color.ink); IconButton("close", "Remove \(p.name ?? "")", size: 20) { people.removeAll { $0.id == p.id } } }.padding(.leading, 9).padding(.trailing, 2).frame(height: 26).background(Color.focus.opacity(0.14), in: .rect(cornerRadius: 7)) } } }
            Field(prompt: people.isEmpty ? "To" : "Add someone", text: $find, icon: "people") { if let f = rows.first?.1.first { add(f) } }.focused($typing)
            if find.count > 1 || browsing, !rows.isEmpty || find.count > 1 {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if rows.isEmpty { Text(looking ? "Looking…" : "No one called “\(find)”" + (place.map { " in " + library.name($0) } ?? "")).padding(.horizontal, 12).frame(height: 38) }
                        ForEach(rows, id: \.0) { title, list in
                            if !title.isEmpty { Text(title).font(.geist(13, .medium)).padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4) }
                            ForEach(list) { r in Button { add(r) } label: { HStack { Text(r.name ?? "").foregroundStyle(Color.ink); Spacer(); if let n = r.userCount { Text(count(n, "person", "people")).font(.geist(13)) } }.padding(.horizontal, 12).frame(height: 34).rowHover(radius: 0) }.buttonStyle(.plain) }
                        }
                    }
                }.frame(maxHeight: 260).fixedSize(horizontal: false, vertical: rows.reduce(0) { $0 + $1.1.count + 1 } < 7).cardSurface()
            }
            Field(prompt: "Subject", text: kept("subject"))
            TextEditor(text: kept("message")).accessibilityLabel("Message").font(.geist(15)).foregroundStyle(Color.ink).scrollContentBackground(.hidden).padding(8).frame(minHeight: 160).cardSurface()
            Attached(files: library.desk.files(key))
            HStack {
                IconButton("paperclip", "Attach files", size: 32) { pick(many: true) { files += $0 } }
                if reach > 1 { Toggle("Separate copies, so people don’t see each other", isOn: $apart).font(.geist(13)).foregroundStyle(Color.ink) }
                Spacer()
                if !message.isEmpty || !people.isEmpty || !subject.isEmpty { Button("Discard") { clear(); if let done { done(nil) } else { dismiss() } }.buttonStyle(QuietButton()) }
                if sending { ProgressView().controlSize(.small) }
                Button(reach > 1 ? "Send to \(reach) people" : people.first?.name.map { "Send to \($0)" } ?? "Send", action: send).buttonStyle(InkButton()).disabled(sending || people.isEmpty || message.isEmpty).keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(20).frame(maxWidth: 760, maxHeight: .infinity, alignment: .top).frame(maxWidth: .infinity)
        .onAppear {
            if place == nil, context.contains("_") { place = context.replacingOccurrences(of: "course_", with: "courses/").replacingOccurrences(of: "group_", with: "groups/") }
            let parts = to.split(separator: "|", maxSplits: 1).map(String.init)
            if people.isEmpty, parts.count == 2 { people = [Recipient(id: parts[0], name: parts[1])] }
        }
        .onChange(of: typing) { if typing { browsing = true } else if find.isEmpty { Task { try? await Task.sleep(for: .milliseconds(250)); if !typing { browsing = false } } } }
        .task(id: place) { if let place { await library.query(API.people(place)).load(maxAge: 900) } }
        .task(id: "\(find)|\(place ?? "")") {
            guard find.count > 1 else { found = []; looking = false; return }
            looking = true
            try? await Task.sleep(for: .milliseconds(250)); guard !Task.isCancelled else { return }
            let q = library.query(API.recipients(find, in: place)); await q.load()
            if !Task.isCancelled { found = q.value ?? []; looking = false }
        }
    }
    /// Everyone in the course by what they do, narrowed by whatever has been typed.
    private var rows: [(String, [Recipient])] {
        let taken = Set(people.map(\.id)), me = library.query(API.me).value?.id
        func fits(_ t: String?) -> Bool { find.isEmpty || t?.localizedCaseInsensitiveContains(find) == true }
        var all: [(String, [Recipient])] = []
        if let place {
            let known = (library.query(API.people(place)).value ?? []).filter { $0.id != me && !taken.contains(String($0.id)) }
            for part in [User.Part.instructor, .assistant, .designer] {
                let these = known.filter { $0.part == part && (fits($0.label) || fits(part.rawValue) || part == .assistant && fits("TA")) }
                if !these.isEmpty { all.append((part.plural, these.map { .init(id: String($0.id), name: $0.label) })) }
            }
            let mine = (library.query(API.groups).value ?? []).filter { place == "courses/\($0.courseId ?? 0)" && fits($0.name) && !taken.contains("group_\($0.id)") }
            if !mine.isEmpty { all.append(("Your groups", mine.map { .init(id: "group_\($0.id)", name: $0.name, userCount: $0.membersCount.map { max($0 - 1, 1) }) })) }
            let rest = known.filter { $0.part == .student || $0.part == nil }.filter { fits($0.label) }
            if !rest.isEmpty { all.append((place.hasPrefix("groups/") ? "Members" : "Students", rest.map { .init(id: String($0.id), name: $0.label) })) }
        }
        let have = Set(all.flatMap { $0.1.map(\.id) }).union(taken), more = found.filter { !have.contains($0.id) && $0.id != me.map(String.init) }
        if !more.isEmpty { all.append((all.isEmpty ? "" : "Others", more)) }
        return all
    }
    private var reach: Int { people.reduce(0) { $0 + ($1.userCount ?? 1) } }
    private func add(_ r: Recipient) { people.append(r); find = ""; found = []; browsing = false }
    private func send() {
        sending = true
        Task {
            var made: [Conversation] = []
            let ok = await library.change {
                var form: CanvasClient.Form = people.map { ("recipients[]", $0.id) } + [("subject", subject), ("body", message), ("group_conversation", reach > 1 && !apart ? "true" : "false"), ("force_new", "true")]
                if let place { form.append(("context_code", place.replacingOccurrences(of: "courses/", with: "course_").replacingOccurrences(of: "groups/", with: "group_"))) }
                for f in files { form.append(("attachment_ids[]", String(try await CanvasClient.shared.upload(f, to: "/api/v1/users/self/files", extra: [("parent_folder_path", "conversation attachments")])))) }
                made = (try? Wire.decoder.decode([Conversation].self, from: try await CanvasClient.shared.send("POST", "/api/v1/conversations", form))) ?? []
            }
            sending = false
            guard ok else { return }
            library.say(reach > 1 ? "Sent to \(reach) people" : "Sent to \(people.first?.name ?? "them")")
            clear()
            let one = made.count == 1 ? made[0].id : nil
            if let done { done(one) } else if let one { sent = one } else { dismiss() }
        }
    }
}

extension String { var sentence: String { prefix(1).uppercased() + dropFirst() } }
