import SwiftUI
import CryptoKit

// MARK: What Canvas sends

struct QuizSession: Decodable, Identifiable, Hashable {
    var id: Int
    var attempt: Int?
    var validationToken: String?
    var startedAt: Date?
    var endAt: Date?
    var finishedAt: Date?
    var workflowState: String?
    var score: Double?
    var keptScore: Double?
    var quizPointsPossible: Double?
    var attemptsLeft: Int?
    var timeSpent: Int?
    var running: Bool { workflowState == "untaken" }
}
/// Canvas gives every attempt at a quiz the same id.
private struct Try: Identifiable { var session: QuizSession; var id: Int { session.attempt ?? 0 } }
struct QuizSessions: Decodable { var quizSubmissions: [QuizSession] }

struct QuizQuestion: Decodable, Identifiable {
    struct Answer: Decodable, Hashable { var id: JSONValue?; var text: String?; var html: String?; var blankId: String?; var key: String { id?.text ?? "" } }
    struct Match: Decodable, Hashable { var matchId: Int; var text: String? }
    var id: Int
    var position: Int?
    var questionType: String?
    var questionText: String?
    var answers: [Answer]?
    var matches: [Match]?
    var flagged: Bool?
    var answer: JSONValue?
}
struct QuizQuestions: Decodable { var quizSubmissionQuestions: [QuizQuestion] }

/// JSON whose shape depends on something else, such as the kind of question it answers.
enum JSONValue: Codable, Hashable {
    case none, flag(Bool), number(Double), string(String), list([JSONValue]), map([String: JSONValue])
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .none } else if let v = try? c.decode(Bool.self) { self = .flag(v) } else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) } else if let v = try? c.decode([JSONValue].self) { self = .list(v) } else { self = .map(try c.decode([String: JSONValue].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .none: try c.encodeNil()
        case .flag(let v): try c.encode(v)
        case .number(let v): if v == v.rounded(), abs(v) < 1e15 { try c.encode(Int(v)) } else { try c.encode(v) }
        case .string(let v): try c.encode(v)
        case .list(let v): try c.encode(v)
        case .map(let v): try c.encode(v)
        }
    }
    var text: String {
        switch self {
        case .string(let s): s
        case .number(let n): n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(n)
        default: ""
        }
    }
    var items: [JSONValue] { if case .list(let l) = self { l } else { [] } }
    var fields: [String: JSONValue] { if case .map(let m) = self { m } else { [:] } }
    /// Canvas takes answer ids as whole numbers.
    static func id(_ text: String) -> JSONValue { Int(text).map { .number(Double($0)) } ?? .string(text) }
}

extension API {
    static func quizSessions(_ course: Int, _ quiz: Int) -> Endpoint<QuizSessions> { .one("/api/v1/courses/\(course)/quizzes/\(quiz)/submissions") }
}

// MARK: The quiz, before and after

struct QuizDoc: View {
    @Environment(Library.self) private var library
    var item: Item
    @State private var taking: QuizSession?
    @State private var onCanvas = false
    @State private var code = ""
    @State private var asking = false
    @State private var starting = false
    @State private var width: CGFloat = 700
    @Environment(Opener.self) private var opener
    @State private var result = ""
    /// Canvas has marked answers but couldn't hand them over.
    @State private var unread = false
    @State private var peeking = false
    private var course: Int { item.course ?? 0 }
    private var path: String { "/api/v1/courses/\(course)/quizzes/\(item.number)" }

    var body: some View {
        if let taking {
            Loaded(library.query(API.quiz(course, item.number))) { q in
                QuizTaker(quiz: q, course: course, session: taking, code: code, item: item) { Task { self.taking = nil; await reload() } }
            }
        } else if onCanvas {
            VStack(spacing: 0) {
            PageNote("This quiz runs on Canvas’s own page.") { Button("Back to its details") { onCanvas = false }.buttonStyle(QuietButton(height: 28)) }
            WebDoc(item: .web("\(origin(library.domain))/\(item.context)/quizzes/\(item.ref)", item.title))
            }
        } else {
            Loaded(library.query(API.quiz(course, item.number))) { q in front(q) }.task { if let run = QuizRuns.shared.open.first(where: { $0.item == item }) { taking = run.session }; await reload() }
        }
    }

