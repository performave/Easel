import SwiftUI
import Observation

/// What a window was opened to show. Two windows on one course are two tickets.
struct Ticket: Codable, Hashable { var route: Route; var id = UUID() }

/// One per window. Holds that window's own layout and decides where something opens: beside
/// what you were reading, in this window, or in one of its own when ⌘ is held.
@MainActor @Observable
final class Opener {
    enum Kind { case main, single }
    let kind: Kind
    var route: Route { didSet { library?.track(self) } }
    /// What to scroll to and light up, bumped on every open so asking twice works twice.
    private(set) var reveal: (item: Item, tick: Int)?
    private(set) var trail: [Route] = []
    var searching = false
    var renaming: Course?
    @ObservationIgnored weak var library: Library?
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored var present: ((Ticket) -> Void)?
    @ObservationIgnored var scope: String

    init(kind: Kind, route: Route, scope: String = "") { self.kind = kind; self.route = route; self.scope = scope }

    // MARK: This window's layout

    private var rows: [String: [Item]] = [:]
    private var sections: [String: Section] = [:]
    private var widths: [String: CGFloat] = [:]

    /// Starts from this window's last layout, or from a copy of the main window's.
    func enter(_ w: Workspace) {
        guard let desk = library?.desk else { return }
        if widths.isEmpty { widths = desk.saved.widths.mapValues { CGFloat($0) } }
        if rows[w.id] == nil, let row = desk.columns(w, scope: scope) ?? desk.columns(w, scope: "") { rows[w.id] = row }
        if sections[w.context] == nil, let s = desk.section(w.context, scope: scope) ?? desk.section(w.context, scope: "") { sections[w.context] = s }
    }
    func started(_ w: Workspace) -> Bool { rows[w.id] != nil }
    func columns(_ w: Workspace) -> [Item] { rows[w.id] ?? [] }
    func setColumns(_ w: Workspace, _ items: [Item]) { rows[w.id] = items; library?.desk.setColumns(w, scope: scope, items) }
    func take(_ item: Item, from w: Workspace) { setColumns(w, columns(w).filter { $0 != item }) }
    /// Puts an item in the row, after `neighbor` or right beside the list. Does nothing when it is there already.
    func place(_ item: Item, in w: Workspace, after neighbor: Item? = nil) {
        enter(w)
        var row = columns(w)
        guard !row.contains(item) else { return }
        row.insert(item, at: neighbor.flatMap(row.firstIndex(of:)).map { $0 + 1 } ?? 0)
        setColumns(w, row)
    }
    func section(_ context: String) -> Section? { sections[context] }
    func setSection(_ context: String, _ s: Section) { sections[context] = s; library?.desk.setSection(context, scope: scope, s) }
    /// Widths carry over to the next window opened, without moving anything in the ones already open.
    func width(_ key: String, _ standard: CGFloat) -> CGFloat { widths[key] ?? standard }
    func setWidth(_ key: String, _ width: CGFloat) { widths[key] = width; library?.desk.setWidth(key, width) }

    // MARK: Going places

    var workspace: Workspace? { if case .workspace(let w) = route { w } else { nil } }

    /// Opens a window. A page already in a window of its own comes forward; courses and lists can have several.
    func openWindow(_ to: Route) {
        if case .item = to, library?.raise(to) == true { return }
        present?(Ticket(route: to))
    }

    func go(_ to: Route, apart: Bool? = nil) {
        if apart ?? NSEvent.modifierFlags.contains(.command) { openWindow(to); return }
        guard to != route else { return }
        trail.append(route)
        if trail.count > 50 { trail.removeFirst() }
        if case .workspace(let w) = to { enter(w); library?.desk.keepOpen(w) }
        route = to
    }
    func back() { if let last = trail.popLast() { route = last } }

    func open(_ item: Item, from source: Item? = nil, apart: Bool? = nil) {
        guard let library else { return }
        if item.kind == .assignment, workspace?.assignment != item.number || workspace?.context != item.context {
            go(.workspace(.init(context: item.context, assignment: item.number, title: item.title)), apart: apart); return
        }
        if item.kind == .web, item.context.isEmpty, let host = URL(string: item.ref)?.host(), host == library.domain, let id = item.ref.firstMatch(of: /\/modules\/items\/(\d+)/)?.1, let course = item.ref.firstMatch(of: /\/courses\/(\d+)/)?.1,
           let found = library.query(API.modules(Int(course) ?? 0)).value?.flatMap({ $0.items ?? [] }).first(where: { String($0.id) == id }), let real = Materials.item(found, "courses/\(course)", library.domain), real != item { open(real, from: source, apart: apart); return }
        if apart ?? NSEvent.modifierFlags.contains(.command) { detach(item); return }
        if let w = workspace {
            place(item, in: w, after: source)
            show(item)
        } else if kind == .single, case .item = route {
            go(.item(item), apart: false)
        } else if !item.context.isEmpty, item.context != "users/self" {
            let w = Workspace(context: item.context, assignment: nil, title: library.name(item.context))
            if item.kind == .section, let s = Section(rawValue: item.ref) { enter(w); setSection(w.context, s) } else { place(item, in: w) }
            go(.workspace(w), apart: false)
            if item.kind != .section { show(item) }
        } else { openWindow(.item(item)) }
    }

