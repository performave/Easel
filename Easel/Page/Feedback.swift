import SwiftUI

/// The grade and the words behind it, which are one thing.
struct Feedback: View {
    @Environment(Library.self) private var library
    var assignment: Assignment, submission: Submission, context: String
    @State private var width: CGFloat = 640
    var body: some View {
        let wide = width > 470
        Group {
            if wide { HStack(alignment: .top, spacing: 0) { mark.frame(width: 206).frame(maxHeight: .infinity, alignment: .top).background(Color.focus.opacity(0.055)); said } }
            else { VStack(alignment: .leading, spacing: 0) { mark.frame(maxWidth: .infinity, alignment: .leading).background(Color.focus.opacity(0.055)); said } }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity).clipShape(.rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.ring) }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
    private var said: some View { Comments(assignment: assignment, submission: submission, context: context, large: true).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading) }

    private var mark: some View {
        let a = assignment, s = submission, whole = a.pointsPossible ?? 0
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                if s.excused == true { Text("Excused").font(.geist(26, .semibold)).foregroundStyle(Color.ink); Text("This doesn’t count in your grade.").fixedSize(horizontal: false, vertical: true) }
                else if ["pass_fail", "letter_grade", "gpa_scale", "percent"].contains(a.gradingType) {
                    Text((s.grade ?? "–").sentence).font(.geist(38, .semibold)).tracking(-0.8).foregroundStyle(Color.ink)
                    if let score = s.score, whole > 0 { Text("\(score.points) of \(whole.points) points") }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 7) { Text(s.score?.points ?? s.grade ?? "–").font(.geist(46, .semibold)).tracking(-1.4).foregroundStyle(Color.ink); if whole > 0 { Text("of \(whole.points)").font(.geist(16)) } }
                    if let score = s.score, whole > 0 { Text((score / whole).formatted(.percent.precision(.fractionLength(0...1)))).font(.geist(14, .medium)).foregroundStyle(Color.ink) }
                }
                if let cut = s.pointsDeducted, cut > 0 { Text("\(cut.points) taken off for being late").foregroundStyle(Color.soon).fixedSize(horizontal: false, vertical: true).padding(.top, 4) }
            }
            if let stats = a.scoreStatistics, let low = stats.min, let mean = stats.mean, let high = stats.max { spread(low, mean, high, s.score) }
        }.padding(20)
    }
    /// Where this sits among everyone's.
    private func spread(_ low: Double, _ mean: Double, _ high: Double, _ mine: Double?) -> some View {
        let from = min(low, mine ?? low), to = max(high, mine ?? high, from + 1), at = { (v: Double) in CGFloat((v - from) / (to - from)) }
        return VStack(alignment: .leading, spacing: 5) {
            GeometryReader { g in
                Capsule().fill(Color.focus.opacity(0.25)).frame(height: 2).frame(maxHeight: .infinity)
                Capsule().fill(Color.second).frame(width: 2, height: 10).position(x: at(mean) * g.size.width, y: g.size.height / 2)
                if let mine { Circle().fill(Color.focus).frame(width: 12, height: 12).position(x: min(max(6, at(mine) * g.size.width), g.size.width - 6), y: g.size.height / 2) }
            }.frame(height: 14)
            HStack(spacing: 0) { Text("Low \(low.points)"); Spacer(minLength: 4); Text("Mean \(((mean * 10).rounded() / 10).points)"); Spacer(minLength: 4); Text("High \(high.points)") }.font(.geist(12)).lineLimit(1).minimumScaleFactor(0.8)
        }.accessibilityElement(children: .ignore).accessibilityLabel("Class scores: low \(low.points), mean \(mean.points), high \(high.points)" + (mine.map { ", yours \($0.points)" } ?? ""))
    }
}

/// What people have said about the work, and a way to answer.
struct Comments: View {
    @Environment(Library.self) private var library
    var assignment: Assignment, submission: Submission?, context: String
    var large = false
    @State private var writing = false
    @State private var toGroup = false
    @State private var sending = false
    @FocusState private var focused: Bool
    private var key: String { "\(context)/\(assignment.id)" }
    private var path: String { "/api/v1/\(context)/assignments/\(assignment.id)" }