    private func reload() async {
        let sessions = library.query(API.quizSessions(course, item.number))
        await sessions.refresh()
        // Time that ran out while Easel was closed. Canvas's own page submits what was saved as soon as you look, so this does too.
        if let s = sessions.value?.quizSubmissions.first(where: { $0.running }), let end = s.endAt, end < .now, QuizRuns.shared.open.first(where: { $0.session.id == s.id }) == nil {
            _ = try? await CanvasClient.shared.send("POST", "/api/v1/courses/\(course)/quizzes/\(item.ref)/submissions/\(s.id)/complete", json: .map(["attempt": .number(Double(s.attempt ?? 1)), "validation_token": .string(s.validationToken ?? "")]))
            await sessions.refresh()
        }
        let quiz = library.query(API.quiz(course, item.number)); await quiz.load()
        // Some quizzes show their answers once. Asking for them is what uses that up, so it waits to be told.
        guard let q = quiz.value, q.oneTimeResults != true, q.hideResults != "always" else { return }
        await show()
    }
    private func show() async {
        let sessions = library.query(API.quizSessions(course, item.number))
        result = ""; unread = false
        guard sessions.value?.quizSubmissions.contains(where: { !$0.running }) == true else { return }
        do { result = Self.clean(String(decoding: try await CanvasClient.shared.data("/courses/\(course)/quizzes/\(item.ref)/submission_html"), as: UTF8.self)) } catch { unread = !(error is CancellationError) }
    }
    /// The marked quiz, without the controls that only work on Canvas's own page.
    private static func clean(_ html: String) -> String {
        html.replacingOccurrences(of: #"<(script|style|form)\b.*?</\1>"#, with: "", options: [.regularExpression, .caseInsensitive])
    }

    private func front(_ q: Quiz) -> some View {
        let all = (library.query(API.quizSessions(course, item.number)).value?.quizSubmissions ?? []).sorted { ($0.attempt ?? 0) > ($1.attempt ?? 0) }
        let open = all.first { $0.running }, done = all.filter { !$0.running }
        let limit = q.allowedAttempts ?? 1, left = limit < 0 ? Int.max : done.first?.attemptsLeft ?? limit - done.count
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageTitle(q.title ?? item.title, library.name(item.context))
                FactGrid(facts: facts(q, limit, done.count, open != nil), narrow: width < 560)
                if let lost = QuizRuns.shared.lost[q.id] { VStack(alignment: .leading, spacing: 10) { Text(lost).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true); Button("Copy this for your instructor") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString("\(q.title ?? item.title): \(lost)", forType: .string); library.say("Copied") }.buttonStyle(QuietButton(height: 28)) }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Color.late.opacity(0.1), in: .rect(cornerRadius: 10)) }
                if let d = q.description, !d.plain.isEmpty { HTMLView(html: d, source: item, fits: true) }
                if q.lockedForUser == true, open == nil { Text(q.lockExplanation?.plain ?? "This quiz is locked.").foregroundStyle(Color.ink) }
                else if q.requireLockdownBrowser == true { Text("This quiz has to be taken in LockDown Browser.").foregroundStyle(Color.ink) }
                else if open != nil || left > 0 {
                    if q.hasAccessCode == true { Field(prompt: "Access code", text: $code, icon: "lock").frame(maxWidth: 260) }
                    HStack(spacing: 10) {
                        Button(open != nil ? "Resume quiz" : done.isEmpty ? "Start quiz" : "Take again") {
                            if open != nil, q.oneQuestionAtATime == true { onCanvas = true }
                            else if let open { taking = open } else { asking = true }
                        }.buttonStyle(InkButton()).disabled(starting || (q.hasAccessCode == true && code.isEmpty))
                        if starting { ProgressView().controlSize(.small) }
                    }
                    .confirmationDialog("Start \(q.title ?? "this quiz")?", isPresented: $asking) { Button(q.oneQuestionAtATime == true ? "Go to the quiz" : "Start") { if q.oneQuestionAtATime == true { onCanvas = true } else { start() } }.keyboardShortcut(.defaultAction) } message: {
                        Text(before(q, limit, left))
                    }
                }
                if !done.isEmpty {
                    Tray("Attempts") {
                        Rows(done.map(Try.init)) { t in
                            let s = t.session
                            HStack {
                                Text("Attempt \(s.attempt ?? 1)").foregroundStyle(Color.ink)
                                Text([s.finishedAt?.dueShort, s.timeSpent.map { count(max(1, $0 / 60), "minute") }].compactMap { $0 }.joined(separator: ", ")).font(.geist(13))
                                Spacer()
                                Text(s.workflowState == "pending_review" ? "Being graded" : s.score.map { "\($0.points) / \((s.quizPointsPossible ?? q.pointsPossible ?? 0).points)" } ?? "Hidden").foregroundStyle(Color.ink)
                            }.padding(.horizontal, 12).frame(height: 40)
                        }
                    }
                }
                if !result.plain.isEmpty { HTMLView(html: result, source: item, fits: true) }
                else if unread { Button("See your answers on Canvas") { opener.open(.web("\(origin(library.domain))/courses/\(course)/quizzes/\(item.ref)", q.title ?? item.title), from: item) }.buttonStyle(QuietButton()) }
                else if q.oneTimeResults == true, !done.isEmpty, done.first?.workflowState != "pending_review" {
                    Button("See results") { peeking = true }.buttonStyle(QuietButton())
                        .confirmationDialog("See your answers now?", isPresented: $peeking) { Button("Show them now") { Task { await show(); if result.plain.isEmpty { library.problem = "Canvas has already shown these once, or isn’t showing them." } } } } message: { Text("Your instructor lets you see them once. After you close this page, they’re gone.") }
                }
            }.padding(.horizontal, width < 560 ? 24 : 32).padding(.top, 28).padding(.bottom, 60).frame(maxWidth: 744, alignment: .leading).frame(maxWidth: .infinity)
        }.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
    private func facts(_ q: Quiz, _ limit: Int, _ used: Int, _ running: Bool) -> [Fact] {
        var out = [Fact(name: "Due", value: q.dueAt?.dueShort ?? "No due date", note: q.dueAt?.left ?? "")]
        if let open = q.unlockAt, open > .now { out.append(Fact(name: "Opens", value: open.dueShort, note: open.left)) }
        if let lock = q.lockAt { out.append(Fact(name: lock < .now ? "Closed" : "Available until", value: lock.dueShort, note: lock < .now ? "" : lock.left)) }
        if let p = q.pointsPossible { out.append(Fact(name: "Points", value: p.points, note: ["practice_quiz": "Practice, not graded", "survey": "Survey, not graded", "graded_survey": "Survey, full points for answering"][q.quizType ?? ""] ?? "")) }
        if let n = q.questionCount { out.append(Fact(name: "Questions", value: String(n), note: q.oneQuestionAtATime == true ? "One at a time" + (q.cantGoBack == true ? ", and you can’t go back" : "") : "")) }
        out.append(Fact(name: "Time limit", value: q.timeLimit.map { count($0, "minute") } ?? "None"))
        out.append(Fact(name: "Attempts", value: limit < 0 ? "Unlimited" : "\(used + (running ? 1 : 0)) of \(limit) used", note: running ? "One in progress" : limit == 1 ? "" : ["keep_highest": "Highest score counts", "keep_latest": "Latest score counts", "keep_average": "Average of your scores counts"][q.scoringPolicy ?? ""] ?? ""))
        return out
    }
    /// Everything worth knowing before the clock starts.
    private func before(_ q: Quiz, _ limit: Int, _ left: Int) -> String {
        var out: [String] = []
        let closes = q.lockAt.map { Int($0.timeIntervalSinceNow / 60) }
        if let t = q.timeLimit { if let c = closes, c < t { out.append("It closes in \(count(max(c, 1), "minute")), so you’ll have that long, not \(t).") } else { out.append("You have \(count(t, "minute")) once it starts.") } }
        else if let c = closes, c < 180 { out.append("It closes in \(count(max(c, 1), "minute")).") }
        if limit > 0 { out.append(limit == 1 ? "You get one attempt." : left == 1 ? "This is your last attempt." : "This is attempt \(limit - left + 1) of \(limit).") }
        if q.oneQuestionAtATime == true { out.append("Questions come one at a time" + (q.cantGoBack == true ? ", and you can’t go back" : "") + ". It opens in Canvas’s own page.") }
        return out.joined(separator: "\n")
    }

    private func start() {
        starting = true
        Task {
            await library.change {
                let data = try await CanvasClient.shared.send("POST", path + "/submissions", code.isEmpty ? [] : [("access_code", code)])
                taking = try Wire.decoder.decode(QuizSessions.self, from: data).quizSubmissions.first
            }
            // If the answer got lost on the way back, the attempt may be running all the same.
            if taking == nil { await reload(); taking = library.query(API.quizSessions(course, item.number)).value?.quizSubmissions.first { $0.running } }
            starting = false
        }
    }
}

