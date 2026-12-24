import SwiftUI

/// Classmates' work this person has been asked to review. Only Canvas's GraphQL knows whose.
struct PeerReviews: Decodable {
    struct Reply: Decodable { var data: Body?; var errors: [Problem]? }
    struct Problem: Decodable { var message: String? }
    struct Body: Decodable { var assignment: PeerReviews? }
    struct Association: Decodable { var _id: String }
    struct Person: Decodable { var _id: String; var name: String? }
    struct File: Decodable { var _id: String; var displayName: String? }
    struct Work: Decodable { var _id: String; var attempt: Int?; var body: String?; var url: String?; var submissionType: String?; var attachments: [File]? }
    struct Review: Decodable, Identifiable { var _id: String; var available: Bool?; var workflowState: String?; var anonymousId: String?; var anonymizedUser: Person?; var submission: Work?; var id: String { _id } }
    var rubricAssociation: Association?
    var assessmentRequestsForCurrentUser: [Review]?

    static func load(_ assignment: Int) async throws -> PeerReviews {
        try await ask("""
        query($id: ID!) { assignment(id: $id) { rubricAssociation { _id } assessmentRequestsForCurrentUser { _id available workflowState anonymousId anonymizedUser { _id name } submission { _id attempt body url submissionType attachments { _id displayName } } } } }
        """, ["id": .string(String(assignment))], as: Reply.self) { $0.data?.assignment } problems: { $0.errors }
    }
    struct Commented: Decodable { var data: Made?; var errors: [Problem]?; struct Made: Decodable { var createSubmissionComment: Result? }; struct Result: Decodable { var errors: [Problem]? } }
    static func comment(_ text: String, on work: Work, as own: Int?) async throws {
        var input: [String: JSONValue] = ["submissionId": .string(work._id), "attempt": .number(Double(work.attempt ?? 1)), "comment": .string(text)]
        if let own { input["reviewerSubmissionId"] = .string(String(own)) }
        _ = try await ask("mutation($input: CreateSubmissionCommentInput!) { createSubmissionComment(input: $input) { errors { message } } }", ["input": .map(input)], as: Commented.self) { $0.data?.createSubmissionComment } problems: { $0.errors ?? $0.data?.createSubmissionComment?.errors }
    }
    private static func ask<R: Decodable, T>(_ query: String, _ variables: [String: JSONValue], as: R.Type, _ pick: (R) -> T?, problems: (R) -> [Problem]?) async throws -> T {
        let data = try await CanvasClient.shared.send("POST", "/api/graphql", json: .map(["query": .string(query), "variables": .map(variables)]))
        // Plain decoding: GraphQL already speaks in camel case.
        let reply = try JSONDecoder().decode(R.self, from: data)
        if let wrong = problems(reply)?.compactMap(\.message), !wrong.isEmpty { throw Refused(errorDescription: wrong.joined(separator: "\n")) }
        guard let value = pick(reply) else { throw Refused(errorDescription: "Canvas didn’t send the reviews.") }
        return value
    }
    struct Refused: LocalizedError { var errorDescription: String? }
}

