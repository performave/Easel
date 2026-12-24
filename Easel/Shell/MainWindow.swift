import SwiftUI

struct MainWindow: View {
    @Environment(Library.self) private var library
    @Environment(\.openWindow) private var openWindow
    @State private var opener = Opener(kind: .main, route: .home)
    @SceneStorage("scope") private var scope = ""
    @SceneStorage("sidebar") private var wide = true
    @State private var drawer = false
    @State private var nickname = ""


    var body: some View {
        GeometryReader { frame in
            // Room for the pages comes first: names, then icons, then a button that slides the list over.
            let open = wide && frame.size.width > 1080, none = frame.size.width < 700
            HStack(spacing: 0) {
                if !none {
                    Sidebar(wide: open) { if frame.size.width > 1080 { wide.toggle() } else { drawer = true } }
                        .frame(width: open ? 228 : 72)
                }
                VStack(spacing: 0) {
                    TopBar(narrow: frame.size.width < 960, rail: !open, menu: none ? { drawer.toggle() } : nil)
                    RouteView(route: opener.route)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.panel)
                        .clipShape(.rect(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.hairline).allowsHitTesting(false) }
                        .padding([.trailing, .bottom], 8).padding(.leading, none ? 8 : 0)
                }
            }
            .overlay(alignment: .leading) {
                if drawer, !open {
                    ZStack(alignment: .leading) {
                        Color.black.opacity(0.1).contentShape(.rect).onTapGesture { drawer = false }
                        Sidebar(wide: true) { drawer = false }.frame(width: 240).background(Color.shell).overlay(alignment: .trailing) { Color.hairline.frame(width: 1) }
                    }.transition(.opacity)
                }
            }
            .onChange(of: opener.route) { drawer = false }
            .animation(.snappy(duration: 0.28), value: open).animation(.snappy(duration: 0.2), value: drawer)
        }
        .ignoresSafeArea()
        .background(WindowSetup(name: "main", title: opener.route.title(library)) { opener.window = $0 })
        .overlay { if opener.searching { SearchPanel() } }
        .alert("Rename course", isPresented: .init(get: { opener.renaming != nil }, set: { if !$0 { opener.renaming = nil } }), presenting: opener.renaming) { c in
            TextField("Name", text: $nickname)
            Button("Rename") { Task { await library.setNickname(c, nickname) } }
            if c.originalName != nil { Button("Use the original") { Task { await library.setNickname(c, "") } } }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: opener.renaming) { if let c = opener.renaming { nickname = library.shortName(c) } }
        .environment(opener)
        .focusedSceneValue(\.opener, opener)
        .onAppear {
            opener.library = library
            opener.present = { openWindow(id: "single", value: $0) }
            // The first main window keeps the layout everyone starts from; any others keep their own.
            if library.main == nil || library.main === opener { library.main = opener; scope = "" } else if scope.isEmpty { scope = "main-\(UUID().uuidString)|" }
            opener.scope = scope
            if let to = library.landing { library.landing = nil; opener.go(to, apart: false) }
            #if DEBUG
            Demo.steer(opener, library)
            #endif
        }
        .onDisappear { if !AppEnd.near { library.desk.forget(scope: scope); if library.main === opener { library.main = nil } } }
    }
}

/// Anything on its own, without the sidebar.
struct SingleWindow: View {
    @Environment(Library.self) private var library
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    var ticket: Ticket
    @State private var opener: Opener
    init(ticket: Ticket) { self.ticket = ticket; _opener = State(initialValue: Opener(kind: .single, route: ticket.route, scope: ticket.id.uuidString + "|")) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if !opener.trail.isEmpty { IconButton("chevronLeft", "Back") { opener.back() } }
                if case .item(let item) = opener.route {
                    ItemTitle(item: item)
                    Spacer(minLength: 8)
                    ItemActions(item: item)
                    if item.kind != .account { IconButton("dockPane", "Put back in the main window") { library.putBack(item) { openWindow(id: "main") }; dismiss() } }
                } else {
                    if let w = opener.workspace { ContextMark(context: w.context) }
                    Text(opener.route.title(library)).font(.geist(14, .medium)).foregroundStyle(Color.ink).lineLimit(1)
                    Spacer(minLength: 8)
                    if case .page(let w, _) = opener.route { IconButton("dockPane", "Put back in the main window") { let to = opener.route; if let main = library.main { if main.workspace != w { main.go(.workspace(w), apart: false) }; main.go(to, apart: false); main.window?.makeKeyAndOrderFront(nil) } else { library.landing = to; openWindow(id: "main") }; dismiss() } }
                }
                StaleNote()
                QuizClock()
                TileMenu()
            }
            .padding(.leading, 92).padding(.trailing, 10)
            .frame(height: 52)
            .background { WindowHandle() }
            Group {
                if case .item(let item) = opener.route { ItemView(item: item).background(Color.card) } else { RouteView(route: opener.route).background(Color.panel) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).hairline()
        }
        .ignoresSafeArea()
        .overlay { if opener.searching { SearchPanel() } }
        .environment(opener)
        .focusedSceneValue(\.opener, opener)
        .background(WindowSetup(name: "single", title: opener.route.title(library)) { opener.window = $0 })
        .onAppear {
            opener.library = library
            opener.present = { openWindow(id: "single", value: $0) }
            library.track(opener)
        }
        .onDisappear { library.lose(opener); if !AppEnd.near { library.shelve(Ticket(route: opener.route, id: ticket.id)) } }
    }
}

