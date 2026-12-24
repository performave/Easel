import SwiftUI

struct Sidebar: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var wide: Bool
    var toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 1) {
                row("Home", .home) { Icon("home") }
                row("Calendar", .calendar) { Icon("calendar") }
                row("Inbox", .inbox, badge: library.query(API.unread).value?.unreadCount.flatMap(Int.init) ?? 0) { Icon("note") }
                row("Grades", .grades) { Icon("barChart") }
                row("Courses", .courses) { Icon("notebook") }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    group("Courses") {
                        ForEach(library.pinned) { c in
                            let context = "courses/\(c.id)"
                            row(library.shortName(c), .workspace(.init(context: context, assignment: nil, title: library.shortName(c)))) { ContextMark(context: context) }
                                .contextMenu { CourseMenu(course: c) }
                        }
                    }
                    let groups = (library.query(API.groups).value ?? []).filter { $0.concluded != true }
                    if !groups.isEmpty {
                        group("Groups") {
                            ForEach(groups) { g in row(g.name ?? "Group", .workspace(.init(context: "groups/\(g.id)", assignment: nil, title: g.name ?? "Group"))) { ContextMark(context: "groups/\(g.id)") } }
                        }
                    }
                    if !library.desk.openWork.isEmpty {
                        group("Open") {
                            ForEach(library.desk.openWork) { w in
                                row(w.title, .workspace(w), close: { library.desk.closeWork(w); if opener.workspace == w { opener.go(.home, apart: false) } }) { if wide { ContextMark(context: w.context) } else { WorkTile(work: w) } }
                            }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
            IconButton("pages", wide ? "Collapse sidebar" : "Expand sidebar", size: 34, action: toggle).padding(.leading, 5)
        }
        .padding(.top, 52).padding(.horizontal, 10).padding(.bottom, 10)
        .background { WindowHandle() }
        .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(120)); if !Task.isCancelled, NSApp.occlusionState.contains(.visible) { await library.query(API.unread).refresh() } } }
    }

    private func group(_ title: String, @ViewBuilder _ rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            if wide { Text(title).font(.geist(13)).padding(.leading, 10).padding(.bottom, 3).fixedSize() } else { Color.hairline.frame(height: 1).padding(.horizontal, 14).padding(.bottom, 8) }
            rows()
        }
    }

    private func row(_ title: String, _ route: Route, badge: Int = 0, close: (() -> Void)? = nil, @ViewBuilder icon: () -> some View) -> some View {
        SideRow(title: title, route: route, badge: badge, wide: wide, close: close, icon: icon())
    }
}

/// With no room for names, an assignment shows as a page with its first letters, so it never looks like its course.
private struct WorkTile: View {
    @Environment(Library.self) private var library
    var work: Workspace
    var body: some View {
        let words = work.title.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let short = (words.first?.prefix(1) ?? "") + (words.dropFirst().first { $0.first?.isNumber == true }?.prefix(2) ?? words.dropFirst().first?.prefix(1) ?? "")
        Text(short.uppercased()).font(.geist(10, .semibold)).foregroundStyle(Color.ink).frame(width: 22, height: 26)
            .background(library.color(work.context).opacity(0.28), in: .rect(cornerRadius: 5)).overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(library.color(work.context).opacity(0.8)) }.padding(.horizontal, -2)
    }
}

