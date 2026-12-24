import SwiftUI

// The parts of Canvas that belong to the person instead of a course.

struct Channel: Decodable, Identifiable, Hashable { var id: Int; var address: String?; var type: String?; var workflowState: String?; var position: Int? }
struct Preferences: Decodable {
    struct One: Decodable, Hashable { var notification: String?; var category: String?; var frequency: String? }
    var notificationPreferences: [One]
}
struct Visit: Decodable, Hashable { var assetCode: String?; var assetName: String?; var assetReadableCategory: String?; var contextType: String?; var contextId: Int?; var contextName: String?; var visitedUrl: String?; var visitedAt: Date? }
struct Settings: Decodable { var manualMarkAsRead: Bool? }
struct Portrait: Decodable, Hashable { var type: String?; var url: String?; var token: String?; var displayName: String? }
struct Portfolio: Decodable, Identifiable, Hashable { var id: Int; var name: String?; var `public`: Bool?; var updatedAt: Date? }
struct Profile: Decodable { var id: Int; var name: String?; var shortName: String?; var sortableName: String?; var primaryEmail: String?; var loginId: String?; var timeZone: String?; var bio: String?; var title: String?; var pronouns: String?; var avatarUrl: String?; var locale: String? }
struct SignUp: Decodable, Identifiable, Hashable {
    struct Slot: Decodable, Identifiable, Hashable { var id: Int; var startAt: Date?; var endAt: Date?; var reserved: Bool?; var availableSlots: Int?; var reserveUrl: String?; var childEvents: [Slot]?; var ownReservation: Bool? }
    var id: Int; var title: String?; var description: String?; var locationName: String?; var contextCodes: [String]?; var appointments: [Slot]?; var maxAppointmentsPerParticipant: Int?; var requiringAction: Bool?
}

extension API {
    static let settings = Endpoint<Settings>.one("/api/v1/users/self/settings")
    static let myProfile = Endpoint<Profile>.one("/api/v1/users/self/profile")
    static let channels = Endpoint<[Channel]>.list("/api/v1/users/self/communication_channels")
    static func preferences(_ channel: Int) -> Endpoint<Preferences> { .one("/api/v1/users/self/communication_channels/\(channel)/notification_preferences") }
    static let visits = Endpoint<[Visit]>.list("/api/v1/users/self/history")
    static let portraits = Endpoint<[Portrait]>.list("/api/v1/users/self/avatars")
    static let portfolios = Endpoint<[Portfolio]>.list("/api/v1/users/self/eportfolios")
    static let signUps = Endpoint<[SignUp]>.list("/api/v1/appointment_groups?scope=reservable&include[]=appointments&include[]=child_events")
}

enum AccountPage: String, CaseIterable {
    case settings, notifications, apps, history, appointments, portfolios
    var title: String { switch self { case .settings: "Settings"; case .notifications: "Notifications"; case .apps: "AI apps"; case .history: "History"; case .appointments: "Appointments"; case .portfolios: "ePortfolios" } }
    var icon: String { switch self { case .settings: "settings"; case .notifications: "bell"; case .apps: "plug"; case .history: "history"; case .appointments: "calendar"; case .portfolios: "briefcase" } }
    var item: Item { .init(kind: .account, context: "users/self", ref: rawValue, title: title) }
}

struct AccountDoc: View {
    var item: Item
    var body: some View {
        switch AccountPage(rawValue: item.ref) ?? .settings {
        case .settings: SettingsPane()
        case .notifications: NotificationPane()
        case .apps: AppsPane()
        case .history: HistoryPane()
        case .appointments: AppointmentPane()
        case .portfolios: PortfolioPane()
        }
    }
}