// MARK: Taking it

/// Saves every answer to Canvas as it is given, the way the web page does.
@MainActor @Observable
final class QuizRun {
    let session: QuizSession, code: String
    private(set) var questions: [QuizQuestion]?
    private(set) var answers: [Int: JSONValue] = [:]
    /// The names of each question's blanks. Canvas only gives them out with the answers, so they are kept from the first reading.
    private(set) var blanks: [Int: [String]] = [:]
    private(set) var flags: Set<Int> = []
    private(set) var unsaved: Set<Int> = []
    private(set) var failure: String?
    /// The last save never got through, as opposed to Canvas turning it down.
    @ObservationIgnored private var cut = false
    var end: Date?
    @ObservationIgnored private var saver: Task<Void, Never>?
    private var base: String { "/api/v1/quiz_submissions/\(session.id)/questions" }
    let quiz: Quiz, item: Item
    private(set) var over = false
    private var path: String { "/api/v1/\(item.context)/quizzes/\(quiz.id)" }
    init(_ session: QuizSession, code: String, quiz: Quiz, item: Item) {
        self.session = session; self.code = code; self.quiz = quiz; self.item = item; end = session.endAt
        // The clock runs whether or not the quiz is on screen, and so does this.
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !self.over else { return }
                if let end = self.end, end.timeIntervalSinceNow < 2, quiz.timerAutosubmitDisabled != true { if await self.finish() { return }; // Canvas still takes answers for five minutes after the end.
                    if end.timeIntervalSinceNow < -300 { self.leave(); self.over = true; return }; try? await Task.sleep(for: .seconds(3)) }
                else if self.failure != nil, !self.unsaved.isEmpty, Int(Date.now.timeIntervalSince1970) % 8 == 0 { await self.save() }
            }
        }
    }
    /// Time ran out with no way to reach Canvas: say exactly what it has and what it doesn't.
    private func leave() {
        let real = (questions ?? []).filter { $0.questionType != "text_only_question" }, gone = real.enumerated().filter { unsaved.contains($0.element.id) }.map { String($0.offset + 1) }
        QuizRuns.shared.lost[quiz.id] = "Time ran out at \((end ?? .now).time) while Easel couldn’t reach Canvas. " + (gone.isEmpty ? "Every answer had been saved, and Canvas submits them by itself." : "Canvas has \(real.filter { answered($0) && !unsaved.contains($0.id) }.count) of \(real.count) answers. \(gone.count == 1 ? "Question" : "Questions") \(gone.formatted()) didn’t reach it.")
    }
    @ObservationIgnored private var clock: Task<Void, Never>?
    deinit { clock?.cancel() }

    /// One per attempt, so the same quiz in two windows is one set of answers.
    static func of(_ s: QuizSession, code: String, quiz: Quiz, item: Item) -> QuizRun {
        let key = "\(s.id)/\(s.attempt ?? 1)", all = QuizRuns.shared
        if let run = all.known[key] ?? all.waiting[key], run.code == code || code.isEmpty { return run }
        let made = QuizRun(s, code: code, quiz: quiz, item: item)
        // Views ask for this while they are being made, which is no time to change what others watch.
        DispatchQueue.main.async { all.known[key] = made }
        all.waiting[key] = made
        return made
    }

    func load() async {
        do {
            let found = try Wire.decoder.decode(QuizQuestions.self, from: await CanvasClient.shared.data(base)).quizSubmissionQuestions
            for q in found { if let a = q.answer { answers[q.id] = a; if !a.fields.isEmpty { blanks[q.id] = a.fields.keys.sorted() } }; if q.flagged == true { flags.insert(q.id) } }
            questions = found; failure = nil
        } catch { failure = CanvasError(error).localizedDescription }
    }
    func set(_ id: Int, _ value: JSONValue) {
        guard answers[id] != value else { return }
        answers[id] = value; unsaved.insert(id)
        saver?.cancel()
        saver = Task { try? await Task.sleep(for: .milliseconds(700)); if !Task.isCancelled { _ = await save() } }
    }
    private var proof: [String: JSONValue] { ["attempt": .number(Double(session.attempt ?? 1)), "validation_token": .string(session.validationToken ?? "")].merging(code.isEmpty ? [:] : ["access_code": .string(code)]) { a, _ in a } }

    @discardableResult func save() async -> Bool {
        let going = unsaved, sent = answers
        guard !going.isEmpty else { return true }
        do {
            var body = proof
            body["quiz_questions"] = .list(going.sorted().map { .map(["id": .number(Double($0)), "answer": sent[$0] ?? .none]) })
            try await CanvasClient.shared.send("POST", base, json: JSONValue.map(body))
            // Anything changed while this was on its way still needs sending.
            unsaved.subtract(going.filter { answers[$0] == sent[$0] }); failure = nil; cut = false
            return unsaved.isEmpty ? true : await save()
        } catch { failure = CanvasError(error).localizedDescription; cut = CanvasError(error) == .offline; return false }
    }
    func flag(_ id: Int) async {
        let on = !flags.contains(id)
        if on { flags.insert(id) } else { flags.remove(id) }
        do { try await CanvasClient.shared.send("PUT", "\(base)/\(id)/\(on ? "flag" : "unflag")", json: JSONValue.map(proof)) } catch { if on { flags.remove(id) } else { flags.insert(id) }; failure = CanvasError(error).localizedDescription }
    }
    func finish() async -> Bool {
        if over { return true }
        saver?.cancel()
        // At the end of the time, whatever Canvas already has is better submitted than not.
        let saved = await save()
        // But with the connection only just back, the answers go first.
        guard saved || !cut && (end ?? .distantFuture).timeIntervalSinceNow < 2 else { return false }
        do { try await CanvasClient.shared.send("POST", "\(path)/submissions/\(session.id)/complete", json: JSONValue.map(proof)); if !unsaved.isEmpty { leave() }; over = true; failure = nil; return true }
        catch {
            // Canvas closed the attempt itself while Easel was away. Nothing more can go in, so say what did.
            if case .server(400, _) = CanvasError(error), let end, end < .now { leave(); over = true; failure = nil; return true }
            failure = CanvasError(error).localizedDescription; return false
        }
    }
    func answered(_ q: QuizQuestion) -> Bool {
        switch answers[q.id] {
        case nil, JSONValue.none?: false
        case .string(let s)?: !s.plain.isEmpty
        case .list(let l)?: l.contains { $0.fields.isEmpty || !($0.fields["match_id"]?.text ?? "").isEmpty }
        case .map(let m)?: !m.isEmpty && m.values.allSatisfy { !$0.text.isEmpty } && (blanks[q.id] ?? []).allSatisfy { m[$0] != nil }
        default: true
        }
    }
}

