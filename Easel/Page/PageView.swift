import SwiftUI

/// An assignment, course or group filling the window, with whatever you opened to read beside it.
/// Opening something never moves or replaces the page you are on.
struct PageView: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var workspace: Workspace
    /// What is being done inside it, such as a draft or a quiz. Nil on the page itself.
    var doing: Item?

    /// Too narrow for two things side by side, so what you opened covers the page until you close it.
    static func single(_ width: CGFloat) -> Bool { width < 760 }

    var body: some View {
        GeometryReader { frame in
            let whole = frame.size.width, open = !opener.columns(workspace).isEmpty, single = Self.single(whole)
            let side = single ? whole : min(max(whole * opener.width("side", 0.5), 320), whole - 400), main = open && !single ? whole - side : whole
            HStack(spacing: 0) {
                if !(open && single) {
                    Group {
                        if let doing {
                            if doing.kind == .draft { DraftPage(workspace: workspace, item: doing, narrow: main < 600) } else { ItemView(item: doing) }
                        } else if workspace.isWork { AssignmentPage(workspace: workspace, narrow: main < 600) } else { CoursePage(workspace: workspace, narrow: main < 600) }
                    }
                    .frame(width: main).frame(maxHeight: .infinity).background(Color.card)
                }
                if open {
                    SidePane(workspace: workspace, single: single).frame(width: side)
                        .overlay(alignment: .leading) { if !single { Grip(whole: whole, side: side) { opener.setWidth("side", $0) } } }
                }
            }
        }
        .onAppear { opener.enter(workspace); library.desk.keepOpen(workspace) }
    }
}

/// The edge between the page and what is beside it.
private struct Grip: View {
    var whole: CGFloat, side: CGFloat
    var set: (CGFloat) -> Void
    @State private var from: CGFloat?
    @State private var over = false
    var body: some View {
        Color.clear.frame(width: 11).contentShape(.rect)
            .overlay { Rectangle().fill(over || from != nil ? Color.focus.opacity(0.5) : .clear).frame(width: 3) }
            .offset(x: -5)
            .onHover { over = $0 }.pointerStyle(.columnResize)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { m in
                let start = from ?? side; from = start
                set(min(max((start - m.translation.width) / whole, 0.26), 0.7))
            }.onEnded { _ in from = nil })
            .allowsWindowActivationEvents(true)
            .accessibilityHidden(true)
    }
}

/// What you opened beside the page, as tabs. Every tab stays where you left it.
struct SidePane: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var workspace: Workspace
    var single: Bool
    /// Tabs looked at since this window opened. The rest load when they are wanted.
    @State private var visited: Set<String> = []
    @State private var width: CGFloat = 500
    @State private var pull: CGFloat = 0
    @State private var pulled: String?

    var body: some View {
        let items = opener.columns(workspace), current = opener.currentItem
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ScrollViewReader { reader in
                    ScrollView(.horizontal) { HStack(spacing: 4) { ForEach(items) { tab($0, on: $0 == current, room: items.count).id($0.id) } }.padding(.leading, 8).padding(.vertical, 8) }
                        .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
                        .onChange(of: current?.id, initial: true) { if let id = current?.id { withAnimation(.snappy(duration: 0.2)) { reader.scrollTo(id) } } }
                }
                if let current {
                    ItemActions(item: current)
                    IconButton("openOutside", "Move to a new window") { opener.detach(current) }
                    IconButton("close", items.count == 1 ? "Close" : "Close all") { withAnimation(.snappy(duration: 0.2)) { opener.setColumns(workspace, []) } }
                }
            }
            .padding(.trailing, 8).frame(height: 48).background(Color.card).hairline(.bottom)
            ZStack {
                ForEach(items.filter { $0 == current || visited.contains($0.id) }) { item in
                    ItemView(item: item).opacity(item == current ? 1 : 0).allowsHitTesting(item == current).accessibilityHidden(item != current)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        }
        .background(Color.panel)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .overlay(alignment: .leading) { if !single { Color.hairline.frame(width: 1) } }
        .onChange(of: current?.id, initial: true) { if let id = current?.id { visited.insert(id) } }
        .accessibilityElement(children: .contain).accessibilityLabel("Open beside")
    }

    private func tab(_ item: Item, on: Bool, room n: Int) -> some View {
        Button { opener.show(item) } label: {
            HStack(spacing: 7) {
                Icon(item.icon, size: 16)
                Text(item.title).font(.geist(13, .medium)).lineLimit(1).truncationMode(.tail).frame(maxWidth: min(190, max(54, (width - 160) / CGFloat(n) - 68))).fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(on ? Color.ink : Color.second)
            .padding(.leading, 9).padding(.trailing, 32).frame(height: 32).rowHover(on)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) { IconButton("close", "Close \(item.title)", size: 22) { withAnimation(.snappy(duration: 0.2)) { opener.take(item, from: workspace) } }.padding(.trailing, 5) }
        .help(item.title).accessibilityAddTraits(on ? .isSelected : [])
        .offset(y: pulled == item.id ? pull : 0).zIndex(pulled == item.id ? 1 : 0)
        // Pulling a tab down, or out of the window, gives it one of its own.
        .simultaneousGesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { pulled = item.id; pull = min(max(0, $0.translation.height), 14) }
            .onEnded { move in
                let outside = NSApp.keyWindow.map { !$0.frame.contains(NSEvent.mouseLocation) } ?? false
                withAnimation(.snappy(duration: 0.2)) { pulled = nil; pull = 0 }
                guard move.translation.height > 60 || outside else { return }
                Tiler.landing = (NSEvent.mouseLocation, NSSize(width: min(max(480, item.width), 900), height: 820)); opener.detach(item)
            })
        .contextMenu {
            Button("Move to a new window") { opener.detach(item) }
            Button("Move left") { opener.show(item); opener.shift(-1) }.disabled(opener.columns(workspace).first == item)
            Button("Move right") { opener.show(item); opener.shift(1) }.disabled(opener.columns(workspace).last == item)
            Divider()
            Button("Close") { opener.take(item, from: workspace) }
            Button("Close others") { opener.setColumns(workspace, [item]) }.disabled(opener.columns(workspace).count < 2)
        }
    }
}

