import SwiftUI

/// An assignment, course or group as one sideways row: its list on the left, and every
/// page you open beside it. Opening something never replaces what you were reading.
struct StripView: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var workspace: Workspace
    @State private var scrolled: CGFloat = 0
    @State private var position = ScrollPosition()
    @State private var overview = false
    @State private var lifted: Lift?
    private let gap: CGFloat = 12, listID = "list"
    struct Lift: Equatable { var id: String; var x: CGFloat; var y: CGFloat; var base: CGFloat; var apart: Bool }

    private var items: [Item] { opener.columns(workspace) }
    private var listWidth: CGFloat { opener.width("list|" + (workspace.isWork ? "work" : "course"), workspace.isWork ? 300 : 400) }

    var body: some View {
        GeometryReader { frame in
            let widest = max(300, frame.size.width - gap * 2), single = Self.single(frame.size.width)
            Group {
                ScrollView(.horizontal) {
                    HStack(spacing: gap) {
                        Group { if workspace.isWork { BriefColumn(workspace: workspace) } else { CourseColumn(workspace: workspace) } }
                            .frame(width: single ? widest : min(listWidth, widest)).cardSurface(10)
                            .overlay(alignment: .trailing) { Grip(width: listWidth, low: 240, high: 700) { opener.setWidth("list|" + (workspace.isWork ? "work" : "course"), $0) } }
                            .id(listID)
                        ForEach(items) { item in
                            column(item, widest, single).id(item.id)
                        }
                    }
                    .padding(gap)
                    .padding(.bottom, items.isEmpty ? 0 : 74)
                    .frame(minWidth: frame.size.width, minHeight: frame.size.height, alignment: .leading)
                    .frame(height: frame.size.height)
                }
                .scrollPosition($position)
                .scrollTargetBehavior(Page(on: single))
                .scrollIndicators(.never)
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x + $0.contentInsets.leading } action: { _, new in scrolled = new; let away = workspace.isWork && new > (single ? widest : listWidth) * 0.6; if opener.listHidden != away { opener.listHidden = away } }
                .onChange(of: frame.size.width) { if let id = opener.current, items.contains(where: { $0.id == id }) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { jump(id, frame.size.width) } } }
                .onChange(of: opener.reveal?.tick) { if let item = opener.reveal?.item { jump(item.id, frame.size.width) } }
                .onAppear { if let item = opener.reveal?.item, items.contains(item) { jump(item.id, frame.size.width) } }
                .overlay { if overview { Overview(workspace: workspace, items: items) { id in overview = false; if let id { DispatchQueue.main.async { jump(id, frame.size.width) } } } } }
                .overlay(alignment: .bottom) { if !items.isEmpty { dock(widest, frame.size.width).padding(.bottom, 12) } }
            }
        }
        .onDisappear { opener.listHidden = false }
        .onAppear { opener.enter(workspace); library.desk.keepOpen(workspace); start() }
    }

    /// A first visit opens the thing most likely wanted, so the row is never just a list.
    private func start() {
        guard !opener.started(workspace) else { return }
        guard workspace.isWork else {
            // A course opens on the page its instructor chose, with the list beside it.
            Task {
                let front = library.query(API.frontPage(workspace.context)); await front.load(maxAge: 300)
                guard !opener.started(workspace), let page = front.value, let slug = page.url else { return }
                opener.setColumns(workspace, [.page(slug, page.title ?? "Home", in: workspace.context)])
            }
            return
        }
        Task {
            let finder = Materials.of(workspace)
            await finder.gather(workspace, library)
            guard !opener.started(workspace) else { return }
            let first = finder.groups.flatMap(\.items).first { $0.kind == .file || $0.kind == .page }
            let own = workspace.course.flatMap { library.query(API.assignment($0, workspace.assignment ?? 0)).value }
            let fallback = own?.description?.plain.isEmpty == false ? Item(kind: .assignment, context: workspace.context, ref: String(workspace.assignment ?? 0), title: "Instructions") : nil
            opener.setColumns(workspace, (first ?? fallback).map { [$0] } ?? [])
        }
    }

    /// Moves only as far as it takes to show all of a column, and not at all when it is already in view.
    /// Too narrow for two pages side by side, so one fills the window and the row turns page by page.
    static func single(_ width: CGFloat) -> Bool { width < 700 }
    private struct Page: ScrollTargetBehavior {
        var on: Bool
        func updateTarget(_ target: inout ScrollTarget, context: TargetContext) { if on { let page = context.containerSize.width - 12; if page > 1 { target.rect.origin.x = (target.rect.minX / page).rounded() * page } } }
    }

    private func jump(_ id: String, _ window: CGFloat) {
        DispatchQueue.main.async {
            let widest = max(300, window - gap * 2)
            let single = Self.single(window)
            var left = gap, width = single ? widest : min(listWidth, widest)
            if id != listID {
                for item in items { left += width + gap; width = single ? widest : min(opener.width(item.id, item.width), widest); if item.id == id { break } }
            }
            guard left - gap < scrolled - 1 || left + width + gap > scrolled + window + 1 else { return }
            // Off to the right, bring its far edge in; off to the left, or too wide to fit, its near one.
            let total = gap + (single ? widest : min(listWidth, widest)) + gap + items.reduce(0) { $0 + (single ? widest : min(opener.width($1.id, $1.width), widest)) + gap }
            let to = left - gap < scrolled || width + gap * 2 > window ? left - gap : left + width + gap - window
            withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .snappy(duration: 0.32)) { position.scrollTo(x: min(max(0, to), max(0, total - window))) }
        }
    }

    private func column(_ item: Item, _ widest: CGFloat, _ single: Bool) -> some View {
        let width = single ? widest : opener.width(item.id, item.width), lift = lifted?.id == item.id ? lifted : nil
        return VStack(spacing: 0) {
            HStack(spacing: 2) {
                ItemTitle(item: item)
                Spacer(minLength: 6)
                ItemActions(item: item)
                IconButton("openOutside", "Open in its own window") { apart(item) }
                IconButton("close", "Close") { withAnimation(.snappy(duration: 0.25)) { opener.take(item, from: workspace) } }
            }
            .padding(.leading, 14).padding(.trailing, 6)
            .frame(height: 42)
            .contentShape(.rect)
            .gesture(drag(item))
            .allowsWindowActivationEvents(true) // with several windows open, a drag should work on the first try
            .contextMenu { menu(item) }
            .hairline(.bottom)
            ItemView(item: item).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: min(width, widest))
        .cardSurface(10)
        .background(Pressed { if opener.current != item.id { opener.current = item.id } })
        .overlay { if opener.current == item.id, items.count > 1, !single { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.focus.opacity(0.45), lineWidth: 1).allowsHitTesting(false) } }
        .overlay { if lift?.apart == true { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.focus, lineWidth: 2) } }
        .overlay(alignment: .trailing) { Grip(width: min(width, widest), low: 300, high: 1400) { opener.setWidth(item.id, $0) } }
        .scaleEffect(lift?.apart == true ? 0.96 : 1)
        .opacity(lift == nil ? 1 : 0.9)
        .shadow(color: .black.opacity(lift == nil ? 0 : 0.18), radius: 18, y: 8)
        .offset(x: lift?.x ?? 0, y: lift?.y ?? 0)
        .zIndex(lift == nil ? 0 : 1)
        .transition(.opacity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(item.title)
    }

    /// Sideways reorders. Pulling it down, or out of the window, gives it a window.
    private func drag(_ item: Item) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { move in
                var lift = lifted ?? Lift(id: item.id, x: 0, y: 0, base: 0, apart: false)
                let outside = NSApp.keyWindow.map { !$0.frame.contains(NSEvent.mouseLocation) } ?? false
                lift.apart = move.translation.height > 80 || outside
                lift.x = move.translation.width - lift.base
                lift.y = lift.apart ? move.translation.height : 0
                if !lift.apart, let i = items.firstIndex(of: item) {
                    let to = lift.x > 0 ? i + 1 : i - 1
                    if items.indices.contains(to) {
                        let step = opener.width(items[to].id, items[to].width) + gap
                        if abs(lift.x) > step / 2 {
                            var row = items; row.swapAt(i, to)
                            let by = lift.x > 0 ? step : -step
                            lift.base += by; lift.x -= by
                            withAnimation(.snappy(duration: 0.25)) { opener.setColumns(workspace, row) }
                        }
                    }
                }
                lifted = lift
            }
            .onEnded { _ in
                let away = lifted?.apart == true
                withAnimation(.snappy(duration: 0.22)) { lifted = nil }
                if away { Tiler.landing = (NSEvent.mouseLocation, NSSize(width: max(480, min(opener.width(item.id, item.width), 900)), height: 820)); apart(item) }
            }
    }

    private func apart(_ item: Item) { opener.detach(item) }

    @ViewBuilder private func menu(_ item: Item) -> some View {
        Button("Open in its own window") { apart(item) }
        Button("Move left") { shift(item, -1) }.disabled(items.first == item)
        Button("Move right") { shift(item, 1) }.disabled(items.last == item)
        Divider()
        Button("Close") { opener.take(item, from: workspace) }
        Button("Close others") { opener.setColumns(workspace, [item]) }.disabled(items.count < 2)
    }
    private func shift(_ item: Item, _ by: Int) {
        guard let i = items.firstIndex(of: item), items.indices.contains(i + by) else { return }
        var row = items; row.swapAt(i, i + by)
        withAnimation(.snappy(duration: 0.25)) { opener.setColumns(workspace, row) }
        opener.show(item)
    }

    // MARK: The map

    private func dock(_ widest: CGFloat, _ window: CGFloat) -> some View {
        let widths = Self.single(window) ? Array(repeating: widest, count: items.count + 1) : [min(listWidth, widest)] + items.map { min(opener.width($0.id, $0.width), widest) }
        let small = widths.map { max(26, ($0 / 11).rounded()) }, space: CGFloat = 5
        func place(_ x: CGFloat) -> CGFloat {
            var left = gap, at: CGFloat = 0
            for (w, s) in zip(widths, small) {
                if x <= left + w { return at + max(0, (x - left) / w) * s }
                left += w + gap; at += s + space
            }
            return at - space
        }
        let from = place(scrolled), to = place(scrolled + window)
        return HStack(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: space) {
                    tile(width: small[0]) { ContextMark(context: workspace.context, size: 18) } action: { jump(listID, window) }
                        .accessibilityLabel("List")
                    ForEach(Array(items.enumerated()), id: \.1.id) { i, item in
                        tile(width: small[i + 1]) { Thumb(item: item) } action: { jump(item.id, window) }
                            .help(item.title).accessibilityLabel(item.title)
                            .contextMenu { menu(item) }
                    }
                }
                .background(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 8).fill(Color.focus.opacity(0.12))
                        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.focus.opacity(0.6), lineWidth: 1.5) }
                        .frame(width: max(20, to - from + 8), height: 60).offset(x: from - 4)
                }
                .padding(.horizontal, 5).padding(.vertical, 4)
            }
            .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize).fixedSize(horizontal: small.reduce(0, +) + space * CGFloat(small.count) < widest - 100, vertical: true)
            IconButton("grid", "See every page", size: 34, on: overview) { overview.toggle() }
        }
        .padding(6)
        .floating(16)
    }

    private func tile(width: CGFloat, @ViewBuilder _ inside: () -> some View, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            inside().frame(width: width, height: 52).background(Color.card).clipShape(.rect(cornerRadius: 4)).overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Color.ring) }
        }.buttonStyle(.plain)
    }
}

