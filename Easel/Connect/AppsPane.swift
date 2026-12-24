import SwiftUI

/// The AI apps let into Easel, and how far each is trusted.
struct AppsPane: View {
    @Environment(Library.self) private var library
    @State private var showing: UUID?
    @State private var how: [UUID: How] = [:]
    @State private var removing: Connection?
    private var connections: Connections { .shared }
    enum How: String, CaseIterable { case code, claude, other; var title: String { switch self { case .code: "Claude Code"; case .claude: "Claude"; case .other: "Another app" } } }

    var body: some View {
        let mine = connections.all.filter { $0.account == library.account }
        if mine.isEmpty {
            VStack(spacing: 14) {
                Icon("plug", size: 34).foregroundStyle(Color.second)
                Text("Let Claude and other AI apps look things up in your Canvas.\nYou decide what each one may do.").multilineTextAlignment(.center)
                connect
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack { Spacer(); connect }
                    ForEach(mine) { app($0) }
                }.padding(24).frame(maxWidth: 640, alignment: .leading).frame(maxWidth: .infinity)
            }
            .confirmationDialog("Remove \(removing?.name ?? "this app")?", isPresented: .init(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { c in
                Button("Remove", role: .destructive) { connections.remove(c.id) }
            } message: { _ in Text("It loses access right away.") }
        }
    }

    private var connect: some View {
        Menu("Connect an app") { ForEach(How.allCases, id: \.self) { h in Button(h.title) { add(h) } } }
            .menuStyle(.button).buttonStyle(InkButton()).menuIndicator(.hidden).fixedSize()
            #if DEBUG
            .onAppear { if Demo.on { DemoScript.menus["Connect an app"] = [{ name in guard let h = How.allCases.first(where: { $0.title == name }) else { return false }; add(h); return true }] } }
            #endif
    }
    private func add(_ h: How) {
        guard library.query(API.me).value != nil else { return }
        let made = connections.add(h == .other ? "AI app" : h.title, account: library.account)
        how[made.id] = h; showing = made.id
    }

    private func app(_ c: Connection) -> some View {
        let id = c.id
        return Tray(title: c.name) {
            HStack(spacing: 4) {
                Button(showing == id ? "Hide setup" : "Set up") { withAnimation(.snappy(duration: 0.2)) { showing = showing == id ? nil : id } }.buttonStyle(QuietButton(height: 28))
                IconButton("trash", "Remove \(c.name)", size: 28) { removing = c }
            }
        } content: {
            if showing == id { setup(c).hairline(.bottom) }
            HStack { Segments(value: .init(get: { c.preset }, set: { p in if let p { connections.change(id) { for (a, t) in p.trust { $0[a] = t } } } }), options: Preset.allCases.map { (Optional($0), $0.title) }); if c.preset == nil { Text("Custom").foregroundStyle(Color.ink).padding(.leading, 6) }; Spacer() }.padding(10)
            ForEach(Ability.allCases) { a in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.title).foregroundStyle(Color.ink)
                        if a == .submit, c[a] == .allow { Text("Work is submitted without asking you, and may use up an attempt.").font(.geist(13)).foregroundStyle(Color.late) }
                    }
                    Spacer()
                    Choice(label: a.title, value: .init(get: { c[a] }, set: { t in connections.change(id) { $0[a] = t } }), options: [(.off, "Off"), (.ask, "Ask me"), (.allow, "Allow")]).fixedSize()
                }.padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 5).frame(minHeight: 42).hairline(.top)
            }
            let events = connections.recent[id] ?? []
            VStack(alignment: .leading, spacing: 6) {
                if events.isEmpty { Text(c.used.map { "Last used \($0.ago)" } ?? "Not used yet") }
                ForEach(events.prefix(6)) { e in HStack { Text(e.text).foregroundStyle(Color.ink).lineLimit(1); Spacer(); Text(e.at.time).monospacedDigit() } }
            }.font(.geist(13)).padding(12).frame(maxWidth: .infinity, alignment: .leading).hairline(.top)
        }
    }

    private func setup(_ c: Connection) -> some View {
        let h = how[c.id] ?? How.allCases.first { c.name.hasPrefix($0.title + " ") || c.name == $0.title } ?? .other, code = Self.code(h, c.key)
        return VStack(alignment: .leading, spacing: 10) {
            if h == .other { Field(prompt: "Name", text: .init(get: { c.name }, set: { t in connections.change(c.id) { $0.name = t } })).frame(maxWidth: 260) }
            Text(h == .code ? "Run this in Terminal." : h == .claude ? "In Claude, open Settings, then Developer, then Edit Config. Add this, and open Claude again." : "Add this to the app’s MCP servers.").foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
            Text(code).font(.system(size: 12, design: .monospaced)).foregroundStyle(Color.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Color.shell, in: .rect(cornerRadius: 8))
            HStack {
                Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(code, forType: .string); library.say("Copied") }.buttonStyle(InkButton())
                Text("The key in it opens your Canvas through Easel, so don’t share it.").font(.geist(13)).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(12)
    }
    static func code(_ h: How, _ key: String) -> String {
        let me = Bundle.main.executablePath ?? "/Applications/Easel.app/Contents/MacOS/Easel"
        if h == .code { return "claude mcp add --scope user easel -- '\(me.replacingOccurrences(of: "'", with: "'\\''"))' --mcp \(key)" }
        let d = try? JSONSerialization.data(withJSONObject: ["mcpServers": ["easel": ["command": me, "args": ["--mcp", key]]]], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return d.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}