private struct SideRow<I: View>: View {
    @Environment(Opener.self) private var opener
    @Environment(Library.self) private var library
    var title: String, route: Route, badge: Int, wide: Bool
    var close: (() -> Void)?
    var icon: I
    @State private var over = false
    var body: some View {
        let on = opener.route == route
        Button { opener.go(route) } label: {
            HStack(spacing: 10) {
                icon.overlay(alignment: .topTrailing) { if badge > 0, !wide { Circle().fill(Color.focus).frame(width: 7, height: 7).offset(x: 3, y: -2) } }
                if wide {
                    Text(title).font(.geist(14, on ? .medium : .regular)).foregroundStyle(on ? Color.ink : Color.second).lineLimit(1)
                    Spacer(minLength: 0)
                    if badge > 0 { Text("\(badge)").font(.geist(13)) }
                }
            }
            .padding(.horizontal, wide ? 10 : 17)
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .rowHover(on)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if wide, over, close != nil || route.opensApart {
                HStack(spacing: 0) {
                    if route.opensApart { IconButton("openOutside", "Open in a new window", size: 26) { opener.go(route, apart: true) } }
                    if let close { IconButton("close", "Close", size: 26, action: close) }
                }
                .background(Color.shell, in: .rect(cornerRadius: 7)).padding(.trailing, 4)
            }
        }
        .onHover { over = $0 }
        .help(wide ? "" : title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
private extension Route { var opensApart: Bool { self != .home } }

struct CourseMenu: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var course: Course
    var body: some View {
        let context = "courses/\(course.id)"
        Button("Open in a new window") { opener.go(.workspace(.init(context: context, assignment: nil, title: library.shortName(course))), apart: true) }
        Divider()
        Button("Rename…") { opener.renaming = course }
        Menu("Color") {
            ForEach([("Blue", 0x5aa7e8), ("Green", 0x7fca5e), ("Orange", 0xff9f45), ("Pink", 0xff6a8c), ("Violet", 0xa98be6), ("Teal", 0x3fc1b0), ("Yellow", 0xe2b93b), ("Red", 0xe5484d)] as [(String, UInt32)], id: \.0) { name, hex in
                Button(name) { Task { await library.setColor(context, NSColor(hex: hex)) } }
            }
        }
        Menu("Icon") {
            ForEach(["flask", "benzene", "beaker", "dna", "leaf", "brain", "newtonsCradle", "planet", "pi", "integral", "barChart", "braces", "chip", "wrench", "film", "camera", "music", "palette", "megaphone", "quill", "read", "pieChart", "money", "gavel", "museum", "scroll", "people", "map", "translate", "stethoscope", "ball", "microscope", "notebook"], id: \.self) { name in
                Button(name.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression).capitalized) { library.desk.setMark(context, name) }
            }
            Divider()
            Button("Automatic") { library.desk.setMark(context, nil) }
        }
        Divider()
        Button(course.isFavorite == true ? "Remove from sidebar" : "Keep in sidebar") { Task { await library.setStar(course, course.isFavorite != true) } }
    }
}

/// ⌘K: every course, assignment, page and file Easel has seen, and what is open.
struct SearchPanel: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    @State private var text = ""
    @State private var at = 0
    @FocusState private var focused: Bool
    struct Hit: Identifiable { var id: String; var title: String; var context: String; var icon: String?; var route: Route?; var item: Item?; var place: String? }
    @State private var reading = true