// MARK: Pieces every page is made of

/// The words at the top of a page.
struct PageTitle<Trailing: View>: View {
    var title: String
    var detail: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.geist(26, .semibold)).tracking(-0.3).foregroundStyle(Color.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                if !detail.isEmpty { Text(detail).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
            trailing
        }
    }
}
extension PageTitle where Trailing == EmptyView { init(_ title: String, _ detail: String) { self.init(title: title, detail: detail) { EmptyView() } } }

/// One part of a page under its own heading.
struct Part<Content: View, Trailing: View>: View {
    var title: String
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) { Text(title).font(.geist(16, .semibold)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader); Spacer(); trailing }
            content
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
extension Part where Trailing == EmptyView { init(_ title: String, @ViewBuilder content: () -> Content) { self.init(title: title, trailing: { EmptyView() }, content: content) } }

/// Something Canvas knows about the work: its name, its value, and what else there is to say about it.
struct Fact: Identifiable {
    var name: String, value: String, note = "", tone = Color.ink
    var act: (() -> Void)?
    var id: String { name }
}

struct FactGrid: View {
    var facts: [Fact]
    var narrow: Bool
    var body: some View {
        let across = narrow ? 2 : facts.count > 4 && facts.count < 7 ? 3 : 4
        VStack(spacing: 0) {
            Color.hairline.frame(height: 1)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 20, alignment: .topLeading), count: across), alignment: .leading, spacing: 14) {
                ForEach(facts) { f in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(f.name).font(.geist(13)).padding(.bottom, 1)
                        if let act = f.act { Button(f.value, action: act).buttonStyle(.plain).font(.geist(14, .medium)).foregroundStyle(Color.focus) }
                        else { Text(f.value).font(.geist(14, .medium)).foregroundStyle(f.tone).textSelection(.enabled) }
                        if !f.note.isEmpty { Text(f.note).font(.geist(13)) }
                    }.fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .combine)
                }
            }.padding(.vertical, 14)
            Color.hairline.frame(height: 1)
        }
    }
}

extension View {
    /// The one card on a page that matters most right now.
    func leadCard() -> some View {
        frame(maxWidth: .infinity, alignment: .leading).background(Color.focus.opacity(0.055), in: .rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.ring) }
    }
    /// Right-click, on anything that opens.
    func openMenu(_ item: Item, _ opener: Opener) -> some View {
        contextMenu {
            Button([.assignment, .submission, .quiz].contains(item.kind) ? "Open" : "Open beside") { opener.open(item, apart: false) }
            Button("Open in a new window") { opener.open(item, apart: true) }
        }
    }
}

/// Opens something in a window of its own. Always in sight, so nobody has to guess that it can be done.
struct ApartButton: View {
    var act: () -> Void
    var body: some View { IconButton("openOutside", "Open in a new window", size: 28, action: act).opacity(0.75) }
}
