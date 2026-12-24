import SwiftUI
import Observation

/// Work on its way to Canvas. Lives outside any window, so leaving the page neither stops it nor starts it twice.
@MainActor @Observable
final class Submitting {
    static private(set) var going: [String: Submitting] = [:]
    static func on(_ key: String) -> Submitting { if let g = going[key] { return g }; let made = Submitting(); going[key] = made; return made }

    private(set) var sending = false
    /// How much of each file is up, 0 to 1.
    private(set) var progress: [URL: Double] = [:]
    /// Files Canvas already has, so trying again sends only the rest.
    @ObservationIgnored private var up: [URL: Int] = [:]
    var trouble: String?

    /// Sends the work. When Canvas's answer is lost, looks at what it has before saying anything went wrong.
    func send(files: [URL], path: String, submission: Query<Submission>, _ form: @escaping ([Int]) async throws -> CanvasClient.Form) async -> Bool {
        guard !sending else { return false }
        sending = true; trouble = nil
        defer { sending = false; progress = [:] }
        let before = submission.value?.attempt ?? 0, start = Date.now
        do {
            var ids: [Int] = []
            for f in files {
                if let have = up[f] { progress[f] = 1; ids.append(have); continue }
                let id = try await CanvasClient.shared.upload(f, to: path + "/submissions/self/files") { p in Task { @MainActor in self.progress[f] = p } }
                up[f] = id; progress[f] = 1; ids.append(id)
            }
            try await CanvasClient.shared.send("POST", path + "/submissions", try await form(ids))
            up = [:]
            return true
        } catch {
            await submission.refresh()
            if submission.error == nil, let s = submission.value, (s.attempt ?? 0) > before, let when = s.submittedAt, when > start.addingTimeInterval(-60) { up = [:]; return true }
            let sent = files.filter { up[$0] != nil }.map(\.lastPathComponent), left = files.filter { up[$0] == nil }.map(\.lastPathComponent)
            let detail = files.count < 2 ? "" : left.isEmpty ? " The files are up, but the work isn’t submitted." : sent.isEmpty ? "" : " \(sent.formatted()) went up, \(left.formatted()) didn’t."
            trouble = (submission.error == nil ? "Not submitted. " : "Easel can’t tell whether this was submitted. Check again once you’re online. ") + CanvasError(error).localizedDescription + detail
            return false
        }
    }
}

extension NSAttributedString {
    /// Pasted pictures, in order.
    var pictures: [URL] {
        var out: [URL] = []
        enumerateAttribute(.attachment, in: NSRange(location: 0, length: length)) { v, _, _ in
            guard let a = v as? NSTextAttachment else { return }
            let data = a.fileWrapper?.regularFileContents ?? a.contents ?? a.image?.tiffRepresentation
            guard let data, let picture = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) else { return }
            let to = URL.temporaryDirectory.appending(path: "Picture \(out.count + 1) \(UUID().uuidString.prefix(6)).png")
            if (try? picture.write(to: to)) != nil { out.append(to) }
        }
        return out
    }
    /// HTML with its pictures stored in Canvas, so whoever reads it sees them.
    @MainActor func canvasHTMLWithPictures(_ me: Int) async throws -> String {
        let pictures = pictures
        guard !pictures.isEmpty else { return canvasHTML }
        var tags: [String] = []
        for p in pictures {
            let id = try await CanvasClient.shared.upload(p, to: "/api/v1/users/self/files", extra: [("parent_folder_path", "Easel pictures")])
            let file = try Wire.decoder.decode(CanvasFile.self, from: await CanvasClient.shared.data("/api/v1/files/\(id)"))
            let key = file.url.flatMap { URLComponents(string: $0)?.queryItems?.first { $0.name == "verifier" }?.value }
            tags.append("<img src=\"/users/\(me)/files/\(id)/preview\(key.map { "?verifier=" + $0 } ?? "")\" alt=\"\">")
            try? FileManager.default.removeItem(at: p)
        }
        var html = canvasHTML, from = html.startIndex
        for tag in tags {
            guard let r = html.range(of: "<img[^>]*>", options: .regularExpression, range: from..<html.endIndex) else { html += tag; from = html.endIndex; continue }
            let at = html.distance(from: html.startIndex, to: r.lowerBound); html.replaceSubrange(r, with: tag); from = html.index(html.startIndex, offsetBy: at + tag.count)
        }
        return html
    }
    /// The draft on letter pages, pictures included.
    @MainActor func pdf(to place: URL) -> Bool {
        let info = NSPrintInfo(); info.jobDisposition = .save; info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = place
        info.topMargin = 72; info.bottomMargin = 72; info.leftMargin = 72; info.rightMargin = 72; info.isVerticallyCentered = false; info.horizontalPagination = .fit
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: info.paperSize.width - 144, height: 100)), black = NSMutableAttributedString(attributedString: self)
        black.addAttribute(.foregroundColor, value: NSColor.black, range: NSRange(location: 0, length: length))
        view.appearance = NSAppearance(named: .aqua); view.textStorage?.setAttributedString(black); view.sizeToFit()
        let work = NSPrintOperation(view: view, printInfo: info); work.showsPrintPanel = false; work.showsProgressPanel = false
        return work.run()
    }
}