struct Thumb: View {
    var item: Item
    var icon: CGFloat = 18
    var body: some View {
        if let picture = Thumbs.shared.pictures[item.id] {
            Color.card.overlay(alignment: .top) { Image(nsImage: picture).resizable().aspectRatio(contentMode: .fill) }.clipped()
        } else { Icon(item.icon, size: icon).foregroundStyle(Color.ink) }
    }
}

/// Every open page at once, large enough to recognize.
private struct Overview: View {
    @Environment(Opener.self) private var opener
    var workspace: Workspace
    var items: [Item]
    var choose: (String?) -> Void
    var body: some View {
        ZStack {
            Rectangle().fill(Color.panel).onTapGesture { choose(nil) }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190, maximum: 240), spacing: 20)], spacing: 24) {
                    ForEach(items) { item in
                        Button { choose(item.id) } label: {
                            VStack(spacing: 10) {
                                Thumb(item: item, icon: 44).frame(maxWidth: .infinity).aspectRatio(0.78, contentMode: .fit).cardSurface(10)
                                HStack(spacing: 6) { Icon(item.icon, size: 16); Text(item.title).foregroundStyle(Color.ink).lineLimit(1) }
                            }
                            .padding(8).rowHover(radius: 14)
                        }
                        .buttonStyle(.plain)
                        .overlay(alignment: .topTrailing) { IconButton("close", "Close", size: 26) { opener.take(item, from: workspace); if items.count == 1 { choose(nil) } }.background(.regularMaterial, in: .circle).padding(14) }
                    }
                }.padding(32).padding(.bottom, 80)
            }
        }
        .onExitCommand { choose(nil) }
        .transition(.opacity)
    }
}