private struct SettingsPane: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    @State private var name = ""
    @State private var short = ""
    @State private var sortable = ""
    @State private var zone = ""
    @State private var filled = false
    @State private var saving = false
    @State private var address = ""
    @State private var removing: Channel?

    var body: some View {
        Loaded(library.query(API.myProfile)) { p in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 14) {
                        Avatar(user: library.query(API.me).value, size: 56)
                        VStack(alignment: .leading, spacing: 2) { Text(p.name ?? "").font(.geist(20, .medium)).foregroundStyle(Color.ink); Text([p.primaryEmail, p.loginId].compactMap { $0 }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: ", ")) }
                        Spacer()
                        let pictures = (library.query(API.portraits).value ?? []).filter { $0.url != nil }
                        if pictures.count > 1 { Menu("Change picture") { ForEach(pictures, id: \.self) { x in Button(x.displayName ?? x.type ?? "Picture") { change([("user[avatar][token]", x.token ?? "")]) } } }.fixedSize() }
                    }
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                        GridRow { Text("Full name"); Field(prompt: "Full name", text: $name) }
                        GridRow { Text("Display name"); Field(prompt: "Display name", text: $short) }
                        GridRow { Text("Sorted as"); Field(prompt: "Last, First", text: $sortable) }
                        GridRow { Text("Time zone"); Choice(label: "Time zone", value: $zone, options: zones(p.timeZone)).fixedSize() }
                    }
                    HStack { Button("Save") { change([("user[name]", name), ("user[short_name]", short), ("user[sortable_name]", sortable), ("user[time_zone]", zone)]) }.buttonStyle(InkButton()).disabled(saving || name.isEmpty || !changed(p)); if saving { ProgressView().controlSize(.small) } }
                    Tray("Ways to reach you") {
                        Rows(library.query(API.channels).value ?? []) { c in
                            HStack(spacing: 10) {
                                Icon(c.type == "push" ? "bell" : "note", size: 18).foregroundStyle(Color.ink)
                                Text(c.type == "push" ? "Canvas phone app" : c.address ?? "").foregroundStyle(Color.ink).lineLimit(1)
                                Spacer()
                                if c.workflowState == "unconfirmed" { Text("Check your email to confirm").font(.geist(13)).foregroundStyle(Color.soon) }
                                if c.type != "push" { IconButton("trash", "Remove \(c.address ?? "")", size: 26) { removing = c } }
                            }.padding(.leading, 12).padding(.trailing, 6).frame(height: 42)
                        }
                        HStack { Field(prompt: "Add an email address", text: $address, submit: add); Button("Add", action: add).buttonStyle(QuietButton()).disabled(!address.contains("@")) }.padding(8)
                    }
                    if let s = library.query(API.settings).value {
                        Toggle("Mark discussion replies as read by hand", isOn: .init(get: { s.manualMarkAsRead == true }, set: { on in
                            library.query(API.settings).patch { $0.manualMarkAsRead = on }
                            Task { await library.change { try await CanvasClient.shared.send("PUT", "/api/v1/users/self/settings", [("manual_mark_as_read", String(on))]) }; await library.query(API.settings).refresh() }
                        })).foregroundStyle(Color.ink)
                    }
                    Button("Passwords, language and connected apps") { opener.openWindow(.item(.web("\(origin(library.domain))/profile/settings", "Settings on Canvas"))) }.buttonStyle(.plain).foregroundStyle(Color.focus)
                }.padding(24).frame(maxWidth: 640, alignment: .leading).frame(maxWidth: .infinity)
            }
            .onAppear { if !filled { fill(p) } }
        }
        .task { async let a: Void = library.query(API.channels).load(), b: Void = library.query(API.settings).load(), c: Void = library.query(API.portraits).load(); _ = await (a, b, c) }
        .confirmationDialog("Remove \(removing?.address ?? "this address")?", isPresented: .init(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { c in
            Button("Remove", role: .destructive) { Task { await library.change { try await CanvasClient.shared.send("DELETE", "/api/v1/users/self/communication_channels/\(c.id)") }; await library.query(API.channels).refresh() } }
        } message: { _ in Text("Canvas will stop sending notifications there.") }
    }
    private func fill(_ p: Profile) { name = p.name ?? ""; short = p.shortName ?? p.name ?? ""; sortable = p.sortableName ?? ""; zone = p.timeZone ?? ""; filled = true }
    private func changed(_ p: Profile) -> Bool { name != p.name ?? "" || short != p.shortName ?? p.name ?? "" || sortable != p.sortableName ?? "" || zone != p.timeZone ?? "" }
    private func zones(_ own: String?) -> [(String, String)] {
        let common = ["America/New_York", "America/Chicago", "America/Denver", "America/Los_Angeles", "America/Anchorage", "Pacific/Honolulu", "Europe/London", "Europe/Paris", "Asia/Kolkata", "Asia/Shanghai", "Asia/Tokyo", "Australia/Sydney"]
        return (common + [own].compactMap { $0 }.filter { !common.contains($0) }).map { id in (id, TimeZone(identifier: id)?.localizedName(for: .generic, locale: .current) ?? id) }
    }
    private func change(_ form: CanvasClient.Form) {
        saving = true
        Task { if await library.change({ try await CanvasClient.shared.send("PUT", "/api/v1/users/self", form) }) { await library.query(API.myProfile).refresh(); await library.query(API.me).refresh(); if let p = library.query(API.myProfile).value { fill(p) } }; saving = false }
    }
    private func add() {
        let to = address.trimmingCharacters(in: .whitespaces)
        guard to.contains("@") else { return }
        Task { if await library.change({ try await CanvasClient.shared.send("POST", "/api/v1/users/self/communication_channels", [("communication_channel[address]", to), ("communication_channel[type]", "email")]) }) { address = "" }; await library.query(API.channels).refresh() }
    }
}