    /// A page has one place: giving it a window takes it out of the row, and remembers which.
    func detach(_ item: Item) {
        if let w = workspace { library?.origin[item.id] = w; withAnimation(.snappy(duration: 0.25)) { if columns(w).contains(item) { take(item, from: w) } } }
        openWindow(.item(item))
    }

    func show(_ item: Item) { current = item.id; reveal = (item, (reveal?.tick ?? 0) + 1) }

    // MARK: The keyboard

    /// The column last clicked or moved to.
    var current: String?
    /// The sections of the course on screen, in order.
    @ObservationIgnored var tabs: [Section] = []
    /// Set while the assignment's own column is scrolled out of sight.
    var listHidden = false
    func step(_ by: Int) {
        guard let w = workspace else { return }
        let row = columns(w); guard !row.isEmpty else { return }
        let at = row.firstIndex { $0.id == current }
        show(row[min(max((at ?? (by > 0 ? -1 : row.count)) + by, 0), row.count - 1)])
    }
    func shift(_ by: Int) {
        guard let w = workspace, let i = columns(w).firstIndex(where: { $0.id == current }) else { return }
        var row = columns(w); guard row.indices.contains(i + by) else { return }
        row.swapAt(i, i + by); withAnimation(.snappy(duration: 0.25)) { setColumns(w, row) }; show(row[i + by])
    }
    var currentItem: Item? { workspace.flatMap { columns($0).first { $0.id == current } } }
    /// Closes the page in use. False when there is none, so the window can close instead.
    func closeCurrent() -> Bool {
        guard let w = workspace, let item = currentItem, let i = columns(w).firstIndex(of: item) else { return false }
        withAnimation(.snappy(duration: 0.25)) { take(item, from: w) }
        let left = columns(w); current = left.isEmpty ? nil : left[min(i, left.count - 1)].id
        return true
    }
    func nextTab(_ by: Int) {
        guard let w = workspace, !w.isWork, !tabs.isEmpty else { return }
        let at = section(w.context).flatMap(tabs.firstIndex(of:)) ?? 0
        setSection(w.context, tabs[(at + by + tabs.count) % tabs.count])
    }
}

/// Lays Easel's own windows out across the screen they are on.
@MainActor
enum Tiler {
    enum Layout: String, CaseIterable, Identifiable {
        case columns, lead, grid
        var id: String { rawValue }
        var title: String { switch self { case .columns: "Side by side"; case .lead: "One large, rest stacked"; case .grid: "Grid" } }
        var icon: String { switch self { case .columns: "columnAfter"; case .lead: "dockPane"; case .grid: "grid" } }
    }
    private static var before: [ObjectIdentifier: NSRect] = [:]
    static let gap: CGFloat = 8

    private static let known = NSHashTable<NSWindow>.weakObjects()
    private static weak var lead: NSWindow?
    static func add(_ window: NSWindow, main: Bool) { known.add(window); if main, lead?.isVisible != true { lead = window } }

    static var windows: [NSWindow] {
        NSApp.orderedWindows.filter { known.contains($0) && $0.isVisible && !$0.isMiniaturized && !$0.styleMask.contains(.fullScreen) }
    }
    static var canRestore: Bool { windows.contains { before[ObjectIdentifier($0)] != nil } }