/// Every quiz being taken, so any window can show the time and bring it back.
@MainActor @Observable final class QuizRuns {
    static let shared = QuizRuns()
    fileprivate(set) var known: [String: QuizRun] = [:]
    @ObservationIgnored fileprivate var waiting: [String: QuizRun] = [:]
    /// What didn't reach Canvas before the time ran out, by quiz.
    fileprivate(set) var lost: [Int: String] = [:]
    /// Every quiz not submitted yet, timed or not.
    var open: [QuizRun] { known.values.filter { !$0.over } }
    var running: [QuizRun] { known.values.filter { !$0.over && ($0.end ?? .distantPast) > .now }.sorted { $0.end! < $1.end! } }
}

/// The time left, in the top bar of every window but the one showing the quiz.
struct QuizClock: View {
    @Environment(Opener.self) private var opener
    var body: some View {
        if let run = QuizRuns.shared.running.first, let end = run.end, opener.doing != run.item, opener.route != .item(run.item) {
            Button { opener.open(run.item, apart: false) } label: {
                HStack(spacing: 7) {
                    Icon("quiz", size: 16).foregroundStyle(Color.ink)
                    TimelineView(.periodic(from: .now, by: 1)) { t in
                        let left = max(0, Int(end.timeIntervalSince(t.date)))
                        Text(Duration.seconds(left).formatted(.time(pattern: left >= 3600 ? .hourMinuteSecond : .minuteSecond))).font(.geist(14, .medium)).monospacedDigit().foregroundStyle(left < 120 ? Color.late : Color.ink)
                    }
                }.padding(.horizontal, 9).frame(height: 30).rowHover(true)
            }.buttonStyle(.plain).help("Go to \(run.quiz.title ?? "the quiz")").accessibilityLabel("Quiz running, go to it")
        }
    }
}

