import SwiftUI

struct EaselApp: App {
    @State private var auth = AuthManager()
    @State private var library = Library()
    @NSApplicationDelegateAdaptor private var delegate: Delegate

    init() { Fonts.register() }

    var body: some Scene {
        WindowGroup("Easel", id: "main") {
            Gate { MainWindow() }
                .environment(auth).environment(library)
                .frame(minWidth: 480, minHeight: 420)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 900)
        .commands { EaselCommands(library: library) }

        // Any page, course or assignment in a window of its own.
        WindowGroup("Easel", id: "single", for: Ticket.self) { $ticket in
            Gate { if let ticket { SingleWindow(ticket: ticket) } }
                .environment(auth).environment(library)
                .frame(minWidth: 360, minHeight: 320)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 720, height: 820)
        .commandsRemoved()
    }

    final class Delegate: NSObject, NSApplicationDelegate {
        func applicationWillTerminate(_ notification: Notification) { MainActor.assumeIsolated { AppEnd.near = true; Library.shared?.desk.saveNow(); MCPServer.shared.stop() } }
        func applicationDidBecomeActive(_ notification: Notification) { Task { await Library.shared?.woke() } }
        func applicationWillFinishLaunching(_ notification: Notification) {
            #if DEBUG
            Quiet.start()
            #endif
        }
        func applicationDidFinishLaunching(_ notification: Notification) {
            NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { _ in Task { @MainActor in await Library.shared?.refreshAll() } }
        }
        func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
            guard let run = QuizRuns.shared.running.first ?? QuizRuns.shared.open.first else { return .terminateNow }
            let ask = NSAlert(); ask.messageText = "\(run.quiz.title ?? "A quiz") is still running"; let left = run.unsaved.count
            ask.informativeText = (run.end != nil ? "The clock keeps going after Easel quits. " : "You haven’t submitted it. ") + (left > 0 ? "\(count(left, "answer")) \(left == 1 ? "hasn’t" : "haven’t") reached Canvas and will be lost." : "Your answers are saved in Canvas.")
            ask.addButton(withTitle: "Go back"); ask.addButton(withTitle: "Quit")
            return ask.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
        }
        func applicationDidResignActive(_ notification: Notification) { Task { await AuthManager.keep() } }
        func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }
    }
}

/// Windows close when the app quits too, and those come back.
@MainActor enum AppEnd { static var near = false }

/// Holds the door: a splash, the sign-in screen, or the app.
struct Gate<Content: View>: View {
    @Environment(AuthManager.self) private var auth
    @Environment(Library.self) private var library
    @ViewBuilder var content: Content
    @State private var window: NSWindow?
    @State private var problem: String?
    @State private var renewing = false

    var body: some View {
        Group {
            switch auth.status {
            case .unknown: Color.shell.ignoresSafeArea()
            case .unauthenticated: LoginView()
            case .authenticated: content
            }
        }
        .font(.geist())
        .foregroundStyle(Color.second)
        .tint(.focus)
        .background(Color.shell.ignoresSafeArea())
        .task {
            Library.shared = library
            #if DEBUG
            if Demo.on { DemoScript.signOut = { await auth.logout(library) } }
            #endif
            MCPServer.shared.sync()
            await auth.bootstrap(library)
        }
        // Comes back by itself once Canvas can be reached again.
        .task(id: Freshness.shared.failing) {
            while Freshness.shared.failing, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, auth.status == .authenticated, Tiler.speaks(window) else { continue }
                await library.query(API.me).refresh()
                if !Freshness.shared.failing { Task { await library.refreshAll() } }
            }
        }
        .background(WindowFinder { window = $0 })
        .overlay(alignment: .bottom) { DoneNote(window: window) }
        // Only the window in use speaks up, not every window at once.
        .onChange(of: library.problem) { if let p = library.problem, Tiler.speaks(window) { problem = p; library.problem = nil } }
        .onChange(of: auth.renewing) { renewing = auth.renewing && Tiler.speaks(window) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard let w = note.object as? NSWindow, w === window else { return }
            Tiler.used(w)
            if auth.renewing, !Tiler.windows.contains(where: { $0.attachedSheet != nil }) { renewing = true }
        }
        .sheet(isPresented: $renewing, onDismiss: { auth.renewing = false }) { LoginSheet(domain: auth.domain ?? "") }
        .alert("That didn’t work", isPresented: .init(get: { problem != nil }, set: { if !$0 { problem = nil } })) { } message: { Text(problem ?? "") }
    }
}