struct RouteView: View {
    var route: Route
    var body: some View {
        switch route {
        case .home: HomeView()
        case .calendar: CalendarView()
        case .inbox: InboxView()
        case .courses: CoursesView()
        case .grades: AllGradesView()
        case .workspace(let w): PageView(workspace: w).id(w.id)
        case .page(let w, let item): PageView(workspace: w, doing: item).id(w.id)
        case .item(let item): ItemView(item: item)
        case .compose(let to, let context): ComposeView(to: to, context: context)
        }
    }
}

extension Route {
    @MainActor func title(_ library: Library) -> String {
        switch self {
        case .home: "Home"
        case .calendar: "Calendar"
        case .inbox: "Inbox"
        case .courses: "Courses"
        case .grades: "Grades"
        case .workspace(let w): w.isWork ? library.query(API.assignment(w.course ?? 0, w.assignment ?? 0)).value?.title ?? w.title : library.name(w.context)
        case .page(let w, let i): i.kind == .quiz && w.isWork ? "Quiz" : i.title
        case .item(let i): i.title
        case .compose: "New message"
        }
    }
}

/// Says so when what is on screen came from last time.
struct StaleNote: View {
    @Environment(Library.self) private var library
    var body: some View {
        if Freshness.shared.failing {
            Button { Task { await library.refreshAll() } } label: { HStack(spacing: 6) { Icon("cloud", size: 16); Text(Freshness.shared.last.map { "Offline since \($0.time)" } ?? "Offline").font(.geist(13)).lineLimit(1) }.padding(.horizontal, 8).frame(height: 28).rowHover() }
                .buttonStyle(.plain).help("Try again").fixedSize()
        }
    }
}

private struct TopBar: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var narrow: Bool
    var rail: Bool
    var menu: (() -> Void)?
    var body: some View {
        HStack(spacing: 8) {
            if let menu { IconButton("sidebar.left", "Show sidebar", action: menu) }
            IconButton("chevronLeft", "Back") { opener.back() }.disabled(opener.trail.isEmpty).opacity(opener.trail.isEmpty ? 0.35 : 1)
            Crumbs(narrow: narrow)
            Spacer(minLength: 12)
            StaleNote()
            QuizClock()
            if narrow { IconButton("search", "Search") { opener.searching = true } } else {
                Button { opener.searching = true } label: {
                    HStack(spacing: 8) { Icon("search", size: 16); Text("Search"); Spacer(); Text("⌘K").font(.geist(13)) }
                        .padding(.horizontal, 10).frame(width: 210, height: 32).cardSurface()
                }.buttonStyle(.plain)
            }
            if menu == nil, opener.route != .home { IconButton("openOutside", "Open this in a new window") { opener.popOut() } }
            TileMenu()
            AccountMenu()
        }
        .padding(.leading, menu != nil ? 92 : rail ? 18 : 6).padding(.trailing, 10)
        .frame(height: 52)
        .background { WindowHandle() }
    }
}

/// Where you are, and the way back up: course, assignment, what you are doing in it.
private struct Crumbs: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var narrow: Bool
    var body: some View {
        HStack(spacing: 2) {
            if let w = opener.workspace {
                let course = Route.workspace(.init(context: w.context, assignment: nil, title: library.name(w.context)))
                step(course, narrow && opener.route != course ? "" : library.name(w.context), context: w.context)
                if w.isWork { arrow; step(.workspace(w), Route.workspace(w).title(library)) }
                if opener.doing != nil { arrow; step(opener.route, opener.route.title(library)) }
            } else { Text(opener.route.title(library)).font(.geist(14, .medium)).foregroundStyle(Color.ink).lineLimit(1).padding(.leading, 4) }
        }
    }
    private var arrow: some View { Icon("chevronRight", size: 12).foregroundStyle(Color.second) }
    private func step(_ to: Route, _ name: String, context: String? = nil) -> some View {
        let here = opener.route == to
        return Button { opener.go(to) } label: {
            HStack(spacing: 7) { if let context { ContextMark(context: context) }; if !name.isEmpty { Text(name).font(.geist(14, here ? .medium : .regular)).foregroundStyle(here ? Color.ink : Color.second).lineLimit(1).truncationMode(.middle) } }.frame(height: 28).padding(.horizontal, 6).rowHover()
        }.buttonStyle(.plain).allowsHitTesting(!here).layoutPriority(here ? 1 : 0).help(here ? "" : to.title(library))
    }
}

