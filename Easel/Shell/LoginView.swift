import SwiftUI

struct LoginView: View {
    @Environment(AuthManager.self) private var auth
    @AppStorage("domain", store: Self.memory) private var domain = ""
    @State private var schools: [School] = []
    @State private var looking = false
    @FocusState private var typing: Bool
    /// Test runs keep their own, so they never change the address someone really uses.
    private static var memory: UserDefaults? {
        #if DEBUG
        if Demo.on { return UserDefaults(suiteName: "com.performave.easel.demo") }
        #endif
        return nil
    }
    struct School: Decodable, Hashable { var name: String; var domain: String }
    private var isAddress: Bool { domain.contains(".") && !domain.contains(" ") }
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Icon("notebook", size: 44).foregroundStyle(Color.ink)
            Text("Easel").font(.geist(30, .medium)).tracking(-0.6).foregroundStyle(Color.ink)
            Field(prompt: "Your school, or its Canvas address", text: $domain, submit: go).focused($typing)
            if !isAddress, domain.count > 2 {
                VStack(alignment: .leading, spacing: 0) {
                    if schools.isEmpty { Text(looking ? "Looking…" : "No school by that name. You can type its Canvas address instead.").font(.geist(13)).fixedSize(horizontal: false, vertical: true).padding(12) }
                    ForEach(schools.prefix(6), id: \.self) { s in Button { domain = s.domain; go() } label: { VStack(alignment: .leading, spacing: 1) { Text(s.name).foregroundStyle(Color.ink).lineLimit(1); Text(s.domain).font(.geist(13)).lineLimit(1) }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 8).rowHover(radius: 0) }.buttonStyle(.plain) }
                }.frame(maxWidth: .infinity, alignment: .leading).cardSurface()
            }
            if let error { Text(error).font(.geist(13)).foregroundStyle(Color.late) }
            Button(action: go) { Text("Sign in with your school").frame(maxWidth: .infinity) }.buttonStyle(InkButton()).disabled(!isAddress)
        }
        .frame(width: 320)
        .onAppear { typing = domain.isEmpty }
        .task(id: domain) {
            error = nil
            guard !isAddress, domain.count > 2 else { schools = []; looking = false; return }
            looking = true
            try? await Task.sleep(for: .milliseconds(300)); guard !Task.isCancelled else { return }
            var ask = URLComponents(string: "https://canvas.instructure.com/api/v1/accounts/search")!; ask.queryItems = [.init(name: "name", value: domain), .init(name: "per_page", value: "8")]
            let data = try? await URLSession.shared.data(from: ask.url!).0
            guard !Task.isCancelled else { return }
            schools = data.flatMap { try? JSONDecoder().decode([School].self, from: $0) } ?? []; looking = false
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.panel.ignoresSafeArea())
        .background(WindowSetup(name: "main", title: "Easel"))
        .sheet(isPresented: .init(get: { auth.pendingLogin != nil }, set: { if !$0 { auth.cancelLogin() } })) { LoginSheet(domain: auth.pendingLogin?.domain ?? domain) }
    }
    private func go() { guard isAddress else { if let s = schools.first { domain = s.domain } else { return }; return go() }; do { error = nil; try auth.startLogin(domain: domain) } catch { self.error = error.localizedDescription } }
}

/// The school's own sign-in page.
struct LoginSheet: View {
    @Environment(AuthManager.self) private var auth
    @Environment(Library.self) private var library
    var domain: String
    @State private var error: String?
    var body: some View {
        VStack(spacing: 0) {
            HStack { Text(domain).font(.geist(14, .medium)).foregroundStyle(Color.ink); Spacer(); Button("Cancel") { auth.cancelLogin() }.buttonStyle(QuietButton()).keyboardShortcut(.cancelAction) }.padding(10)
            if let error { Text(error).foregroundStyle(Color.ink).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.panel) } else { LoginWebView(domain: domain) { result in
                switch result {
                case .success(let session): do { return try await auth.completeLogin(session, library) } catch { self.error = error.localizedDescription }
                case .failure(let e): error = e.localizedDescription
                }
                return false
            } }
        }.frame(width: 900, height: 720)
    }
}