private struct NotificationPane: View {
    @Environment(Library.self) private var library
    @State private var channel = 0
    private let choices = [("immediately", "Right away"), ("daily", "Daily"), ("weekly", "Weekly"), ("never", "Never")]
    /// The order and wording people know from Canvas, with admin-only kinds left out.
    private let kinds: [(String, [String])] = [
        ("Course", ["due_date", "grading_policies", "course_content", "files", "announcement", "announcement_created_by_you", "grading", "invitation", "submission_comment", "blueprint_sync", "late_grading", "all_submissions"]),
        ("Discussions", ["discussion", "discussionentry", "discussion_mention"]),
        ("Messages", ["added_to_conversation", "conversation_message", "conversation_created"]),
        ("Calendar", ["student_appointment_signups", "appointment_availability", "appointment_cancelations", "calendar"]),
        ("Groups", ["membership_update"]), ("Conferences", ["recording_ready"])]
    var body: some View {
        Loaded(library.query(API.channels)) { channels in
            let own = channels.filter { $0.workflowState != "unconfirmed" }, id = channel == 0 ? own.first?.id ?? 0 : channel
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(own.first { $0.id == id }?.type == "push" ? "Alerts Canvas sends to its phone app. Easel doesn’t send any on this Mac." : "Emails Canvas sends you. Easel doesn’t send alerts on this Mac.").foregroundStyle(Color.ink)
                    if own.count > 1 { Choice(label: "Sent to", value: .init(get: { id }, set: { channel = $0 }), options: own.map { ($0.id, $0.type == "push" ? "Canvas phone app" : $0.address ?? "") }).fixedSize() } else { Text(own.first?.address ?? "") }
                    if id != 0 { table(id) } else { Empty("bell", "Add an email address in Settings first") }
                }.padding(24).frame(maxWidth: 640, alignment: .leading).frame(maxWidth: .infinity)
            }
        }
    }
    private func table(_ id: Int) -> some View {
        let q = library.query(API.preferences(id)), found = Dictionary(grouping: q.value?.notificationPreferences ?? []) { $0.category ?? "" }
        return VStack(spacing: 18) {
            if q.value == nil { ProgressView().controlSize(.small) }
            ForEach(kinds, id: \.0) { name, slugs in
                let shown = slugs.filter { found[$0] != nil }
                if !shown.isEmpty {
                    Tray(name) {
                        ForEach(shown, id: \.self) { slug in
                            HStack {
                                Text(label(slug)).foregroundStyle(Color.ink); Spacer()
                                Choice(label: label(slug), value: .init(get: { found[slug]?.first?.frequency ?? "never" }, set: { set(id, slug, $0) }), options: choices).fixedSize()
                            }.padding(.leading, 12).padding(.trailing, 4).frame(height: 42).overlay(alignment: .top) { if slug != shown.first { Color.hairline.frame(height: 1) } }
                        }
                    }
                }
            }
        }.task(id: id) { await q.load() }
    }
    private func label(_ slug: String) -> String {
        ["discussionentry": "Discussion replies", "discussion_mention": "Mentions of you", "discussion": "New discussions", "due_date": "Due dates", "announcement": "Announcements", "announcement_created_by_you": "Announcements you made", "invitation": "Invitations", "submission_comment": "Comments on your work", "grading": "Grades", "added_to_conversation": "Added to a conversation", "conversation_message": "New messages", "conversation_created": "Conversations you start", "calendar": "Calendar changes", "membership_update": "Membership changes", "recording_ready": "Recordings ready", "student_appointment_signups": "Appointment sign-ups", "appointment_availability": "New appointment times", "appointment_cancelations": "Cancelled appointments"][slug] ?? slug.replacingOccurrences(of: "_", with: " ").capitalized(first: true)
    }
    private func set(_ id: Int, _ slug: String, _ frequency: String) {
        let q = library.query(API.preferences(id))
        q.patch { p in for i in p.notificationPreferences.indices where p.notificationPreferences[i].category == slug { p.notificationPreferences[i].frequency = frequency } }
        Task { if await !library.change({ try await CanvasClient.shared.send("PUT", "/api/v1/users/self/communication_channels/\(id)/notification_preference_categories/\(slug)", [("notification_preferences[frequency]", frequency)]) }) { await q.refresh() } }
    }
}
private extension String { func capitalized(first: Bool) -> String { prefix(1).uppercased() + dropFirst() } }