/// Bare chrome that moves the window. Sits behind the controls so it never takes their clicks.
struct WindowHandle: View { var body: some View { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) } }

/// Arranges every open Easel window.
struct TileMenu: View {
    @State private var showing = false
    var body: some View {
        IconButton("macwindow.on.rectangle", "Arrange windows", on: showing) { showing = true }
            .popover(isPresented: $showing, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    let count = Tiler.windows.count
                    HStack(spacing: 6) {
                        ForEach(Tiler.Layout.allCases.filter { count > 2 || $0 != .lead }) { layout in
                            Button { showing = false; DispatchQueue.main.async { Tiler.arrange(layout) } } label: {
                                VStack(spacing: 6) {
                                    Preview(layout: layout, count: max(2, min(count, 5)))
                                    Text(count > 2 || layout != .grid ? (layout == .lead ? "One large" : layout.title) : "Top and bottom").font(.geist(12)).foregroundStyle(Color.ink)
                                }
                                .frame(width: 104).padding(.vertical, 8).rowHover()
                            }.buttonStyle(.plain).disabled(count < 2)
                        }
                    }
                    if Tiler.canRestore {
                        Button { showing = false; DispatchQueue.main.async { Tiler.restore() } } label: {
                            HStack(spacing: 10) { Icon("undo", size: 16); Text("Put windows back").foregroundStyle(Color.ink); Spacer() }.padding(.horizontal, 10).frame(height: 32).rowHover()
                        }.buttonStyle(.plain)
                    }
                }
                .padding(8).font(.geist()).foregroundStyle(Color.second)
                .opacity(Tiler.windows.count < 2 ? 0.45 : 1)
            }
    }
    private struct Preview: View {
        var layout: Tiler.Layout, count: Int
        var body: some View {
            Canvas { context, size in
                for (i, r) in Tiler.frames(count, layout, in: CGRect(origin: .zero, size: CGSize(width: 720, height: 480))).enumerated() {
                    let k = size.width / 720, f = CGRect(x: r.minX * k, y: size.height - r.maxY * k, width: r.width * k, height: r.height * k).insetBy(dx: 0.6, dy: 0.6)
                    let p = Path(roundedRect: f, cornerRadius: 3)
                    context.fill(p, with: .color(i == 0 ? Color.focus.opacity(0.25) : Color.card)); context.stroke(p, with: .color(.second), lineWidth: 1)
                }
            }.frame(width: 72, height: 48)
        }
    }
}

private struct AccountMenu: View {
    @Environment(Library.self) private var library
    @Environment(AuthManager.self) private var auth
    @Environment(Opener.self) private var opener
    var body: some View {
        Menu {
            let me = library.query(API.me).value
            if let me { Text(me.label) }
            own(.settings); own(.notifications); own(.apps); own(.appointments); own(.history); own(.portfolios)
            Button("Files") { opener.open(.section(.files, in: "users/self"), apart: true) }
            Divider()
            Menu("Help") {
                ForEach(library.query(API.help).value ?? [], id: \.self) { link in
                    if let text = link.text, let url = link.url { Button(text) { opener.openWindow(.item(.web(url.hasPrefix("http") ? url : "\(origin(library.domain))\(url.hasPrefix("/") ? "" : "/")\(url)", text))) } }
                }
                page("All of Canvas", "/")
            }
            Divider()
            Button("Sign out") { Task { await auth.logout(library) } }
        } label: {
            Avatar(user: library.query(API.me).value, size: 30)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Account")
        .task { await library.query(API.help).load(maxAge: 86400) }
    }
    private func own(_ p: AccountPage) -> some View { Button(p.title) { opener.openWindow(.item(p.item)) } }
    private func page(_ name: String, _ path: String) -> some View {
        Button(name) { opener.openWindow(.item(.web("\(origin(library.domain))\(path)", name))) }
    }
}

struct Avatar: View {
    var user: User?
    var size: CGFloat = 32
    var body: some View {
        ZStack {
            Circle().fill(Color.tray)
            Text(user?.label.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined() ?? "").font(.geist(size * 0.38, .medium)).foregroundStyle(Color.second)
            if let address = user?.picture, let url = URL(string: address) { AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.clear } }
        }
        .frame(width: size, height: size).clipShape(.circle).overlay { Circle().strokeBorder(Color.hairline) }.accessibilityHidden(true)
    }
}