    var body: some View {
        let hits = find()
        ZStack(alignment: .top) {
            Color.black.opacity(0.08).ignoresSafeArea().onTapGesture { opener.searching = false }
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Icon("search", size: 20)
                    TextField("", text: $text, prompt: .quiet("Search every course")).labelsHidden().accessibilityLabel("Search every course").textFieldStyle(.plain).font(.geist(17)).foregroundStyle(Color.ink).focused($focused)
                        .onSubmit { if hits.indices.contains(at) { choose(hits[at]) } }
                        .onKeyPress(.downArrow) { at = min(at + 1, hits.count - 1); return .handled }
                        .onKeyPress(.upArrow) { at = max(at - 1, 0); return .handled }
                        .onKeyPress(.escape) { opener.searching = false; return .handled }
                }
                .padding(.horizontal, 18).frame(height: 56)
                Color.hairline.frame(height: 1)
                if hits.isEmpty { Text(reading ? "Still looking through your courses" : "No matches in assignments, modules, pages, files or discussions").foregroundStyle(Color.ink).padding(.horizontal, 18).frame(minHeight: 90) } else {
                    ScrollViewReader { reader in
                        ScrollView {
                            LazyVStack(spacing: 1) {
                                ForEach(Array(hits.enumerated()), id: \.1.id) { i, hit in
                                    Button { choose(hit) } label: {
                                        HStack(spacing: 12) {
                                            if let icon = hit.icon { Icon(icon) } else { ContextMark(context: hit.context) }
                                            VStack(alignment: .leading, spacing: 1) { Text(hit.title).foregroundStyle(Color.ink).lineLimit(1); if let place = hit.place { Text(place).font(.geist(13)).lineLimit(1) } }
                                            Spacer()
                                            if !hit.context.isEmpty { Text(library.name(hit.context)).font(.geist(13)).lineLimit(1) }
                                        }
                                        .padding(.horizontal, 10).frame(height: hit.place == nil ? 38 : 48).rowHover(i == at, radius: 10)
                                    }.buttonStyle(.plain)
                                }
                            }.padding(8)
                        }
                        .frame(maxHeight: 420).fixedSize(horizontal: false, vertical: true)
                        .onChange(of: at) { if hits.indices.contains(at) { reader.scrollTo(hits[at].id) } }
                    }
                }
            }
            .frame(maxWidth: 600).background(Color.card, in: .rect(cornerRadius: 16)).clipShape(.rect(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.ring) }.shadow(color: .black.opacity(0.18), radius: 30, y: 12)
            .padding(.top, 110).padding(.horizontal, 20)
        }
        .onAppear { focused = true }
        .onChange(of: text) { at = 0 }
        .task(id: library.active.map(\.id)) {
            await withTaskGroup(of: Void.self) { group in
                for c in library.active { group.addTask { await library.query(API.modules(c.id)).load(maxAge: 1800) }; group.addTask { await library.query(API.assignmentGroups(c.id)).load(maxAge: 1800) }; group.addTask { await library.query(API.fullPages("courses/\(c.id)")).load(maxAge: 1800) }; group.addTask { await library.query(API.allFiles("courses/\(c.id)")).load(maxAge: 1800) }; group.addTask { await library.query(API.topics("courses/\(c.id)", announcements: false)).load(maxAge: 1800) }; group.addTask { await library.query(API.topics("courses/\(c.id)", announcements: true)).load(maxAge: 1800) } }
            }
            reading = false
        }
    }

    private func choose(_ hit: Hit) {
        opener.searching = false
        if let route = hit.route { opener.go(route) } else if let item = hit.item { opener.open(item) }
    }

    private func find() -> [Hit] {
        var all: [Hit] = []
        if let w = opener.workspace, w.isWork {
            all += Materials.of(w).groups.flatMap(\.items).map { Hit(id: "m" + $0.id, title: $0.title, context: "", icon: $0.icon, item: $0) }
        }
        all += library.desk.openWork.map { Hit(id: "w" + $0.id, title: $0.title, context: $0.context, route: .workspace($0)) }
        all += (library.active + library.past).map { Hit(id: "c\($0.id)", title: library.shortName($0), context: "", icon: library.markName("courses/\($0.id)"), route: .workspace(.init(context: "courses/\($0.id)", assignment: nil, title: library.shortName($0)))) }
        all += [("Home", Route.home, "home"), ("Calendar", .calendar, "calendar"), ("Inbox", .inbox, "note"), ("Grades", .grades, "barChart"), ("Courses", .courses, "notebook")].map { Hit(id: "r" + $0.0, title: $0.0, context: "", icon: $0.2, route: $0.1) }
        let words = text.lowercased().split(separator: " ").map(String.init)
        if !words.isEmpty {
            for c in library.active + (opener.workspace?.course.flatMap { id in library.past.first { $0.id == id } }.map { [$0] } ?? []) {
                let context = "courses/\(c.id)"
                all += (library.query(API.assignmentGroups(c.id)).value ?? []).flatMap { $0.assignments ?? [] }.map { Hit(id: "a\($0.id)", title: $0.title, context: context, icon: "checklist", route: .workspace(.init(context: context, assignment: $0.id, title: $0.title))) }
                all += (library.query(API.modules(c.id)).value ?? []).flatMap { m in (m.items ?? []).compactMap { Materials.item($0, context, library.domain) }.filter { $0.kind != .assignment }.map { Hit(id: "i" + $0.id, title: $0.title, context: context, icon: $0.icon, item: $0, place: "In " + (m.name ?? "a module")) } }
let pages = library.query(API.fullPages(context)).value ?? []
                all += pages.map { let i = Item.page($0.url ?? "", $0.title ?? "Page", in: context); return Hit(id: "i" + i.id, title: i.title, context: context, icon: i.icon, item: i) }
                // Files often sit behind a page and nowhere else.
                for p in pages { for m in (p.body ?? "").matches(of: /<a\b[^>]*href="([^"]*\/files\/\d+[^"]*)"[^>]*>(.*?)<\/a>/) { if let i = CanvasLink.item(String(m.1), title: String(m.2).plain, domain: library.domain) { all.append(Hit(id: "i" + i.id, title: i.title, context: context, icon: i.icon, item: i, place: "On the page “\(p.title ?? "Page")”")) } } }
                all += (library.query(API.allFiles(context)).value ?? []).map { f in let i = Item.file(f.id, f.label, in: context); return Hit(id: "i" + i.id, title: i.title, context: context, icon: i.icon, item: i, place: f.updatedAt.map { "Changed \($0.ago)" }) }
                for news in [false, true] { all += (library.query(API.topics(context, announcements: news)).value ?? []).map { t in let i = Item(kind: .topic, context: context, ref: String(t.id), title: t.title ?? "Discussion"); return Hit(id: "i" + i.id, title: i.title, context: context, icon: news ? "megaphone" : i.icon, item: i, place: (news ? "Announcement" : "Discussion") + (t.postedAt.map { ", \($0.ago)" } ?? "")) } }
            }
        }
        var seen: Set<String> = []
        let found = all.filter { hit in
            let t = "\(hit.title) \(hit.context.isEmpty ? "" : library.name(hit.context))".lowercased()
            return words.allSatisfy(t.contains) && seen.insert(hit.item?.id ?? hit.route.map { "\($0.hashValue)" } ?? hit.id).inserted
        }
        guard let first = words.first else { return Array(found.prefix(14)) }
        return Array(found.sorted { a, b in (a.title.lowercased().hasPrefix(first) ? 0 : 1) < (b.title.lowercased().hasPrefix(first) ? 0 : 1) }.prefix(40))
    }
}