    static func arrange(_ layout: Layout) {
        guard let screen = (NSApp.keyWindow ?? windows.first)?.screen ?? .main else { return }
        // The main window leads; the rest keep the order they were last used in.
        let here = windows.filter { $0.screen == screen }, all = here.filter { $0 === lead } + here.filter { $0 !== lead }
        for (window, frame) in zip(all, frames(all.count, layout, in: screen.visibleFrame.insetBy(dx: gap, dy: gap))) {
            if before[ObjectIdentifier(window)] == nil { before[ObjectIdentifier(window)] = window.frame }
            window.setFrame(frame, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
    }

    static func restore() {
        for window in windows { if let frame = before[ObjectIdentifier(window)] { window.setFrame(frame, display: true, animate: true) } }
        before = [:]
    }
    static func forget(_ window: NSWindow) { before[ObjectIdentifier(window)] = nil; if front === window { front = nil } }
    /// The window last used, where a message about what just happened belongs.
    private static weak var front: NSWindow?
    static func used(_ window: NSWindow) { front = window }
    static func speaks(_ window: NSWindow?) -> Bool { window != nil && window === (front?.isVisible == true ? front : windows.first) }

    static func frames(_ n: Int, _ layout: Layout, in area: NSRect) -> [NSRect] {
        guard n > 0 else { return [] }
        func split(_ r: NSRect, _ parts: Int, across: Bool) -> [NSRect] {
            let whole = across ? r.width : r.height, each = (whole - gap * CGFloat(parts - 1)) / CGFloat(parts)
            return (0..<parts).map { i in
                let at = (each + gap) * CGFloat(i)
                return across ? NSRect(x: r.minX + at, y: r.minY, width: each, height: r.height) : NSRect(x: r.minX, y: r.maxY - at - each, width: r.width, height: each)
            }
        }
        if n == 1 { return [area] }
        switch layout {
        case .columns: return split(area, n, across: true)
        case .lead:
            let lead = ((area.width - gap) * 0.6).rounded()
            return [NSRect(x: area.minX, y: area.minY, width: lead, height: area.height)] + split(NSRect(x: area.minX + lead + gap, y: area.minY, width: area.width - lead - gap, height: area.height), n - 1, across: false)
        case .grid:
            let rows = n == 2 ? 2 : Int(Double(n).squareRoot().rounded()), wide = n / rows, extra = n % rows
            return split(area, rows, across: false).enumerated().flatMap { split($1, wide + ($0 < extra ? 1 : 0), across: true) }
        }
    }

    /// Where the next window should appear, set when a column is pulled out of the strip.
    static var landing: (at: NSPoint, size: NSSize)?
}

/// Names the window for the tiler and gives it the look of the app.
struct WindowSetup: NSViewRepresentable {
    var name: String
    var title: String
    var found: (NSWindow) -> Void = { _ in }
    func makeNSView(context: Context) -> Probe { let v = Probe(name: name, found: found); v.title = title; return v }
    func updateNSView(_ view: Probe, context: Context) { view.title = title; view.name = name; view.apply() }

    final class Probe: NSView {
        var name: String
        var title = ""
        func apply() { guard let window else { return }; window.title = title; DispatchQueue.main.async { [weak self] in self?.center(window) } }
        let found: (NSWindow) -> Void
        init(name: String, found: @escaping (NSWindow) -> Void) { self.name = name; self.found = found; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        private var closing: NSObjectProtocol?
        private var watches: [NSObjectProtocol] = []
        deinit { watches.forEach(NotificationCenter.default.removeObserver) }

        /// The window buttons sit on the middle of the 52 point top bar, not above it.
        private func center(_ window: NSWindow) {
            guard !window.styleMask.contains(.fullScreen), let close = window.standardWindowButton(.closeButton), let bar = close.superview, let holder = bar.superview, let frame = holder.superview else { return }
            holder.frame = NSRect(x: 0, y: frame.bounds.height - 52, width: frame.bounds.width, height: 52)
            for (i, kind) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
                guard let b = window.standardWindowButton(kind) else { continue }
                b.setFrameOrigin(NSPoint(x: 19 + CGFloat(i) * 23, y: (52 - b.frame.height) / 2))
            }
        }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); apply() }
        override func viewDidMoveToWindow() {
            guard let window else { return }
            Tiler.add(window, main: name == "main")
            found(window)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.titlebarSeparatorStyle = .none
            apply()
            for name in [NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didExitFullScreenNotification, NSWindow.didChangeBackingPropertiesNotification] {
                watches.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self, weak window] _ in MainActor.assumeIsolated { if let window { self?.center(window) } } })
            }
            window.isMovableByWindowBackground = false
            window.collectionBehavior.insert(.fullScreenPrimary)
            closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { note in
                if let w = note.object as? NSWindow { MainActor.assumeIsolated { Tiler.forget(w) } }
            }
            if name != "main", let spot = Tiler.landing {
                Tiler.landing = nil
                let screen = NSScreen.screens.first { $0.frame.contains(spot.at) }?.visibleFrame ?? window.frame
                var frame = NSRect(x: spot.at.x - 90, y: spot.at.y - spot.size.height + 20, width: spot.size.width, height: min(spot.size.height, screen.height))
                frame.origin.x = min(max(frame.minX, screen.minX), screen.maxX - frame.width)
                frame.origin.y = min(max(frame.minY, screen.minY), screen.maxY - frame.height)
                DispatchQueue.main.async { window.setFrame(frame, display: true) }
            }
        }
    }
}