/// Hears a press anywhere in a column, including inside web pages and PDFs, without taking it.
private struct Pressed: NSViewRepresentable {
    var heard: () -> Void
    final class Ear: NSView {
        var heard: (() -> Void)?, watch: Any?
        override func viewDidMoveToWindow() {
            if let watch { NSEvent.removeMonitor(watch); self.watch = nil }
            guard window != nil else { return }
            watch = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
                if let self, e.window === self.window, self.bounds.contains(self.convert(e.locationInWindow, from: nil)) { self.heard?() }
                return e
            }
        }
        deinit { if let watch { NSEvent.removeMonitor(watch) } }
    }
    func makeNSView(context: Context) -> Ear { let v = Ear(); v.heard = heard; return v }
    func updateNSView(_ v: Ear, context: Context) { v.heard = heard }
}

/// The edge of a column, dragged to change its width.
private struct Grip: View {
    var width: CGFloat, low: CGFloat, high: CGFloat
    var set: (CGFloat) -> Void
    @State private var from: CGFloat?
    @State private var over = false
    var body: some View {
        Rectangle().fill(over || from != nil ? Color.focus.opacity(0.5) : .clear).frame(width: 3).padding(.leading, 5)
            .contentShape(.rect).onHover { over = $0 }.pointerStyle(.columnResize)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { m in
                let start = from ?? width; from = start
                set(min(max(start + m.translation.width, low), high))
            }.onEnded { _ in from = nil })
            .allowsWindowActivationEvents(true)
            .accessibilityHidden(true)
    }
}