struct QuizTaker: View {
    @Environment(Library.self) private var library
    var quiz: Quiz, course: Int
    var done: () -> Void
    @State private var run: QuizRun
    @State private var asking = false
    @State private var sending = false
    init(quiz: Quiz, course: Int, session: QuizSession, code: String, item: Item, done: @escaping () -> Void) { self.quiz = quiz; self.course = course; self.done = done; _run = State(initialValue: QuizRun.of(session, code: code, quiz: quiz, item: item)) }

    var body: some View {
        let real = (run.questions ?? []).filter { $0.questionType != "text_only_question" }, open = real.filter { !run.answered($0) }.count
        VStack(spacing: 0) {
            if let questions = run.questions {
                ScrollViewReader { reader in
                    HStack(spacing: 10) {
                        Text("\(real.count - open) of \(real.count) answered").font(.geist(13))
                        Text(run.unsaved.isEmpty ? "Saved" : run.failure != nil ? "Not saved" : "Saving").font(.geist(13)).foregroundStyle(run.failure != nil && !run.unsaved.isEmpty ? Color.late : Color.second)
                        Spacer()
                        if let end = run.end {
                            TimelineView(.periodic(from: .now, by: 1)) { t in
                                let left = max(0, Int(end.timeIntervalSince(t.date)))
                                Text(Duration.seconds(left).formatted(.time(pattern: left >= 3600 ? .hourMinuteSecond : .minuteSecond))).font(.geist(14, .medium)).monospacedDigit().foregroundStyle(left < 120 ? Color.late : Color.ink).accessibilityLabel("Time left")
                            }
                        }
                        Button("Submit quiz") { asking = true }.buttonStyle(InkButton()).disabled(sending)
                    }.padding(.horizontal, 16).frame(height: 48).hairline(.bottom)
                    if let f = run.failure {
                        HStack(spacing: 12) {
                            TimelineView(.periodic(from: .now, by: 1)) { t in
                                let clock = run.end.map { $0 > t.date ? " The clock is still running." : " Time is up. Canvas still takes answers until \($0.addingTimeInterval(300).time), so keep Easel open." } ?? ""
                                Text(run.unsaved.isEmpty ? (run.end.map { $0 <= t.date } == true ? "\(f) Every answer is saved, and Canvas submits them by itself." : f) : "\(f) \(count(run.unsaved.count, "answer")) \(run.unsaved.count == 1 ? "is" : "are") only on this Mac.\(clock)").foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Button("Try again") { Task { await run.save() } }.buttonStyle(QuietButton(height: 28))
                        }.padding(.horizontal, 16).padding(.vertical, 8).background(Color.late.opacity(0.12)).hairline(.bottom)
                    }
                    ScrollView(.horizontal) {
                        HStack(spacing: 4) {
                            ForEach(Array(real.enumerated()), id: \.1.id) { i, q in
                                Button { withAnimation(.snappy(duration: 0.25)) { reader.scrollTo(q.id, anchor: .top) } } label: {
                                    Text("\(i + 1)").font(.geist(13, .medium)).foregroundStyle(run.answered(q) ? Color.shell : Color.ink).frame(minWidth: 26, minHeight: 26)
                                        .background(run.answered(q) ? Color.ink : Color.card, in: .rect(cornerRadius: 7)).overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(run.flags.contains(q.id) ? Color.soon : Color.ring, lineWidth: run.flags.contains(q.id) ? 2 : 1) }
                                }.buttonStyle(.plain).accessibilityLabel("Question \(i + 1), \(run.answered(q) ? "answered" : "not answered")\(run.flags.contains(q.id) ? ", flagged" : "")")
                            }
                        }.padding(.horizontal, 16).padding(.vertical, 9)
                    }.scrollIndicators(.never).fixedSize(horizontal: false, vertical: true).hairline(.bottom)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 28) {
                            ForEach(questions) { q in QuestionView(question: q, number: real.firstIndex { $0.id == q.id }.map { $0 + 1 }, run: run, quiz: quiz, course: course).id(q.id) }
                        }.padding(24).frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity)
                    }
                }
            } else if let f = run.failure { Empty("quiz", f) { Task { await run.load() } } } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task { if run.questions == nil { await run.load() } }
        .onChange(of: run.over, initial: true) { if run.over { done() } }
        .onDisappear { Task { await run.save() } }
        .confirmationDialog("Submit \(quiz.title ?? "this quiz")?", isPresented: $asking) { Button("Submit") { submit() } } message: { Text(open > 0 ? "\(count(open, "question")) still \(open == 1 ? "has" : "have") no answer." : "Every question has an answer.") }
    }
    private func submit() {
        guard !sending else { return }
        sending = true
        Task { _ = await run.finish(); sending = false }
    }
}