private struct HistoryPane: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var body: some View {
        Loaded(library.query(API.visits)) { all in
            let visits = all.reduce(into: [Visit]()) { if $0.last?.visitedUrl != $1.visitedUrl { $0.append($1) } }
            let days = Dictionary(grouping: visits.filter { $0.visitedAt != nil }) { $0.visitedAt!.midnight }
            SectionList {
                if visits.isEmpty { Empty("history", "Nothing visited in the last three weeks") }
                ForEach(days.keys.sorted(by: >), id: \.self) { day in
                    Heading(Calendar.current.isDateInToday(day) ? "Today" : day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                    ForEach(days[day] ?? [], id: \.self) { v in
                        let to = v.visitedUrl.flatMap { CanvasLink.item($0, title: v.assetName ?? "", domain: library.domain) }
                        ListRow(icon: to?.icon ?? "page", title: v.assetName ?? "Page", detail: [v.contextName, v.visitedAt?.formatted(date: .omitted, time: .shortened)].compactMap { $0 }.joined(separator: ", "), item: to)
                    }
                }
            }
        }
    }
}

private struct AppointmentPane: View {
    @Environment(Library.self) private var library
    @State private var busy: Int?
    @State private var dropping: SignUp.Slot?
    private func own(_ s: SignUp.Slot) -> Int? { s.childEvents?.first { $0.ownReservation == true }?.id }
    private func time(_ s: SignUp.Slot) -> String { (s.startAt?.formatted(.dateTime.weekday(.wide).month().day()) ?? "") + ", " + [s.startAt, s.endAt].compactMap { $0?.formatted(date: .omitted, time: .shortened) }.joined(separator: " to ") }
    var body: some View {
        let query = library.query(API.signUps)
        Loaded(query) { groups in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if groups.isEmpty { Empty("calendar", "No appointments to sign up for") }
                    ForEach(groups) { g in
                        let booked = (g.appointments ?? []).filter { own($0) != nil }, limit = g.maxAppointmentsPerParticipant ?? .max
                        Tray(g.title ?? "Appointments") {
                            ForEach(booked) { s in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) { Text("You’re booked").font(.geist(14, .medium)); Text([time(s), g.locationName].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: ", ")) }.foregroundStyle(Color.ink)
                                    Spacer()
                                    if busy == s.id { ProgressView().controlSize(.small) } else { Button("Give up this time") { dropping = s }.buttonStyle(QuietButton(height: 28)) }
                                }.padding(12).background(Color.done.opacity(0.1)).hairline(.bottom)
                            }
                            if let facts = [g.locationName, g.contextCodes?.first.map { library.name($0.replacingOccurrences(of: "course_", with: "courses/").replacingOccurrences(of: "group_", with: "groups/")) }].compactMap({ $0?.isEmpty == false ? $0 : nil }).joined(separator: ", ") as String?, !facts.isEmpty { Text(facts).font(.geist(13)).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 9).hairline(.bottom) }
                            Rows((g.appointments ?? []).filter { own($0) == nil }) { s in slot(s, g, query, booked: booked, limit: limit) }
                        }
                    }
                }.padding(24).frame(maxWidth: 640).frame(maxWidth: .infinity)
            }
        }
        .confirmationDialog("Give up \(dropping.map(time) ?? "this time")?", isPresented: .init(get: { dropping != nil }, set: { if !$0 { dropping = nil } }), presenting: dropping) { s in
            Button("Give it up", role: .destructive) { if let id = own(s) { send(s.id, query) { try await CanvasClient.shared.send("DELETE", "/api/v1/calendar_events/\(id)") } } }
        } message: { _ in Text("Someone else may take it.") }
    }
    private func slot(_ s: SignUp.Slot, _ g: SignUp, _ query: Query<[SignUp]>, booked: [SignUp.Slot], limit: Int) -> some View {
        HStack {
            Text(time(s)).foregroundStyle(Color.ink)
            Spacer()
            if busy == s.id { ProgressView().controlSize(.small) }
            else if s.availableSlots == 0 { Text("Full").font(.geist(13)) }
            else if booked.count >= limit {
                // Canvas gives up the old time itself when asked to.
                if limit == 1 { Button("Switch to this time") { send(s.id, query) { try await CanvasClient.shared.send("POST", "/api/v1/calendar_events/\(s.id)/reservations", [("cancel_existing", "true")]) } }.buttonStyle(QuietButton(height: 28)) }
            }
            else { Button("Reserve") { send(s.id, query) { try await CanvasClient.shared.send("POST", "/api/v1/calendar_events/\(s.id)/reservations") } }.buttonStyle(QuietButton(height: 28)) }
        }.padding(.horizontal, 12).frame(height: 42)
    }
    private func send(_ id: Int, _ query: Query<[SignUp]>, _ work: @escaping () async throws -> Data) { busy = id; Task { await library.change { _ = try await work() }; await query.refresh(); busy = nil } }
}

