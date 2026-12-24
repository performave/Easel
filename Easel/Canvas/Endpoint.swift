import Foundation
import Observation
import CryptoKit

/// Something Canvas can be asked for, and how to read the answer.
struct Endpoint<T> {
    var path: String
    var isList: Bool
    var read: (Data) throws -> T
}
extension Endpoint where T: Decodable {
    static func one(_ path: String) -> Endpoint { .init(path: path, isList: false) { try Wire.decoder.decode(T.self, from: $0) } }
}
extension Endpoint {
    static func list<E: Decodable>(_ path: String) -> Endpoint where T == [E] {
        .init(path: path + (path.contains("?") ? "&" : "?") + "per_page=100", isList: true) { try Wire.list($0) }
    }
}

/// One answer, shared by every view that shows it. Appears at once from disk, then refreshes.
@MainActor protocol Refreshable: AnyObject { var used: Date? { get }; func refresh() async }

/// Whether what is on screen is up to date.
@MainActor @Observable final class Freshness {
    static let shared = Freshness()
    private(set) var failing = false
    private(set) var last: Date?
    func worked() { last = .now; if failing { failing = false } }
    func failed() { if !failing { failing = true } }
}

@MainActor @Observable
final class Query<T>: Refreshable {
    let endpoint: Endpoint<T>
    private(set) var value: T?
    private(set) var error: CanvasError?
    private(set) var loading = false
    @ObservationIgnored private var fetched: Date?
    @ObservationIgnored private(set) var used: Date?
    @ObservationIgnored private var task: Task<Void, Never>?

    init(_ endpoint: Endpoint<T>) {
        self.endpoint = endpoint
        if let data = DiskCache.read(endpoint.path) { value = try? endpoint.read(data) }
    }

    func load(maxAge: TimeInterval = 180) async {
        used = .now
        if let fetched, Date.now.timeIntervalSince(fetched) < maxAge, error == nil { return }
        await refresh()
    }

    func refresh() async {
        if let task { return await task.value }
        let work = Task {
            loading = true
            do {
                let data = try await (endpoint.isList ? CanvasClient.shared.list(endpoint.path) : CanvasClient.shared.data(endpoint.path))
                value = try endpoint.read(data)
                error = nil
                fetched = .now
                Freshness.shared.worked()
                DiskCache.write(endpoint.path, data)
            } catch is CancellationError {
            } catch {
                self.error = CanvasError(error)
                switch self.error { case .offline, .server(500..., _), .unreadable: Freshness.shared.failed(); default: Freshness.shared.worked() }
                if self.error == .refused || self.error == .missing { value = nil; fetched = .now }
            }
            loading = false
            task = nil
        }
        task = work
        await work.value
    }

    /// Show a change right away; the next refresh confirms it.
    func patch(_ change: (inout T) -> Void) { if var v = value { change(&v); value = v } }
}

enum DiskCache {
    static var folder: URL { URL.cachesDirectory.appending(path: Demo.folder) }
    private static func place(_ path: String) -> URL {
        folder.appending(path: "api").appending(path: SHA256.hash(data: Data(path.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined())
    }
    static func read(_ path: String) -> Data? { try? Data(contentsOf: place(path)) }
    static func write(_ path: String, _ data: Data) {
        let to = place(path)
        try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: to, options: .atomic)
    }
    static func clear() { try? FileManager.default.removeItem(at: folder) }
}

// Everything Easel reads. `context` is "courses/12", "groups/3" or "users/self".
enum API {
    static let me = Endpoint<User>.one("/api/v1/users/self")
    static let profile = Endpoint<User>.one("/api/v1/users/self/profile")
    static let courses = Endpoint<[Course]>.list("/api/v1/courses?enrollment_state=active&include[]=term&include[]=total_scores&include[]=current_grading_period_scores&include[]=favorites&include[]=teachers&include[]=concluded&include[]=course_image")
    static let pastCourses = Endpoint<[Course]>.list("/api/v1/courses?enrollment_state=completed&include[]=term&include[]=total_scores&include[]=favorites&include[]=teachers")
    static let colors = Endpoint<Colors>.one("/api/v1/users/self/colors")
    static let groups = Endpoint<[StudentGroup]>.list("/api/v1/users/self/groups")
    static let notices = Endpoint<[Notice]>.list("/api/v1/accounts/self/users/self/account_notifications")
    static let unread = Endpoint<Unread>.one("/api/v1/conversations/unread_count")
    static let missing = Endpoint<[Assignment]>.list("/api/v1/users/self/missing_submissions?include[]=planner_overrides&filter[]=submittable")
    static let help = Endpoint<[HelpLink]>.one("/help_links")