private struct QuestionView: View {
    @Environment(Library.self) private var library
    var question: QuizQuestion, number: Int?, run: QuizRun, quiz: Quiz, course: Int
    @State private var essay = NSAttributedString()
    @State private var loaded = NSAttributedString()
    @State private var ready = false
    @State private var fileName = ""
    private var value: JSONValue { run.answers[question.id] ?? .none }
    private var type: String { question.questionType ?? "" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let number {
                HStack {
                    Text("Question \(number)").font(.geist(15, .medium)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
                    Spacer()
                    IconButton("flag", run.flags.contains(question.id) ? "Remove flag" : "Flag to come back to", size: 28, on: run.flags.contains(question.id)) { Task { await run.flag(question.id) } }
                }
            }
            let (html, blanks) = Self.blanks(question.questionText ?? "", (run.blanks[question.id] ?? value.fields.keys.sorted()) + Set((question.answers ?? []).compactMap(\.blankId)).sorted())
            HTMLView(html: html, fits: true)
            switch type {
            case "multiple_choice_question", "true_false_question":
                options { a in value.text == a.key } pick: { a in run.set(question.id, .id(a.key)) }
            case "multiple_answers_question":
                let on = Set(value.items.map(\.text))
                options(many: true) { a in on.contains(a.key) } pick: { a in run.set(question.id, .list(on.symmetricDifference([a.key]).sorted().map(JSONValue.id))) }
            case "multiple_dropdowns_question":
                ForEach(Array(blanks.enumerated()), id: \.1) { i, blank in
                    HStack { Text("\(i + 1)").frame(width: 20); Choice(label: "Blank \(i + 1)", value: map(blank), options: (map(blank).wrappedValue.isEmpty ? [("", "Choose")] : []) + (question.answers ?? []).filter { $0.blankId == blank }.map { ($0.key, $0.text ?? "") }).fixedSize() }
                }
            case "fill_in_multiple_blanks_question":
                ForEach(Array(blanks.enumerated()), id: \.1) { i, blank in HStack { Text("\(i + 1)").frame(width: 20); Field(prompt: "Answer", text: map(blank)).frame(maxWidth: 320) } }
            case "matching_question":
                ForEach(question.answers ?? [], id: \.self) { a in
                    HStack { Text(a.text ?? a.html?.plain ?? "").foregroundStyle(Color.ink).frame(maxWidth: .infinity, alignment: .leading); Choice(label: "Match for \(a.text ?? a.html?.plain ?? "")", value: pair(a.key), options: (pair(a.key).wrappedValue.isEmpty ? [("", "Choose")] : []) + (question.matches ?? []).map { (String($0.matchId), $0.text ?? "") }).fixedSize() }
                }
            case "essay_question":
                RichEditor(text: $essay).frame(minHeight: 220).cardSurface(10)
                    .onAppear { if !ready { let d = Data("<meta charset='utf-8'>\(value.text)".utf8); if !value.text.isEmpty, let t = NSAttributedString(html: d, documentAttributes: nil) { essay = t.inBody }; loaded = essay; ready = true } }
                    .onChange(of: essay) { if ready, !essay.isEqual(to: loaded) { run.set(question.id, .string(essay.length == 0 ? "" : essay.canvasHTML)) } }
            case "file_upload_question":
                HStack { Button(value.text.isEmpty ? "Choose a file" : "Replace file") { pick(many: false) { upload($0) } }.buttonStyle(QuietButton()); Text(fileName.isEmpty && !value.text.isEmpty ? "File added" : fileName) }
            case "text_only_question": EmptyView()
            default: // short answer, numerical, formula
                Field(prompt: type == "short_answer_question" ? "Answer" : "Number", text: .init(get: { value.text }, set: { run.set(question.id, .string($0)) })).frame(maxWidth: 320)
                // Canvas keeps numbers only: anything else, or nothing, is stored as 0.
                if type != "short_answer_question", run.answers[question.id] != nil, value != .none, Double(value.text.replacingOccurrences(of: ",", with: "")) == nil { Text(value.text.isEmpty ? "Canvas can’t take a number back. Left empty, this counts as 0." : "Canvas will read this as 0. Write it as a plain number.").font(.geist(13)).foregroundStyle(Color.late) }
            }
        }
    }

