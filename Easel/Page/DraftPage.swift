import SwiftUI
import UniformTypeIdentifiers

/// Writing, with nothing else on the page. Whatever is open beside the assignment stays open beside this.
struct DraftPage: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var workspace: Workspace, item: Item
    var narrow: Bool
    @State private var asking = false
    private var key: String { workspace.id }

    var body: some View {
        let writing = library.desk.writing(key), query = library.query(API.assignment(workspace.course ?? 0, item.number)), a = query.value, s = library.query(API.submission(workspace.course ?? 0, item.number)).value ?? a?.submission, going = Submitting.on(key)
        VStack(spacing: 0) {
            about(a, s)
            RichEditor(text: Bindable(writing).text, inset: inset) {
                Text(count(writing.text.words, "word") + (narrow ? "" : library.desk.draftSaved(key).map { ", saved \($0.ago)" } ?? "")).font(.geist(13)).lineLimit(1).padding(.trailing, 4)
                IconButton("download", "Export") { export(writing.text) }
                if going.sending { ProgressView().controlSize(.small) }
                else if let a, a.takesDraft, a.shut(s) == nil { Button(s?.submittedAt != nil ? "New attempt" : "Submit") { asking = true }.buttonStyle(InkButton()).disabled(asking || writing.text.length == 0) }
            } notice: {
                if asking, let a {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Submit this draft?").font(.geist(14, .medium)).foregroundStyle(Color.ink)
                            Text((["As \(a.takes("online_text_entry") ? "text" : "\(a.fileName).pdf"), \(writing.text.gist)."] + a.submitNotes(s, library)).joined(separator: " ")).font(.geist(13)).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 12)
                        Button("Cancel") { asking = false }.buttonStyle(QuietButton())
                        Button("Submit") { asking = false; Task { if await a.submitDraft(workspace, library) { opener.doneDoing() } } }.buttonStyle(InkButton())
                    }.padding(.horizontal, inset).padding(.vertical, 12).background(Color.focus.opacity(0.07)).hairline(.bottom)
                }
                if let t = going.trouble, !going.sending { Text(t).foregroundStyle(Color.late).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, inset).padding(.vertical, 10).hairline(.bottom) }
            }
        }
        .frame(maxWidth: 800).frame(maxWidth: .infinity)
        .task { await query.load(maxAge: 60); await Materials.of(workspace).gather(workspace, library) }
        .onDisappear { writing.keep() }
    }
    private var inset: CGFloat { narrow ? 22 : 40 }

    /// The two things worth knowing while writing, and what is worth having open.
    private func about(_ a: Assignment?, _ s: Submission?) -> some View {
        let beside = opener.columns(workspace), near = ((a?.rubric?.isEmpty == false ? [Item(kind: .rubric, context: workspace.context, ref: item.ref, title: "Rubric")] : []) + Materials.of(workspace).shown(workspace, library).flatMap(\.items)).filter { !beside.contains($0) }
        return HStack(spacing: 8) {
            if let a {
                let due = a.dueAt ?? library.desk.date(workspace.course ?? 0, a.id)
                Text([due.map { "Due \($0.dueShort), \($0.left.prefix(1).lowercased() + $0.left.dropFirst())" }, a.pointsPossible.map { count($0, "point") }].compactMap { $0 }.joined(separator: ". ")).foregroundStyle(s?.isIn != true && (due ?? .distantFuture) < .now ? Color.late : Color.second).lineLimit(1)
            }
            Spacer(minLength: 8)
            if !near.isEmpty {
                Menu { ForEach(near) { i in Button(i.title) { opener.open(i, apart: false) } } } label: { HStack(spacing: 6) { Icon("dockPane", size: 15); Text("Open beside").font(.geist(13, .medium)) }.foregroundStyle(Color.ink).padding(.horizontal, 10).frame(height: 28).rowHover().overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.ring) } }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            }
        }.padding(.horizontal, inset).frame(height: 48)
    }

    private func export(_ text: NSAttributedString) {
        // Word files made here can't carry pictures, so drafts with any go out as PDF first.
        let word = UTType("org.openxmlformats.wordprocessingml.document") ?? .rtf, some = !text.pictures.isEmpty
        let panel = NSSavePanel(); panel.allowedContentTypes = some ? [.pdf] : [word, .pdf]; panel.showsContentTypes = !some; panel.nameFieldStringValue = "Draft"
        panel.begin { if $0 == .OK, let to = panel.url {
            if to.pathExtension.lowercased() == "pdf" { _ = text.pdf(to: to) }
            else if let data = try? text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML]) { try? data.write(to: to) }
        } }
    }
}