private struct DoneNote: View {
    @Environment(Library.self) private var library
    var window: NSWindow?
    @State private var shown: Library.Done?
    var body: some View {
        ZStack {
            if let shown {
                HStack(spacing: 14) {
                    Text(shown.text).foregroundStyle(Color.card).lineLimit(2)
                    if let act = shown.act { Button(shown.action) { library.unsay(); act() }.buttonStyle(.plain).font(.geist(14, .medium)).foregroundStyle(Color.card).underline() }
                }.padding(.horizontal, 16).frame(minHeight: 40).background(Color.ink, in: .rect(cornerRadius: 10)).shadow(color: .black.opacity(0.16), radius: 12, y: 4).padding(.bottom, 20).padding(.horizontal, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity)).accessibilityElement(children: .contain).accessibilityAddTraits(.updatesFrequently)
            }
        }
        .animation(.snappy(duration: 0.22), value: shown)
        .onChange(of: library.done) { shown = library.done.flatMap { Tiler.speaks(window) ? $0 : nil } }
    }
}

private struct WindowFinder: NSViewRepresentable {
    var found: (NSWindow) -> Void
    final class Finder: NSView { var found: ((NSWindow) -> Void)?; override func viewDidMoveToWindow() { if let window { DispatchQueue.main.async { [found] in found?(window) } } } }
    func makeNSView(context: Context) -> Finder { let v = Finder(); v.found = found; return v }
    func updateNSView(_ v: Finder, context: Context) {}
}

struct EaselCommands: Commands {
    var library: Library
    @FocusedValue(\.opener) private var opener
    var body: some Commands {
        CommandGroup(after: .newItem) { Button("Open This in New Window") { opener?.popOut() }.keyboardShortcut("n", modifiers: [.command, .option]).disabled(opener == nil) }
        CommandGroup(after: .toolbar) {
            Button("Home") { opener?.go(.home, apart: false) }.keyboardShortcut("1")
            Button("Calendar") { opener?.go(.calendar, apart: false) }.keyboardShortcut("2")
            Button("Inbox") { opener?.go(.inbox, apart: false) }.keyboardShortcut("3")
            Button("Grades") { opener?.go(.grades, apart: false) }.keyboardShortcut("4")
            Button("Courses") { opener?.go(.courses, apart: false) }.keyboardShortcut("5")
            Button("Back") { opener?.back() }.keyboardShortcut("[").disabled(opener?.trail.isEmpty ?? true)
            Divider()
            Button("Refresh") { Task { await library.refreshAll() } }.keyboardShortcut("r")
            Button("Search") { opener?.searching = true }.keyboardShortcut("k").disabled(opener == nil)
            Divider()
        }
        CommandGroup(replacing: .saveItem) {
            Button("Close Tab") { if opener?.closeCurrent() != true { NSApp.keyWindow?.performClose(nil) } }.keyboardShortcut("w")
            Button("Close Window") { NSApp.keyWindow?.performClose(nil) }.keyboardShortcut("w", modifiers: [.command, .shift])
            Button("Reopen Closed Window") { library.reopen(opener) }.keyboardShortcut("t", modifiers: [.command, .shift]).disabled(library.closed.isEmpty)
        }
        CommandMenu("Tab") {
            Button("Next Tab") { opener?.step(1) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            Button("Previous Tab") { opener?.step(-1) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Button("Move Right") { opener?.shift(1) }.keyboardShortcut(.rightArrow, modifiers: [.command, .option, .shift])
            Button("Move Left") { opener?.shift(-1) }.keyboardShortcut(.leftArrow, modifiers: [.command, .option, .shift])
            Button("Move Tab to New Window") { if let i = opener?.currentItem { opener?.detach(i) } }.keyboardShortcut("o", modifiers: [.command, .shift])
            Divider()
            Button("Next Course Tab") { opener?.nextTab(1) }.keyboardShortcut(.tab, modifiers: .control)
            Button("Previous Course Tab") { opener?.nextTab(-1) }.keyboardShortcut(.tab, modifiers: [.control, .shift])
        }
        CommandGroup(before: .windowArrangement) {
            ForEach(Array(Tiler.Layout.allCases.enumerated()), id: \.1) { i, layout in
                Button(layout.title) { Tiler.arrange(layout) }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: [.control, .option])
            }
            Button("Put windows back") { Tiler.restore() }.keyboardShortcut("0", modifiers: [.control, .option])
            Divider()
        }
    }
}

extension FocusedValues { @Entry var opener: Opener? }
