import SwiftUI
import Observation

/// What the person has laid out: work opened lately, what is beside it, pins, dates and drafts.
/// Lives on this Mac only, apart from anything Canvas stores.
@MainActor @Observable
final class Desk {
    struct Saved: Codable {
        var open: [Workspace] = []
        var columns: [String: [Item]] = [:]
        var widths: [String: Double] = [:]
        var pins: [String: [Item]] = [:]
        var hidden: [String: [String]] = [:]
        var dates: [String: Date] = [:]
        var marks: [String: String] = [:]
        var sections: [String: Section] = [:]
        var finished: [String] = []
        /// Words typed but not sent yet: replies, comments, messages.
        var words: [String: String] = [:]
        /// Modules left open, by course.
        var modules: [String: [Int]] = [:]
        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            open = (try? c.decode([Workspace].self, forKey: .open)) ?? []
            columns = (try? c.decode([String: [Item]].self, forKey: .columns)) ?? [:]
            widths = (try? c.decode([String: Double].self, forKey: .widths)) ?? [:]
            pins = (try? c.decode([String: [Item]].self, forKey: .pins)) ?? [:]
            hidden = (try? c.decode([String: [String]].self, forKey: .hidden)) ?? [:]
            dates = (try? c.decode([String: Date].self, forKey: .dates)) ?? [:]
            marks = (try? c.decode([String: String].self, forKey: .marks)) ?? [:]
            sections = (try? c.decode([String: Section].self, forKey: .sections)) ?? [:]
            finished = (try? c.decode([String].self, forKey: .finished)) ?? []
            words = (try? c.decode([String: String].self, forKey: .words)) ?? [:]
            modules = (try? c.decode([String: [Int]].self, forKey: .modules)) ?? [:]
        }
    }
    private(set) var saved = Saved()
    @ObservationIgnored private var folder: URL?
    @ObservationIgnored private var writing: Task<Void, Never>?

    func open(domain: String, user: Int) {
        let home = URL.applicationSupportDirectory.appending(path: Demo.folder).appending(path: "\(domain)-\(user)")
        guard folder != home else { return }
        folder = home
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        saved = (try? JSONDecoder().decode(Saved.self, from: Data(contentsOf: home.appending(path: "desk.json")))) ?? Saved()
    }
    func close() { saveNow(); folder = nil; saved = Saved(); writings = [:]; attached = [:]; tries = [:] }

    private func edit(_ change: (inout Saved) -> Void) {
        change(&saved)
        writing?.cancel()
        writing = Task { try? await Task.sleep(for: .milliseconds(400)); if !Task.isCancelled { saveNow() } }
    }
    func saveNow() {
        writings.values.forEach { $0.keep() }
        guard let folder, let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: folder.appending(path: "desk.json"), options: .atomic)
    }

    // MARK: Work opened lately, which search puts first
    var openWork: [Workspace] { saved.open }
    func keepOpen(_ w: Workspace) {
        guard w.isWork else { return }
        if !saved.open.contains(w) { edit { $0.open.append(w) } }
    }
    func closeWork(_ w: Workspace) { edit { $0.open.removeAll { $0 == w } } }


    // MARK: Layouts
    // Each window has its own; `scope` is empty for the first main window. See `Opener`.
    func columns(_ w: Workspace, scope: String) -> [Item]? { saved.columns[scope + w.id] }
    func setColumns(_ w: Workspace, scope: String, _ items: [Item]) { edit { $0.columns[scope + w.id] = items } }
    func section(_ context: String, scope: String) -> Section? { saved.sections[scope + context] }
    func setSection(_ context: String, scope: String, _ section: Section) { edit { $0.sections[scope + context] = section } }
    func setWidth(_ key: String, _ width: CGFloat) { edit { $0.widths[key] = Double(width) } }
    /// A window that has been closed for good takes its layout with it.
    func forget(scope: String) {
        guard !scope.isEmpty else { return }
        edit { s in s.columns = s.columns.filter { !$0.key.hasPrefix(scope) }; s.sections = s.sections.filter { !$0.key.hasPrefix(scope) } }
    }

    // MARK: Unsent words and files, shared so the same reply in two windows is one reply
    func words(_ key: String) -> Binding<String> {
        .init(get: { self.saved.words[key] ?? "" }, set: { new in guard new != self.saved.words[key] ?? "" else { return }; self.edit { $0.words[key] = new.isEmpty ? nil : new } })
    }
    private var attached: [String: [URL]] = [:]
    func files(_ key: String) -> Binding<[URL]> { .init(get: { self.attached[key] ?? [] }, set: { self.attached[key] = $0.isEmpty ? nil : $0 }) }

    // MARK: Modules left open
    func openModules(_ course: Int) -> Set<Int>? { saved.modules[String(course)].map(Set.init) }
    func setOpenModules(_ course: Int, _ ids: Set<Int>) { edit { $0.modules[String(course)] = ids.sorted() } }

    // MARK: What-if scores, kept while the app is open
    private var tries: [Int: [Int: Double]] = [:]
    func tries(_ course: Int) -> [Int: Double] { tries[course] ?? [:] }
    func setTries(_ course: Int, _ to: [Int: Double]) { tries[course] = to.isEmpty ? nil : to }

    // MARK: Materials
    func pins(_ key: String) -> [Item] { saved.pins[key] ?? [] }
    func isPinned(_ item: Item, _ key: String) -> Bool { pins(key).contains(item) }
    func pin(_ item: Item, _ key: String, _ on: Bool) { edit { s in s.pins[key] = (s.pins[key] ?? []).filter { $0 != item } + (on ? [item] : []) } }
    func hidden(_ key: String) -> Set<String> { Set(saved.hidden[key] ?? []) }
    func hide(_ item: Item, _ key: String) { edit { $0.hidden[key, default: []].append(item.id) } }
    func unhide(_ key: String) { edit { $0.hidden[key] = nil } }

    // MARK: The person's own dates for work Canvas has none for
    func date(_ course: Int, _ assignment: Int) -> Date? { saved.dates["\(course)/\(assignment)"] }
    func setDate(_ date: Date?, _ course: Int, _ assignment: Int) { edit { $0.dates["\(course)/\(assignment)"] = date } }
    func isFinished(_ course: Int, _ assignment: Int) -> Bool { saved.finished.contains("\(course)/\(assignment)") }
    func setFinished(_ on: Bool, _ course: Int, _ assignment: Int) { let k = "\(course)/\(assignment)"; edit { s in s.finished.removeAll { $0 == k }; if on { s.finished.append(k) } } }

    var marks: [String: String] { saved.marks }
    func setMark(_ context: String, _ name: String?) { edit { $0.marks[context] = name } }

    // MARK: Comments seen
    func seen(_ key: String) -> Date? { Double(saved.words["seen/" + key] ?? "").map(Date.init(timeIntervalSince1970:)) }
    func see(_ key: String) { edit { $0.words["seen/" + key] = String(Date.now.timeIntervalSince1970) } }

    // MARK: Drafts
    /// A draft being written. One object per draft, so every window shows the same words.
    @MainActor @Observable final class Writing {
        var text: NSAttributedString { didSet { changed = true; later() } }
        @ObservationIgnored private var changed = false
        @ObservationIgnored private var saving: Task<Void, Never>?
        @ObservationIgnored private let save: (NSAttributedString) -> Void
        init(_ text: NSAttributedString, save: @escaping (NSAttributedString) -> Void) { self.text = text; self.save = save }
        private func later() { saving?.cancel(); saving = Task { [weak self] in try? await Task.sleep(for: .milliseconds(600)); if !Task.isCancelled { self?.keep() } } }
        func keep() { if changed { changed = false; save(text) } }
    }
    @ObservationIgnored private var writings: [String: Writing] = [:]
    func writing(_ key: String) -> Writing {
        if let known = writings[key] { return known }
        let made = Writing(draft(key)) { [weak self] in self?.setDraft(key, $0) }
        writings[key] = made
        return made
    }
    /// Whether anything has been written, without opening what hasn't been asked for.
    func hasDraft(_ key: String) -> Bool { if let w = writings[key] { return w.text.length > 0 }; return draftSaved(key) != nil && writing(key).text.length > 0 }
    func draftSaved(_ key: String) -> Date? { draftPlace(key).flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path())[.modificationDate] as? Date } }
    private func draftPlace(_ key: String) -> URL? { folder?.appending(path: "draft-" + key.replacingOccurrences(of: "/", with: "-") + ".rtfd") }
    private func draft(_ key: String) -> NSAttributedString {
        guard let place = draftPlace(key), let text = try? NSAttributedString(url: place, options: [.documentType: NSAttributedString.DocumentType.rtfd], documentAttributes: nil) else { return NSAttributedString() }
        return text
    }
    private func setDraft(_ key: String, _ text: NSAttributedString) {
        guard let place = draftPlace(key) else { return }
        let all = NSRange(location: 0, length: text.length)
        try? text.fileWrapper(from: all, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd]).write(to: place, options: .atomic, originalContentsURL: nil)
    }
}