struct ReviewDoc: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var item: Item
    @State private var found: PeerReviews?
    @State private var failure: String?
    @State private var chosen = ""
    @State private var points: [String: [String: Double]] = [:]
    @State private var sending = false
    private var course: Int { item.course ?? 0 }

    var body: some View {
        Group {
            if let found {
                let all = found.assessmentRequestsForCurrentUser ?? []
                if all.isEmpty { Empty("people", "No reviews assigned to you yet") } else {
                    let review = all.first { $0.id == chosen } ?? all.first { $0.workflowState != "completed" } ?? all[0]
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            if all.count > 1 { Choice(label: "Review", value: .init(get: { review.id }, set: { chosen = $0 }), options: all.enumerated().map { ($1.id, name($1, $0) + ($1.workflowState == "completed" ? ", done" : "")) }).fixedSize().padding(.leading, -9) }
                            else { Text(name(review, 0)).font(.geist(20, .medium)).foregroundStyle(Color.ink) }
                            if review.available == false { Text("Nothing has been handed in to review yet.").foregroundStyle(Color.ink) } else { work(review); marks(review, found.rubricAssociation?._id) }
                        }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else if let failure { Empty("people", failure) { Task { await load() } } } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task { await library.query(API.assignment(course, item.number)).load(maxAge: 300); await library.query(API.submission(course, item.number)).load(maxAge: 300); await load() }
    }
    private func load() async { do { found = try await PeerReviews.load(item.number); failure = nil } catch { failure = CanvasError(error).localizedDescription } }
    private func name(_ r: PeerReviews.Review, _ i: Int) -> String { r.anonymizedUser?.name ?? "Classmate \(i + 1)" }

    @ViewBuilder private func work(_ r: PeerReviews.Review) -> some View {
        if let w = r.submission {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(w.attachments ?? [], id: \._id) { f in
                    let page = Item.file(Int(f._id) ?? 0, f.displayName ?? "File", in: item.context)
                    Button { opener.open(page, from: item) } label: { HStack(spacing: 10) { Icon(page.icon); Text(page.title).foregroundStyle(Color.ink).lineLimit(1); Spacer() }.padding(.horizontal, 12).frame(height: 42).rowHover() }.buttonStyle(.plain).cardSurface()
                }
                if let u = w.url, w.submissionType == "online_url" { Button { opener.open(.web(u, u), from: item) } label: { HStack { Icon("link"); Text(u).lineLimit(1).foregroundStyle(Color.focus) } }.buttonStyle(.plain) }
                if let b = w.body, !b.plain.isEmpty { HTMLView(html: b, source: item, fits: true).padding(14).cardSurface() }
            }
        }
    }

    private func marks(_ r: PeerReviews.Review, _ association: String?) -> some View {
        let rubric = association == nil ? [] : library.query(API.assignment(course, item.number)).value?.rubric ?? [], given = points[r.id] ?? [:], words = library.desk.words("review/\(r.id)")
        return VStack(alignment: .leading, spacing: 16) {
            if !rubric.isEmpty {
                Tray("Rubric") {
                    Rows(rubric) { row in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack { Text(row.description ?? "").font(.geist(14, .medium)).foregroundStyle(Color.ink); Spacer(); Text("\(given[row.id].map { $0.points + " / " } ?? "")\((row.points ?? 0).points)") }
                            FlowRow {
                                ForEach(row.ratings ?? [], id: \.self) { rate in
                                    let on = given[row.id] != nil && given[row.id] == rate.points
                                    Button("\((rate.points ?? 0).points)  \(rate.description ?? "")") { points[r.id, default: [:]][row.id] = rate.points }.buttonStyle(.plain).font(.geist(13, on ? .medium : .regular)).foregroundStyle(on ? Color.shell : Color.ink)
                                        .padding(.horizontal, 10).frame(height: 28).background(on ? Color.ink : Color.tray, in: .rect(cornerRadius: 7)).help(rate.longDescription?.plain ?? "").accessibilityAddTraits(on ? .isSelected : [])
                                }
                            }
                            Field(prompt: "Comment on this", text: library.desk.words("review/\(r.id)/\(row.id)"))
                        }.padding(12)
                    }
                }
            }
            TextField("", text: words, prompt: .quiet("Comment for your classmate"), axis: .vertical).labelsHidden().accessibilityLabel("Comment for your classmate").textFieldStyle(.plain).lineLimit(3...12).foregroundStyle(Color.ink).padding(12).cardSurface()
            let who = r.anonymizedUser?.name ?? "Your classmate", a = library.query(API.assignment(course, item.number)).value, left = rubric.filter { given[$0.id] == nil }.count
            Text(a?.anonymousPeerReviews == true ? "\(who) won’t see your name. Your instructor will." : "\(who) and your instructor will see this with your name.").foregroundStyle(Color.ink)
            HStack {
                Text(r.workflowState == "completed" ? "Review sent. Sending again changes the rubric and adds another comment." : left > 0 ? "Rate \(left == rubric.count ? "each row" : count(left, "more row")) to send." : "").font(.geist(13)).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if sending { ProgressView().controlSize(.small) }
                Button(r.workflowState == "completed" ? "Send again" : "Send review") { send(r, rubric, association) }.buttonStyle(InkButton())
                    .disabled(sending || (rubric.isEmpty ? words.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : rubric.contains { given[$0.id] == nil }))
            }
        }
    }

    private func send(_ r: PeerReviews.Review, _ rubric: [Rubric], _ association: String?) {
        sending = true
        Task {
            let words = library.desk.words("review/\(r.id)")
            var rated = false
            let ok = await library.change {
                if !rubric.isEmpty, let association {
                    var form: CanvasClient.Form = [("rubric_assessment[assessment_type]", "peer_review")]
                    if let who = r.anonymizedUser?._id { form.append(("rubric_assessment[user_id]", who)) } else if let who = r.anonymousId { form.append(("rubric_assessment[anonymous_id]", who)); form.append(("graded_anonymously", "true")) }
                    for row in rubric {
                        form.append(("rubric_assessment[criterion_\(row.id)][points]", (points[r.id]?[row.id] ?? 0).points))
                        form.append(("rubric_assessment[criterion_\(row.id)][comments]", library.desk.words("review/\(r.id)/\(row.id)").wrappedValue))
                    }
                    try await CanvasClient.shared.send("POST", "/courses/\(course)/rubric_associations/\(association)/assessments", form)
                    rated = true
                    for row in rubric { library.desk.words("review/\(r.id)/\(row.id)").wrappedValue = "" }
                }
                let text = words.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty, let work = r.submission { try await PeerReviews.comment(text, on: work, as: library.query(API.submission(course, item.number)).value?.id); words.wrappedValue = "" }
            }
            if ok { library.say("Review sent") } else if rated, let why = library.problem { library.problem = "Your rubric went through, but the comment didn’t. \(why) It’s still in the box." }
            await load(); sending = false
        }
    }
}