    static func planner(from: Date, to: Date) -> Endpoint<[PlannerItem]> { .list("/api/v1/planner/items?start_date=\(from.day)&end_date=\(to.day)") }
    static func course(_ id: Int) -> Endpoint<Course> { .one("/api/v1/courses/\(id)?include[]=term&include[]=syllabus_body&include[]=total_scores&include[]=current_grading_period_scores&include[]=teachers&include[]=grading_periods&include[]=concluded&include[]=public_description&include[]=grading_scheme") }
    static func tabs(_ context: String) -> Endpoint<[CourseTab]> { .list("/api/v1/\(context)/tabs?include[]=external") }
    static func can(_ context: String) -> Endpoint<Rights> { .one("/api/v1/\(context)/permissions?permissions[]=create_discussion_topic") }
    static func modules(_ course: Int) -> Endpoint<[Module]> { .list("/api/v1/courses/\(course)/modules?include[]=items&include[]=content_details") }
    static func moduleItems(_ course: Int, _ module: Int) -> Endpoint<[ModuleItem]> { .list("/api/v1/courses/\(course)/modules/\(module)/items?include[]=content_details") }
    static func assignmentGroups(_ course: Int, period: Int? = nil) -> Endpoint<[AssignmentGroup]> {
        .list("/api/v1/courses/\(course)/assignment_groups?include[]=assignments&include[]=submission&include[]=score_statistics&override_assignment_dates=true" + (period.map { "&grading_period_id=\($0)&scope_assignments_to_student=true" } ?? ""))
    }
    static func assignment(_ course: Int, _ id: Int) -> Endpoint<Assignment> { .one("/api/v1/courses/\(course)/assignments/\(id)?include[]=submission&include[]=score_statistics") }
    /// Everything submitted for a course, with what people said about it.
    static func work(_ course: Int) -> Endpoint<[Submission]> { .list("/api/v1/courses/\(course)/students/submissions?student_ids[]=self&include[]=submission_comments") }
    static func submission(_ course: Int, _ id: Int) -> Endpoint<Submission> { .one("/api/v1/courses/\(course)/assignments/\(id)/submissions/self?include[]=submission_comments&include[]=submission_history&include[]=rubric_assessment") }
    static func pages(_ context: String) -> Endpoint<[WikiPage]> { .list("/api/v1/\(context)/pages?sort=title") }
    /// Pages with their words, for finding what they link to.
    static func fullPages(_ context: String) -> Endpoint<[WikiPage]> { .list("/api/v1/\(context)/pages?include[]=body") }
    static func allFiles(_ context: String) -> Endpoint<[CanvasFile]> { .list("/api/v1/\(context)/files?sort=name") }
    static func page(_ context: String, _ slug: String) -> Endpoint<WikiPage> { .one("/api/v1/\(context)/pages/\(CanvasClient.escape(slug.removingPercentEncoding ?? slug))") }
    static func frontPage(_ context: String) -> Endpoint<WikiPage> { .one("/api/v1/\(context)/front_page") }
    static func file(_ id: Int) -> Endpoint<CanvasFile> { .one("/api/v1/files/\(id)") }
    static func rootFolder(_ context: String) -> Endpoint<Folder> { .one("/api/v1/\(context)/folders/root") }
    static func folders(_ id: Int) -> Endpoint<[Folder]> { .list("/api/v1/folders/\(id)/folders") }
    static func files(_ id: Int) -> Endpoint<[CanvasFile]> { .list("/api/v1/folders/\(id)/files") }
    static func topics(_ context: String, announcements: Bool) -> Endpoint<[Topic]> { .list("/api/v1/\(context)/discussion_topics?order_by=recent_activity" + (announcements ? "&only_announcements=true" : "")) }
    static func topic(_ context: String, _ id: Int) -> Endpoint<Topic> { .one("/api/v1/\(context)/discussion_topics/\(id)") }
    static func thread(_ context: String, _ id: Int) -> Endpoint<Thread> { .one("/api/v1/\(context)/discussion_topics/\(id)/view?include_new_entries=1") }
    static func people(_ context: String) -> Endpoint<[User]> { .list("/api/v1/\(context)/users?include[]=avatar_url&include[]=enrollments") }
    static func quizzes(_ course: Int) -> Endpoint<[Quiz]> { .list("/api/v1/courses/\(course)/quizzes") }
    static func quiz(_ course: Int, _ id: Int) -> Endpoint<Quiz> { .one("/api/v1/courses/\(course)/quizzes/\(id)") }
    static func courseGroups(_ course: Int) -> Endpoint<[StudentGroup]> { .list("/api/v1/courses/\(course)/groups?only_own_groups=true") }
    static func openGroups(_ course: Int) -> Endpoint<[StudentGroup]> { .list("/api/v1/courses/\(course)/groups?include[]=permissions") }
    static func conferences(_ context: String) -> Endpoint<Conferences> { .one("/api/v1/\(context)/conferences?per_page=100") }
    static func announcements(_ contexts: [String], from: Date) -> Endpoint<[Topic]> { .list("/api/v1/announcements?start_date=\(from.day)&end_date=\(Date.now.adding(days: 1).day)" + contexts.map { "&context_codes[]=\($0)" }.joined()) }
    static func calendar(_ type: String, _ contexts: [String], from: Date, to: Date) -> Endpoint<[CalendarEvent]> { .list("/api/v1/calendar_events?type=\(type)\(type == "assignment" ? "&include[]=submission" : "")&start_date=\(from.day)&end_date=\(to.day)" + contexts.map { "&context_codes[]=\($0)" }.joined()) }
    static func conversations(_ scope: String, course: Int?) -> Endpoint<[Conversation]> { .list("/api/v1/conversations?scope=\(scope)" + (course.map { "&filter[]=course_\($0)" } ?? "")) }
    static func conversation(_ id: Int) -> Endpoint<Conversation> { .one("/api/v1/conversations/\(id)?auto_mark_as_read=false") }
    static func recipients(_ search: String, in place: String?) -> Endpoint<[Recipient]> { .list("/api/v1/search/recipients?search=\(CanvasClient.escape(search))" + (place.map { "&context=" + $0.replacingOccurrences(of: "courses/", with: "course_").replacingOccurrences(of: "groups/", with: "group_") } ?? "")) }
}

extension Date {
    var day: String { formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day()) }
    func adding(days: Int) -> Date { Calendar.current.date(byAdding: .day, value: days, to: self) ?? self }
    var midnight: Date { Calendar.current.startOfDay(for: self) }
}