    private func options(many: Bool = false, on: @escaping (QuizQuestion.Answer) -> Bool, pick: @escaping (QuizQuestion.Answer) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(question.answers ?? [], id: \.self) { a in
                Button { pick(a) } label: {
                    HStack(spacing: 11) {
                        Image(systemName: on(a) ? (many ? "checkmark.square.fill" : "largecircle.fill.circle") : (many ? "square" : "circle")).font(.system(size: 16)).foregroundStyle(on(a) ? Color.focus : Color.second)
                        if let h = a.html, !h.isEmpty { HTMLView(html: h, fits: true).allowsHitTesting(false) } else { Text(a.text ?? "").foregroundStyle(Color.ink).multilineTextAlignment(.leading) }
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 10).padding(.vertical, 9).rowHover(on(a))
                }.buttonStyle(.plain).accessibilityAddTraits(on(a) ? .isSelected : [])
            }
        }
    }
    private func map(_ blank: String) -> Binding<String> {
        .init(get: { value.fields[blank]?.text ?? "" }, set: { new in var m = value.fields; m[blank] = type == "multiple_dropdowns_question" ? .id(new) : .string(new)
            // A blank left out keeps its old answer on Canvas, so an emptied one is sent as empty.
            run.set(question.id, .map(m.filter { $0.value != .none })) })
    }
    private func pair(_ answer: String) -> Binding<String> {
        .init(get: { value.items.first { $0.fields["answer_id"]?.text == answer }?.fields["match_id"]?.text ?? "" }, set: { new in
            var l = value.items.filter { $0.fields["answer_id"]?.text != answer && $0.fields["match_id"]?.text.isEmpty == false }
            if !new.isEmpty { l.append(.map(["answer_id": .id(answer), "match_id": .id(new)])) }
            run.set(question.id, .list(l))
        })
    }
    private func upload(_ urls: [URL]) {
        guard let u = urls.first else { return }
        Task { await library.change { let id = try await CanvasClient.shared.upload(u, to: "/api/v1/courses/\(course)/quizzes/\(quiz.id)/submissions/self/files"); fileName = u.lastPathComponent; run.set(question.id, .string(String(id))) } }
    }

    /// Canvas puts live inputs inside the question. Each becomes a number, answered below in the same order.
    static func blanks(_ html: String, _ names: [String]) -> (String, [String]) {
        let known = names.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        var out = html, order: [String] = []
        let coded = Dictionary(known.map { (Insecure.MD5.hash(data: Data("dropdown,\($0),instructure-key".utf8)).map { String(format: "%02x", $0) }.joined(), $0) }) { a, _ in a }
        while let r = out.range(of: #"(?s)<select\b.*?</select>|<input\b[^>]*>|\[[A-Za-z0-9_\-.]+\]"#, options: [.regularExpression, .caseInsensitive], range: (out.range(of: "\u{2063}", options: .backwards)?.upperBound ?? out.startIndex)..<out.endIndex) {
            let tag = String(out[r]), name = coded.first { tag.contains($0.key) }?.value ?? (tag.hasPrefix("[") ? known.first { tag == "[\($0)]" } : nil)
            if let name, !order.contains(name) { order.append(name) }
            out.replaceSubrange(r, with: name.map { "<b class=\"blank\">\(order.firstIndex(of: $0)! + 1)</b>\u{2063}" } ?? (tag.hasPrefix("[") ? tag + "\u{2063}" : "\u{2063}"))
        }
        return (out, order + known.filter { !order.contains($0) })
    }
}

extension NSAttributedString {
    /// Easel's type, with bold, italics, lists and links as they were.
    var inBody: NSAttributedString {
        let out = NSMutableAttributedString(attributedString: self), all = NSRange(location: 0, length: length), fonts = NSFontManager.shared
        out.enumerateAttribute(.font, in: all) { v, r, _ in
            let traits = (v as? NSFont).map(fonts.traits) ?? []
            var f = RichText.body
            if traits.contains(.boldFontMask) { f = fonts.convert(f, toHaveTrait: .boldFontMask) }
            if traits.contains(.italicFontMask) { f = fonts.convert(f, toHaveTrait: .italicFontMask) }
            out.addAttribute(.font, value: f, range: r)
        }
        out.addAttribute(.foregroundColor, value: NSColor.labelColor, range: all)
        return out
    }
}