    var body: some View {
        let group = assignment.group(library), all = submission?.submissionComments ?? [], text = library.desk.words(key + "/comment"), enclosed = library.desk.files(key + "/comment"), me = library.query(API.me).value?.id
        VStack(alignment: .leading, spacing: 18) {
            ForEach(all) { c in
                let mine = c.authorId != nil && c.authorId == me
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 9) {
                        Avatar(user: person(c), size: 28)
                        VStack(alignment: .leading, spacing: 0) { Text(mine ? "You" : c.authorName ?? "Anonymous").font(.geist(14, .medium)).foregroundStyle(Color.ink); Text([part(c, group), c.createdAt?.dueShort].compactMap { $0 }.joined(separator: ", ")).font(.geist(13)) }
                    }
                    Text((c.comment ?? "").contains("<") ? (c.comment ?? "").plain : c.comment ?? "").font(.geist(large && !mine ? 16 : 14)).lineSpacing(large && !mine ? 5 : 3).foregroundStyle(Color.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    ForEach(c.attachments ?? []) { FileRow(file: $0, context: context) }
                }
            }
            if all.isEmpty, large { Text("No comments") }
            if writing || !text.wrappedValue.isEmpty || !enclosed.wrappedValue.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("", text: text, prompt: .quiet(toGroup && group != nil ? "Write to your group and instructor" : "Write to your instructor"), axis: .vertical).labelsHidden().accessibilityLabel("Comment").textFieldStyle(.plain).lineLimit(3...10).foregroundStyle(Color.ink).focused($focused).padding(10).cardSurface()
                    ForEach(enclosed.wrappedValue, id: \.self) { f in HStack(spacing: 6) { Icon("paperclip", size: 15); Text(f.lastPathComponent).font(.geist(13)).lineLimit(1); IconButton("close", "Remove \(f.lastPathComponent)", size: 22) { enclosed.wrappedValue.removeAll { $0 == f } } } }
                    if let group { Toggle("Also send to everyone in \(group.name ?? "your group")", isOn: $toGroup).font(.geist(13)).foregroundStyle(Color.ink) }
                    HStack(spacing: 8) {
                        Button(sending ? "Sending" : "Send") { send(text, enclosed, group != nil) }.buttonStyle(InkButton()).disabled(sending || text.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty)
                        Button("Cancel") { text.wrappedValue = ""; enclosed.wrappedValue = []; writing = false }.buttonStyle(QuietButton())
                        IconButton("paperclip", "Attach files") { pick(many: true) { enclosed.wrappedValue += $0 } }
                    }
                }.onAppear { if writing { focused = true } }
            } else { Button(all.isEmpty ? "Write a comment" : "Reply") { writing = true }.buttonStyle(QuietButton()) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func send(_ text: Binding<String>, _ enclosed: Binding<[URL]>, _ grouped: Bool) {
        let words = text.wrappedValue
        sending = true
        Task {
            if await library.change({
                var form: CanvasClient.Form = [("comment[text_comment]", words)] + (toGroup && grouped ? [("comment[group_comment]", "true")] : [])
                for f in enclosed.wrappedValue { form.append(("comment[file_ids][]", String(try await CanvasClient.shared.upload(f, to: path + "/submissions/self/comments/files")))) }
                try await CanvasClient.shared.send("PUT", path + "/submissions/self", form)
            }) { text.wrappedValue = ""; enclosed.wrappedValue = []; writing = false; await library.query(API.submission(Library.id(context, "courses") ?? 0, assignment.id)).refresh() }
            sending = false
        }
    }
    private func person(_ c: Submission.Comment) -> User? {
        guard let id = c.authorId else { return nil }
        if id == library.query(API.me).value?.id { return library.query(API.me).value }
        return library.course(Library.id(context, "courses"))?.teachers?.first { $0.id == id } ?? library.query(API.people(context)).value?.first { $0.id == id }
    }
    /// Who a comment is from, when it isn't obvious.
    private func part(_ c: Submission.Comment, _ group: StudentGroup?) -> String? {
        guard let id = c.authorId, id != library.query(API.me).value?.id else { return nil }
        if library.course(Library.id(context, "courses"))?.teachers?.contains(where: { $0.id == id }) == true { return "Instructor" }
        if let known = library.query(API.people(context)).value?.first(where: { $0.id == id })?.part, known != .student { return known.rawValue }
        if let group, library.query(API.people("groups/\(group.id)")).value?.contains(where: { $0.id == id }) == true { return group.name }
        return assignment.peerReviews == true ? "Peer reviewer" : nil
    }
}