private struct PortfolioPane: View {
    @Environment(Library.self) private var library
    var body: some View {
        Loaded(library.query(API.portfolios)) { all in
            SectionList {
                ForEach(all) { p in ListRow(icon: "briefcase", title: p.name ?? "Portfolio", detail: [p.public == true ? "Public" : "Private", p.updatedAt.map { "changed \($0.ago)" }].compactMap { $0 }.joined(separator: ", "), item: .web("\(origin(library.domain))/eportfolios/\(p.id)", p.name ?? "Portfolio")) }
                ListRow(icon: "plus", title: "New ePortfolio", item: .web("\(origin(library.domain))/dashboard/eportfolios", "ePortfolios"))
            }
        }
    }
}

// MARK: One person

struct PersonDoc: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var item: Item
    var body: some View {
        if let u = library.query(API.people(item.context)).value?.first(where: { $0.id == item.number }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 14) { Avatar(user: u, size: 64); VStack(alignment: .leading, spacing: 3) { Text(u.label).font(.geist(21, .medium)).foregroundStyle(Color.ink); Text([u.pronouns, Self.role(u)].compactMap { $0 }.joined(separator: ", ")) } }
                    if let bio = u.bio, !bio.isEmpty { Text(bio).foregroundStyle(Color.ink).textSelection(.enabled) }
                    Button("Message") { opener.openWindow(.compose("\(u.id)|\(u.label)", item.context.replacingOccurrences(of: "courses/", with: "course_").replacingOccurrences(of: "groups/", with: "group_"))) }.buttonStyle(InkButton())
                }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
            }
        } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity).task { await library.query(API.people(item.context)).load() } }
    }
    static func role(_ u: User) -> String? { ["TeacherEnrollment": "Teacher", "TaEnrollment": "Teaching assistant", "DesignerEnrollment": "Designer", "ObserverEnrollment": "Observer", "StudentEnrollment": "Student"][u.enrollments?.first?.type ?? ""] }
}
