import AppKit
import PDFKit

#if !DEBUG
enum Demo { static let on = false; static let folder = "Easel" }
#else
/// `Easel -demo` runs the whole app against an invented school, with no account and no network.
enum Demo {
    static let folder = on ? "EaselDemo" + (ProcessInfo.processInfo.environment["EASEL_HOME"] ?? "") : "Easel"
    static let on = ProcessInfo.processInfo.arguments.contains("-demo")
    /// `EASEL_LIVE=file.json` with an address and a session: the same tools, against a real Canvas set up for testing.
    struct Live: Decodable { var origin: String; var session: Session }
    static let live: Live? = on ? ProcessInfo.processInfo.environment["EASEL_LIVE"].flatMap { try? Data(contentsOf: URL(filePath: $0)) }.flatMap { try? JSONDecoder().decode(Live.self, from: $0) } : nil
    static let session = Session(domain: "canvas.example.edu", cookies: [Cookie(name: "canvas_session", value: "demo", domain: "canvas.example.edu", path: "/")], csrfToken: "demo")

    /// `-show inbox`, `-show work`, `-tile lead`: opens a screen directly, for looking at it.
    @MainActor static func steer(_ opener: Opener, _ library: Library) {
        guard on else { return }
        let args = ProcessInfo.processInfo.arguments
        func value(_ name: String) -> String? { args.firstIndex(of: name).flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil } }
        let lab = Workspace(context: "courses/1", assignment: 11, title: "Lab 4: Synthesis of alum report")
        Task { await DemoScript.run() }
        Task {
            try? await Task.sleep(for: .seconds(1))
            switch value("-show") {
            case "calendar": opener.go(.calendar, apart: false)
            case "inbox": opener.go(.inbox, apart: false)
            case "grades": opener.go(.grades, apart: false)
            case "courses": opener.go(.courses, apart: false)
            case "course": opener.go(.workspace(.init(context: "courses/1", assignment: nil, title: "")), apart: false)
            case "work": opener.go(.workspace(lab), apart: false)
            case "search": opener.searching = true
            default: break
            }
            for ref in value("-open")?.split(separator: ",") ?? [] {
                try? await Task.sleep(for: .milliseconds(400))
                if let p = AccountPage(rawValue: String(ref)) { opener.openWindow(.item(p.item)); continue }
                switch ref { case "draft": opener.open(.init(kind: .draft, context: "courses/1", ref: "11", title: "Draft"), apart: false)
                case "submission": opener.open(.init(kind: .submission, context: "courses/1", ref: "11", title: "Submission"), apart: false)
                case "topic": opener.open(.init(kind: .topic, context: "courses/1", ref: "61", title: "Yield questions"), apart: false)
                case "reviews": opener.open(.init(kind: .reviews, context: "courses/1", ref: "13", title: "Peer reviews"), apart: false)
                case "quiz": opener.open(.init(kind: .quiz, context: "courses/1", ref: "71", title: "Quiz 4: Limiting reagents"), apart: false)
                case "guide": opener.open(.page("report-guidelines", "Report guidelines", in: "courses/1"), apart: false)
                default: opener.open(.file(Int(ref) ?? 0, "Lab 4 handout.pdf", in: "courses/1"), apart: false) }
            }
            if let layout = value("-tile").flatMap(Tiler.Layout.init) {
                opener.openWindow(.item(.file(41, "Lab 4 handout.pdf", in: "courses/1"))); opener.openWindow(.item(.page("report-guidelines", "Report guidelines", in: "courses/1")))
                try? await Task.sleep(for: .seconds(2)); Tiler.arrange(layout)
            }
        }
    }
}

final class DemoServer: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open(); var buffer = [UInt8](repeating: 0, count: 65536)
            while stream.hasBytesAvailable { let n = stream.read(&buffer, maxLength: buffer.count); if n <= 0 { break }; body.append(buffer, count: n) }
            stream.close()
        }
        let (status, type, data) = School.shared.answer(request, body)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": type])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// The invented school. Holds changes in memory so that submitting, replying and checking off can be tried.
final class School {
    static let shared = School()
    private let lock = NSLock()
    private var handed: [Int: [String: Any]] = [:], uploads: [Int: String] = [:], replies: [[String: Any]] = [], events: [[String: Any]] = [], overrides: [Int: Bool] = [:], sent: [[String: Any]] = [], comments: [[String: Any]] = [], stars: Set<Int> = [1, 2, 3, 4]
    private var nextID = 900, notes: [[String: Any]] = [], marked = false, reviewed = false, quizState = "none", quizAnswers: [Int: Any] = [:], quizFlags: Set<Int> = []
    private(set) var log: [String] = []

    private func at(_ days: Int, _ h: Int = 23, _ m: Int = 59) -> String { Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: Date.now.adding(days: days))!.ISO8601Format() }
    private func fields(_ body: Data) -> [String: [String]] {
        var out: [String: [String]] = [:]
        for pair in String(decoding: body, as: UTF8.self).split(separator: "&") { let p = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? "" }; if p.count == 2 { out[p[0], default: []].append(p[1]) } }
        return out
    }

    func answer(_ request: URLRequest, _ body: Data) -> (Int, String, Data) {
        lock.lock(); defer { lock.unlock() }
        let url = request.url!, method = request.httpMethod ?? "GET", path = url.path(), query = url.query() ?? ""
        if method != "GET" { log.append("\(method) \(path) \(path.hasSuffix("/demo-upload") ? "\(body.count) bytes" : String(decoding: body, as: UTF8.self))"); if let to = ProcessInfo.processInfo.environment["EASEL_LOG"] { try? log.joined(separator: "\n").write(toFile: to, atomically: true, encoding: .utf8) } }
        if path.hasPrefix("/files/"), path.hasSuffix("/download") { return (200, "application/pdf", Self.pdf(Int(path.split(separator: "/")[1]) ?? 0)) }
        guard let made = method == "GET" ? get(path, query) : change(method, path, fields(body)) else { return (404, "application/json", Data(#"{"errors":[{"message":"The specified resource does not exist."}]}"#.utf8)) }
        return (200, "application/json", (try? JSONSerialization.data(withJSONObject: made)) ?? Data("[]".utf8))
    }

    private func change(_ method: String, _ path: String, _ f: [String: [String]]) -> Any? {
        func one(_ k: String) -> String { f[k]?.first ?? "" }
        nextID += 1
        if path.hasSuffix("/demo-upload") { return ["id": nextID - 1, "display_name": uploads[nextID - 1] ?? "file"] }
        if path.hasSuffix("/files") { uploads[nextID] = one("name"); return ["upload_url": "https://canvas.example.edu/demo-upload", "upload_params": ["key": "x"], "file_param": "file"] }
        let n = path.split(separator: "/").compactMap { Int($0) }
        if path.hasSuffix("/submissions"), !path.contains("/quizzes/"), let id = n.last {
            var s: [String: Any] = ["id": nextID, "assignment_id": id, "submitted_at": Date.now.ISO8601Format(), "workflow_state": "submitted", "attempt": ((handed[id]?["attempt"] as? Int) ?? 0) + 1, "submission_type": one("submission[submission_type]")]
            if let ids = f["submission[file_ids][]"] { s["attachments"] = ids.compactMap(Int.init).map { ["id": $0, "display_name": uploads[$0] ?? "file.pdf", "url": "https://canvas.example.edu/files/\($0)/download", "size": 20480] } }
            if f["submission[body]"] != nil { s["body"] = one("submission[body]") }
            if f["submission[url]"] != nil { s["url"] = one("submission[url]") }
            handed[id] = s; return s
        }
        if path.hasSuffix("/submissions/self") { comments.append(["id": nextID, "comment": one("comment[text_comment]"), "author_name": "Sam Rivera", "created_at": Date.now.ISO8601Format()]); return [:] as [String: Any] }
        if path.hasSuffix("/entries") || path.hasSuffix("/replies") { let e: [String: Any] = ["id": nextID, "user_id": 7, "created_at": Date.now.ISO8601Format(), "message": one("message"), "parent_id": path.hasSuffix("/replies") ? n.last as Any : NSNull()]; replies.append(e); return e }
        if path == "/api/graphql" { return ["data": ["createSubmissionComment": ["errors": NSNull()], "assignment": ["rubricAssociation": ["_id": "15"], "assessmentRequestsForCurrentUser": [["_id": "91", "available": true, "workflowState": reviewed ? "completed" : "assigned", "anonymizedUser": ["_id": "21", "name": "Jo Park"], "submission": ["_id": "910", "attempt": 1, "submissionType": "online_upload", "attachments": [["_id": "46", "displayName": "report.pdf"]]]], ["_id": "92", "available": false, "workflowState": "assigned", "anonymousId": "aB3xZ"]]]]] }
        if path.contains("/rubric_associations/") { reviewed = true; return [:] as [String: Any] }
        if path.contains("/quiz_submissions/"), let q = n.dropFirst().first ?? n.last {
            if path.hasSuffix("/flag") { quizFlags.insert(q) } else if path.hasSuffix("/unflag") { quizFlags.remove(q) }
            return ["quiz_submission_questions": []]
        }
        if path.contains("/quizzes/"), path.hasSuffix("/submissions") { quizState = "untaken"; return quizSession() }
        if path.contains("/quizzes/"), path.hasSuffix("/complete") { quizState = "complete"; return quizSession() }
        if path.hasSuffix("/planner_notes") {
            notes.append(["plannable_id": nextID, "plannable_type": "planner_note", "plannable_date": one("todo_date"), "plannable": ["id": nextID, "title": one("title"), "todo_date": one("todo_date")], "submissions": false])
            return ["id": nextID]
        }
        if path.hasSuffix("/done") { marked = true; return [:] as [String: Any] }
        if path.contains("/planner/overrides") { overrides[Int(one("plannable_id")) ?? n.last ?? 0] = one("marked_complete") == "true"; return ["id": Int(one("plannable_id")) ?? n.last ?? 0] }
        if path.hasSuffix("/calendar_events") { let e: [String: Any] = ["id": nextID, "title": one("calendar_event[title]"), "start_at": one("calendar_event[start_at]"), "end_at": one("calendar_event[end_at]"), "context_code": one("calendar_event[context_code]")]; events.append(e); return e }
        if path.contains("/calendar_events/"), method == "DELETE" { events.removeAll { $0["id"] as? Int == n.last }; return [:] as [String: Any] }
        if path.hasSuffix("/add_message") { sent.append(["id": nextID, "created_at": Date.now.ISO8601Format(), "body": one("body"), "author_id": 7]); return [:] as [String: Any] }
        if path.contains("/favorites/courses/"), let id = n.last { if method == "POST" { stars.insert(id) } else { stars.remove(id) }; return [:] as [String: Any] }
        return [:] as [String: Any]
    }

    private func quizSession() -> [String: Any] {
        guard quizState != "none" else { return ["quiz_submissions": []] }
        return ["quiz_submissions": [["id": 700, "attempt": 1, "validation_token": "t", "workflow_state": quizState, "started_at": Date.now.ISO8601Format(), "end_at": Date.now.addingTimeInterval(1795).ISO8601Format(), "quiz_points_possible": 20, "attempts_left": 0]
            .merging(quizState == "complete" ? ["score": 16, "kept_score": 16, "finished_at": Date.now.ISO8601Format(), "time_spent": 540] : [:]) { a, _ in a }]]
    }
    private func quizQuestions() -> [String: Any] {
        func q(_ id: Int, _ type: String, _ text: String, _ more: [String: Any] = [:]) -> [String: Any] { ["id": id, "position": id, "question_type": type + "_question", "question_text": text, "flagged": quizFlags.contains(id)].merging(more) { a, _ in a } }
        func a(_ list: [(Int, String)]) -> [[String: Any]] { list.map { ["id": $0.0, "text": $0.1] } }
        return ["quiz_submission_questions": [
            q(1, "multiple_choice", "<p>Which reagent is limiting when 1.0 g of aluminum meets 50 mL of 1.4 M KOH?</p>", ["answers": a([(11, "Aluminum"), (12, "Potassium hydroxide"), (13, "Neither")])]),
            q(2, "true_false", "<p>Cooling faster gives larger crystals.</p>", ["answers": a([(21, "True"), (22, "False")])]),
            q(3, "multiple_answers", "<p>Which of these lower the yield?</p>", ["answers": a([(31, "Washing with warm water"), (32, "Longer cooling"), (33, "Spilling filtrate")])]),
            q(4, "fill_in_multiple_blanks", "<p>Alum contains [metal] and [group] ions.</p>", ["answer": ["metal": NSNull(), "group": NSNull()]]),
            q(5, "multiple_dropdowns", "<p>The filter is rinsed with [temp] water.</p>", ["answers": [["id": 51, "text": "cold", "blank_id": "temp"], ["id": 52, "text": "hot", "blank_id": "temp"]]]),
            q(6, "matching", "<p>Match each step to its purpose.</p>", ["answers": a([(61, "Vacuum filtration"), (62, "Ice bath")]), "matches": [["match_id": 71, "text": "Separate crystals"], ["match_id": 72, "text": "Grow crystals"]]]),
            q(7, "numerical", "<p>Percent yield for 14.1 g from a theoretical 17.6 g?</p>"), q(8, "short_answer", "<p>Name the salt.</p>"), q(9, "essay", "<p>Explain one source of error.</p>")]]
    }

    private func course(_ id: Int, full: Bool = false) -> [String: Any]? {
        let all: [Int: (String, String, Double, String?, String)] = [1: ("General Chemistry Lab", "CHEM 110L", 91.4, "A-", "wiki"), 2: ("Linear Algebra", "MATH 210", 88.2, "B+", "modules"), 3: ("History of Film", "FILM 130", 94, "A", "syllabus"), 4: ("Introduction to Microeconomics", "ECON 101", 85.7, "B", "assignments"), 5: ("Expository Writing", "WRIT 100", 93.1, "A", "wiki"), 6: ("Introduction to Psychology", "PSY 101", 90, "A-", "wiki")]
        guard let c = all[id] else { return nil }
        var out: [String: Any] = ["id": id, "name": c.0, "course_code": c.1, "default_view": c.4, "is_favorite": stars.contains(id), "term": ["id": id > 4 ? 1 : 2, "name": id > 4 ? "Last term" : "This term"], "enrollments": [["type": "student", "computed_current_score": c.2, "computed_current_grade": c.3 as Any]], "teachers": [["id": 100 + id, "display_name": ["Dr. Okafor", "Prof. Lindqvist", "Prof. Haddad", "Dr. Moreau", "Ms. Tran", "Dr. Bell"][id - 1]]], "apply_assignment_group_weights": true]
        if full { out["syllabus_body"] = "<h2>\(c.0)</h2><p>Meets twice a week. Late work loses 10% a day.</p><ul><li>Lab reports 50%</li><li>Quizzes 30%</li><li>Participation 20%</li></ul>" }
        return out
    }

    private func assignment(_ id: Int) -> [String: Any]? {
        let all: [Int: (Int, String, Int?, Double, [String], String, Double?)] = [
            11: (1, "Lab 4: Synthesis of alum report", 9, 100, ["online_upload", "online_text_entry", "online_url"], "<p>Write up the synthesis you did in lab. Report your percent yield to three significant figures and explain where the rest of the product went.</p><ul><li>Two pages at most, not counting tables.</li><li>Include one calculation of each kind.</li><li>Compare your crystals with the ones in the <a href='/courses/1/files/42'>crystal growth reference</a>.</li></ul>", nil), 12: (1, "Quiz 4: Limiting reagents", 1, 20, ["online_quiz"], "<p>Covers the pre-lab reading.</p>", nil),
            13: (1, "Lab 3: Titration report", -12, 100, ["online_upload"], "<p>Submit one PDF.</p>", 92), 14: (1, "Lab 2: Density report", -26, 100, ["online_upload"], "", 87), 15: (1, "Quiz 3", -20, 20, ["online_quiz"], "", 14),
            21: (2, "Problem Set 7", nil, 50, ["online_upload"], "<p>Section 5.2, problems 3 to 18. See <a href='/courses/2/files/45'>worked examples</a>.</p>", nil), 22: (2, "Problem Set 8", nil, 50, ["online_upload"], "", nil), 23: (2, "Problem Set 6", -5, 50, ["online_upload"], "", 45),
            31: (3, "Screening response 5", 5, 10, ["discussion_topic"], "<p>Reply to the prompt, then to two classmates.</p>", nil), 32: (3, "Shot analysis essay", 20, 100, ["online_text_entry", "online_upload"], "<p>Choose one sequence of under two minutes. <a href='https://www.youtube.com/watch?v=aqz-KE-bpKQ'>Example sequence</a></p>", nil),
            41: (4, "Market simulation", 3, 25, ["external_tool"], "<p>Play all five rounds.</p>", nil), 42: (4, "Homework 9", -2, 20, ["online_url"], "", nil)]
        guard let a = all[id] else { return nil }
        var s: [String: Any] = handed[id] ?? ["workflow_state": "unsubmitted", "attempt": NSNull()]
        if let score = a.6 { s = ["id": id, "score": score, "grade": score.points, "workflow_state": "graded", "grader_id": 101, "submitted_at": at((a.2 ?? 0) - 1, 20, 10), "graded_at": at((a.2 ?? 0) + 3, 9, 0), "posted_at": at((a.2 ?? 0) + 3, 9, 0), "attempt": 1, "submission_type": "online_upload", "attachments": [["id": 46, "display_name": "report.pdf", "url": "https://canvas.example.edu/files/46/download", "size": 88211]]] }
        if id == 42, handed[id] == nil { s["missing"] = true }
        var out: [String: Any] = ["id": id, "course_id": a.0, "name": a.1, "due_at": a.2.map { at($0) as Any } ?? NSNull(), "points_possible": a.3, "submission_types": a.4, "description": a.5, "grading_type": "points", "html_url": "https://canvas.example.edu/courses/\(a.0)/assignments/\(id)", "submission": s, "published": true]
        if a.4 == ["online_quiz"] { out["quiz_id"] = 71 }
        if a.4 == ["discussion_topic"] { out["discussion_topic"] = ["id": 63, "title": a.1] }
        if id == 11 || id == 13 { out["rubric"] = [["id": "_1", "description": "Results", "points": 40, "ratings": [["id": "a", "points": 40, "description": "Complete"], ["id": "b", "points": 25, "description": "Partial"], ["id": "c", "points": 0, "description": "Missing"]]], ["id": "_2", "description": "Discussion of error", "points": 60, "ratings": [["id": "d", "points": 60, "description": "Thorough"], ["id": "e", "points": 35, "description": "Some"], ["id": "f", "points": 0, "description": "None"]]]] }
        if id == 13 { out["peer_reviews"] = true }
        if id == 13 { out["score_statistics"] = ["min": 61, "max": 100, "mean": 84.3] }
        if id == 11 { out["allowed_extensions"] = ["pdf", "docx"]; out["allowed_attempts"] = 3; out["lock_at"] = at(12) }
        if id == 13 { out["allowed_attempts"] = 2; out["lock_at"] = at(-9) }
        return out
    }
    private func assignments(_ course: Int) -> [[String: Any]] { [11, 12, 13, 14, 15, 21, 22, 23, 31, 32, 41, 42].compactMap(assignment).filter { $0["course_id"] as? Int == course } }

    private let files: [Int: (Int, String)] = [41: (1, "Lab 4 handout.pdf"), 42: (1, "Crystal growth reference.pdf"), 43: (1, "Solubility table.pdf"), 44: (1, "Sample report.pdf"), 45: (2, "Worked examples 5.2.pdf"), 46: (1, "report.pdf"), 47: (1, "Lab 5 handout.pdf")]
    private func file(_ id: Int) -> [String: Any] { ["id": id, "display_name": uploads[id] ?? files[id]?.1 ?? "file.pdf", "url": "https://canvas.example.edu/files/\(id)/download", "size": 96_000 + id * 7_919 % 400_000 * 4, "updated_at": at(-10, 9), "content-type": "application/pdf"] }

    private func page(_ slug: String) -> [String: Any]? {
        let all = ["home": ("Welcome", "<h2>General Chemistry Lab</h2><p>Goggles stay on until everyone has finished.</p><p><a href='/courses/1/pages/lab-4'>Lab 4</a><br><a href='/courses/1/pages/report-guidelines'>Report guidelines</a></p>"),
                   "lab-4": ("Lab 4", "<p>You will make alum from aluminum foil and find out how much of it you got back. Read the handout before you come in, and bring your notebook.</p><p><a href='/courses/1/files/41'>Lab 4 handout.pdf</a></p><p><a href='/courses/1/files/42'>Crystal growth reference.pdf</a></p><p><a href='/courses/1/files/43'>Solubility table.pdf</a></p><p><a href='https://www.youtube.com/watch?v=aqz-KE-bpKQ'>Vacuum filtration</a></p>"),
                   "report-guidelines": ("Report guidelines", "<h2>Sections</h2><ol><li><b>Purpose</b>. One or two sentences.</li><li><b>Data</b>. Tables with units.</li><li><b>Calculations</b>. Show one of each kind.</li><li><b>Discussion</b>. Explain where error came from and how large it was.</li></ol><h3>Percent yield</h3><table><tr><th>Quantity</th><th>Value</th></tr><tr><td>Theoretical</td><td>17.6 g</td></tr><tr><td>Actual</td><td>14.1 g</td></tr><tr><td>Percent yield</td><td>80.1%</td></tr></table><p>Look at the <a href='/courses/1/files/44'>sample report</a> for the level of detail, and keep the whole report under five pages. A report with every section present and honest numbers does better than one with perfect numbers and no explanation. Quote every measurement to the precision of the instrument. Write in the past tense, and keep the procedure to what you did differently from the handout. If something went wrong, say what and how it changed the result.</p>")]
        guard let p = all[slug] else { return nil }
        return ["page_id": abs(slug.hashValue % 1000), "url": slug, "title": p.0, "body": p.1, "updated_at": at(-8, 9)]
    }

    private func topic(_ id: Int) -> [String: Any]? {
        let all: [Int: (Int, String, String, Bool, String)] = [61: (1, "Yield questions", "<p>Post anything that surprised you about your yield.</p>", false, "read"), 62: (1, "Lab 4 moves to room 204", "<p>The hoods in 210 are being serviced. Same time, next door.</p>", true, "unread"), 63: (3, "Screening response 5", "<p>Where does the camera stand when the scene turns?</p>", false, "unread"), 64: (2, "Office hours this week", "<p>Thursday 3 to 5 instead of Wednesday.</p>", true, "read")]
        guard let t = all[id] else { return nil }
        return ["id": id, "title": t.1, "message": t.2, "is_announcement": t.3, "read_state": t.4, "unread_count": t.4 == "unread" && !t.3 ? 2 : 0, "context_code": "course_\(t.0)", "posted_at": at(-1, 9, 30), "last_reply_at": at(0, 8), "discussion_subentry_count": t.3 ? 0 : 3 + replies.count, "author": ["id": 100 + t.0, "display_name": course(t.0).flatMap { ($0["teachers"] as? [[String: Any]])?.first?["display_name"] as? String } ?? ""], "permissions": ["reply": true], "allow_rating": true, "subscribed": false]
    }

    private func get(_ path: String, _ query: String) -> Any? {
        let p = path.hasPrefix("/api/v1/") ? String(path.dropFirst(8)) : String(path.dropFirst()), parts = p.split(separator: "/").map(String.init), n = parts.compactMap { Int($0) }
        let people: [[String: Any]] = [["id": 7, "name": "Sam Rivera", "display_name": "Sam Rivera", "enrollments": [["type": "StudentEnrollment"]]], ["id": 101, "name": "Dr. Okafor", "display_name": "Dr. Okafor", "enrollments": [["type": "TeacherEnrollment"]]], ["id": 21, "name": "Jo Park", "display_name": "Jo Park", "enrollments": [["type": "StudentEnrollment"]]], ["id": 22, "name": "Alex Chen", "display_name": "Alex Chen", "enrollments": [["type": "StudentEnrollment"]]]]
        switch p {
        case "users/self", "users/self/profile": return ["id": 7, "name": "Sam Rivera", "short_name": "Sam", "sortable_name": "Rivera, Sam", "primary_email": "sam@example.edu", "time_zone": "America/Chicago"]
        case "users/self/settings": return ["manual_mark_as_read": false]
        case "users/self/avatars", "users/self/eportfolios": return p.hasSuffix("s/eportfolios") || p.hasSuffix("f/eportfolios") ? [["id": 1, "name": "Lab portfolio", "public": false, "updated_at": at(-3)]] : []
        case "users/self/communication_channels": return [["id": 31, "address": "sam@example.edu", "type": "email", "workflow_state": "active"], ["id": 32, "address": "sam.r@example.com", "type": "email", "workflow_state": "unconfirmed"]]
        case "users/self/communication_channels/31/notification_preferences": return ["notification_preferences": [("due_date", "weekly"), ("announcement", "immediately"), ("grading", "immediately"), ("submission_comment", "daily"), ("course_content", "never"), ("discussion", "never"), ("discussionentry", "daily"), ("conversation_message", "immediately"), ("added_to_conversation", "immediately"), ("calendar", "never")].map { ["notification": $0.0, "category": $0.0, "frequency": $0.1] }]
        case "users/self/history": return [("Lab 4: Synthesis of alum report", "courses/1/assignments/11", 0), ("Report guidelines", "courses/1/pages/report-guidelines", 0), ("Yield questions", "courses/1/discussion_topics/61", -1)].map { ["asset_name": $0.0, "context_name": "General Chemistry Lab", "visited_url": "https://canvas.example.edu/\($0.1)", "visited_at": at($0.2, 8, 30)] }
        case "appointment_groups": return [["id": 3, "title": "Lab report check-ins", "location_name": "Room 118", "context_codes": ["course_1"], "appointments": [["id": 301, "start_at": at(6, 14, 0), "end_at": at(6, 14, 15), "available_slots": 1, "child_events": []], ["id": 302, "start_at": at(6, 14, 15), "end_at": at(6, 14, 30), "available_slots": 0, "child_events": []], ["id": 303, "start_at": at(6, 14, 30), "end_at": at(6, 14, 45), "available_slots": 0, "child_events": [["id": 399, "own_reservation": true]]]]]]
        case "courses": return query.contains("completed") ? [5, 6].compactMap { course($0) } : [1, 2, 3, 4].compactMap { course($0) }
        case "users/self/colors": return ["custom_colors": ["course_1": "#5aa7e8", "course_2": "#a98be6", "course_3": "#ff9f45", "course_4": "#7fca5e"]]
        case "users/self/groups": return [["id": 9, "name": "Lab bench 6", "course_id": 1, "members_count": 3]]
        case "conversations/unread_count": return ["unread_count": "1"]
        case "accounts/self/users/self/account_notifications": return []
        case "help_links": return [["text": "Ask the help desk", "url": "https://help.example.edu"]]
        case "planner/items":
            let work: [[String: Any]] = [11, 12, 31, 32, 41, 42, 13].compactMap(assignment).map { a in
                let id = a["id"] as! Int, s = a["submission"] as! [String: Any], type = id == 12 ? "quiz" : id == 31 ? "discussion_topic" : "assignment"
                var i: [String: Any] = ["context_type": "Course", "course_id": a["course_id"]!, "plannable_id": id == 12 ? 71 : id == 31 ? 63 : id, "plannable_type": type, "plannable_date": a["due_at"]!, "plannable": ["id": id, "title": a["name"]!, "points_possible": a["points_possible"]!, "assignment_id": id], "html_url": "/courses/\(a["course_id"]!)/assignments/\(id)", "submissions": ["submitted": s["submitted_at"] != nil, "graded": s["score"] != nil, "missing": s["missing"] ?? false]]
                if let o = overrides[i["plannable_id"] as! Int] { i["planner_override"] = ["id": i["plannable_id"]!, "marked_complete": o] }
                return i
            }
            let news: [[String: Any]] = [62, 64].compactMap(topic).map { ["context_type": "Course", "course_id": Int(($0["context_code"] as! String).dropFirst(7))!, "plannable_id": $0["id"]!, "plannable_type": "announcement", "plannable_date": $0["posted_at"]!, "plannable": ["id": $0["id"]!, "title": $0["title"]!, "unread_count": 0], "new_activity": $0["read_state"] as? String == "unread", "html_url": "/courses/1/discussion_topics/\($0["id"]!)", "submissions": false] }
            return work + news + notes
        case "conversations":
            guard query.contains("scope=inbox") || query.contains("scope=unread") else { return [] }
            return [["id": 83, "subject": "Bring your own goggles", "workflow_state": "read", "last_message": "The loaner box is empty until Monday.", "last_message_at": at(0, 11, 5), "message_count": 2, "audience": [101] + Array(200..<223), "participants": [["id": 101, "name": "Dr. Okafor"]], "context_name": "General Chemistry Lab"], ["id": 81, "audience": [101], "subject": "Makeup lab", "workflow_state": "unread", "last_message": "Friday at 2 works. Bring your notebook.", "last_message_at": at(0, 9, 12), "message_count": 2, "participants": [["id": 101, "name": "Dr. Okafor"], ["id": 7, "name": "Sam Rivera"]], "context_name": "General Chemistry Lab"], ["id": 82, "audience": [21, 22], "subject": "Bench 6 data", "workflow_state": "read", "starred": true, "last_message": "Uploaded the second trial.", "last_message_at": at(-2, 18), "message_count": 3, "participants": [["id": 21, "name": "Jo Park"], ["id": 22, "name": "Alex Chen"], ["id": 7, "name": "Sam Rivera"]], "context_name": "Lab bench 6"]]
        case "calendar_events":
            if query.contains("type=assignment") { return [11, 12, 13, 14, 23, 31, 32, 41, 42].compactMap(assignment).filter { query.contains("course_\($0["course_id"]!)") }.map { ["id": "assignment_\($0["id"]!)", "title": $0["name"]!, "start_at": $0["due_at"]!, "end_at": $0["due_at"]!, "context_code": "course_\($0["course_id"]!)", "assignment": $0] } }
            return events + stride(from: -28, to: 42, by: 7).flatMap { w -> [[String: Any]] in [["id": 500 + w, "title": "Chemistry lab", "start_at": at(w + 1, 13, 25), "end_at": at(w + 1, 16, 25), "context_code": "course_1", "location_name": "Room 204"], ["id": 700 + w, "title": "Film screening", "start_at": at(w + 3, 19, 0), "end_at": at(w + 3, 21, 15), "context_code": "course_3", "location_name": "Hall B"], ["id": 800 + w, "title": "Study group", "start_at": at(w + 1, 15, 0), "end_at": at(w + 1, 16, 30), "context_code": "user_7"]] }
        case "search/recipients": return people.filter { ($0["name"] as! String).lowercased().contains((query.split(separator: "&").first { $0.hasPrefix("search=") }?.dropFirst(7)).map(String.init)?.lowercased() ?? "") }
        default: break
        }
        if parts.first == "conversations", let id = n.first {
            let names = ["Ada Brandt", "Ben Cole", "Chloe Diaz", "Dev Rao", "Ella Frost", "Finn Gray", "Grace Hall", "Hugo Ives", "Iris Joy", "Jack Kim", "Kira Lane", "Leo Marsh", "Mia Nolan", "Noah Ortiz", "Olive Pratt", "Pia Quinn", "Ravi Shah", "Sofia Tate", "Theo Umar", "Uma Vance", "Vik West", "Wren Young", "Zoe Zhang"]
            let crowd: [[String: Any]] = names.enumerated().map { ["id": 200 + $0, "name": $1] }
            if id == 83 { return ["id": 83, "subject": "Bring your own goggles", "workflow_state": "read", "context_name": "General Chemistry Lab", "participants": [["id": 101, "name": "Dr. Okafor"], ["id": 7, "name": "Sam Rivera"]] + crowd, "messages": sent.reversed().map { $0.merging(["participating_user_ids": [7, 101]]) { a, _ in a } } + [["id": 12, "created_at": at(0, 11, 20), "body": "Sam, you can borrow my spare pair.", "author_id": 101, "participating_user_ids": [101, 7]], ["id": 11, "created_at": at(0, 11, 5), "body": "The loaner box is empty until Monday.", "author_id": 101, "participating_user_ids": [101, 7] + Array(200..<223)]]] }
            return ["id": id, "subject": id == 81 ? "Makeup lab" : "Bench 6 data", "workflow_state": "read", "context_name": "General Chemistry Lab", "participants": [["id": 101, "name": "Dr. Okafor"], ["id": 7, "name": "Sam Rivera"]], "messages": sent.reversed() + [["id": 2, "created_at": at(0, 9, 12), "body": "Friday at 2 works. Bring your notebook.", "author_id": 101, "participating_user_ids": [101, 7]], ["id": 1, "created_at": at(-1, 17, 40), "body": "Hi Dr. Okafor,\n\nI’ll miss Thursday’s section for a swim meet. Could I make it up on Friday?\n\nSam", "author_id": 7, "participating_user_ids": [101, 7]]]]
        }
        if parts.first == "quiz_submissions" { return quizQuestions() }
        if parts.first == "files", let id = n.first { return file(id) }
        if parts.first == "folders", let id = n.first { return parts.last == "folders" ? (id == 1 ? [["id": 2, "name": "Handouts", "files_count": 2, "folders_count": 0]] : []) : [id == 2 ? 41 : 43, id == 2 ? 47 : 44].map(file) }
        guard parts.count >= 2, parts[0] == "courses" || parts[0] == "groups" || parts[0] == "users" else { return nil }
        let id = Int(parts[1]) ?? 0, rest = Array(parts.dropFirst(2))
        switch rest.first {
        case nil: return course(id, full: true)
        case "tabs": return [("home", "Home"), ("announcements", "Announcements"), ("modules", "Modules"), ("assignments", "Assignments"), ("discussions", "Discussions"), ("grades", "Grades"), ("people", "People"), ("pages", "Pages"), ("files", "Files"), ("syllabus", "Syllabus"), ("quizzes", "Quizzes"), ("groups", "Groups"), ("conferences", "Conferences")].filter { parts[0] == "courses" || ["home", "announcements", "discussions", "people", "files"].contains($0.0) }.map { ["id": $0.0, "label": $0.1, "type": "internal"] } + [["id": "context_external_tool_5", "label": "Lab simulator", "type": "external", "html_url": "/courses/\(id)/external_tools/5"]]
        case "modules": return id != 1 ? [] : [["id": 1, "name": "Start here", "state": "completed", "items": [["id": 1, "title": "Report guidelines", "type": "Page", "page_url": "report-guidelines", "completion_requirement": ["type": "must_view", "completed": true]], ["id": 2, "title": "Sample report.pdf", "type": "File", "content_id": 44]]], ["id": 2, "name": "Lab 4", "state": "started", "items": [["id": 3, "title": "Lab 4", "type": "Page", "page_url": "lab-4"], ["id": 4, "title": "Lab 4: Synthesis of alum report", "type": "Assignment", "content_id": 11, "content_details": ["due_at": at(9), "points_possible": 100]], ["id": 5, "title": "Pre-lab checklist", "type": "Page", "page_url": "lab-4", "completion_requirement": ["type": "must_mark_done", "completed": marked]]]], ["id": 3, "name": "Lab 5", "state": "locked", "unlock_at": at(10, 8, 0), "items": [["id": 6, "title": "Lab 5 handout.pdf", "type": "File", "content_id": 47, "content_details": ["locked_for_user": true]]]]]
        case "assignment_groups": let all = assignments(id); return [["id": id * 10 + 1, "name": id == 1 ? "Lab reports" : "Homework", "group_weight": 60, "rules": id == 1 ? ["drop_lowest": 1] : [:] as [String: Any], "assignments": all.filter { ($0["quiz_id"] as? Int) == nil }], ["id": id * 10 + 2, "name": "Quizzes", "group_weight": 40, "assignments": all.filter { ($0["quiz_id"] as? Int) != nil }]]
        case "assignments":
            guard let a = n.dropFirst().first else { return assignments(id) }
            guard var x = assignment(a) else { return nil }
            if rest.contains("submissions") { var s = x["submission"] as! [String: Any]; s["submission_comments"] = (a == 13 ? [["id": 1, "comment": "Good error analysis. Check your significant figures in table 2.", "author_id": 101, "author_name": "Dr. Okafor", "created_at": at(-9, 9)]] : []) + (a == 11 ? comments : []); if a == 13 { s["rubric_assessment"] = ["_1": ["points": 40, "rating_id": "a"], "_2": ["points": 52, "comments": "Say how large the effect was."]] }; return s }
            x["submission"] = x["submission"]; return x
        case "pages": return rest.count > 1 ? page(rest[1]) : id == 1 ? ["home", "lab-4", "report-guidelines"].compactMap(page) : []
        case "front_page": return id == 1 ? page("home") : nil
        case "discussion_topics":
            guard let t = n.dropFirst().first else { return [61, 62, 63, 64].compactMap(topic).filter { $0["context_code"] as? String == "course_\(id)" && ($0["is_announcement"] as? Bool == true) == query.contains("only_announcements") } }
            guard rest.last == "view" else { return topic(t) }
            let mine = replies.filter { $0["parent_id"] is NSNull }
            return ["participants": people, "unread_entries": [2], "entry_ratings": [:] as [String: Any], "new_entries": mine, "view": t == 62 || t == 64 ? [] : [["id": 1, "user_id": 21, "created_at": at(-1, 14), "message": "<p>We got 80%, but only after letting it sit in the ice bath twice as long.</p>", "rating_sum": 2, "replies": [["id": 2, "user_id": 101, "parent_id": 1, "created_at": at(0, 8), "message": "<p>Slower cooling gives larger crystals, so less is lost in the filter.</p>"]] + replies.filter { $0["parent_id"] as? Int == 1 }], ["id": 3, "user_id": 22, "created_at": at(0, 7, 20), "message": "<p>Ours was over 100%. It was still wet.</p>"]]]
        case "users": return people
        case "quizzes" where rest.last == "submissions": return quizSession()
        case "quizzes" where rest.last == "submission_html": return nil
        case "quizzes": let q: [String: Any] = ["id": 71, "title": "Quiz 4: Limiting reagents", "due_at": at(1), "question_count": 10, "points_possible": 20, "time_limit": 30, "allowed_attempts": 1, "description": "<p>Covers the pre-lab reading.</p>"]; return rest.count > 1 ? q : id == 1 ? [q] : []
        case "files": return files.filter { $0.value.0 == id }.keys.sorted().map(file)
        case "folders": return ["id": 1, "name": "course files"]
        case "conferences": return ["conferences": [["id": 5, "title": "Exam review", "started_at": at(0, 8), "join_url": "/courses/1/conferences/5/join"], ["id": 4, "title": "Pre-lab talk", "started_at": at(-7, 8), "ended_at": at(-7, 9), "recordings": [["title": "Pre-lab talk", "playback_url": "https://example.edu/rec", "duration_minutes": 42]]]]]
        case "groups" where !query.contains("only_own"): return [["id": 9, "name": "Lab bench 6", "members_count": 3], ["id": 10, "name": "Lab bench 7", "members_count": 2, "max_membership": 4, "join_level": "parent_context_auto_join", "permissions": ["join": true]], ["id": 11, "name": "Lab bench 8", "members_count": 4, "max_membership": 4, "permissions": ["join": true]]]
        case "groups": return id == 1 ? [["id": 9, "name": "Lab bench 6", "members_count": 3]] : []
        default: return nil
        }
    }

    static func pdf(_ id: Int) -> Data {
        let data = NSMutableData(); var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let c = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil) else { return Data() }
        let title = [41: "Lab 4: Synthesis of alum", 42: "Growing crystals", 43: "Solubility of common salts", 44: "Sample report", 47: "Lab 5: Calorimetry"][id] ?? "Report"
        func put(_ t: String, x: CGFloat = 72, _ top: CGFloat, _ size: CGFloat = 12, _ bold: Bool = false, wide: CGFloat = 468) {
            let style = NSMutableParagraphStyle(); style.lineSpacing = 3
            NSAttributedString(string: t, attributes: [.font: bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.black, .paragraphStyle: style]).draw(in: CGRect(x: x, y: 792 - top - 200, width: wide, height: 200))
        }
        for page in 1...3 {
            c.beginPDFPage(nil); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
            put(page == 1 ? title : "\(title), continued", 64, page == 1 ? 24 : 16, true)
            put("Aluminum dissolves in base and comes back out as alum, a salt that grows large, clear crystals when it cools slowly.", 108)
            put("Procedure", 160, 15, true)
            for (i, step) in ["Dissolve 1.0 g of clean aluminum in 50 mL of 1.4 M potassium hydroxide.", "Warm gently until the fizzing stops, then filter while hot.", "Add 20 mL of 9 M sulfuric acid slowly, stirring the whole time.", "Cool in an ice bath for 20 minutes without stirring.", "Collect the crystals by vacuum filtration and rinse with cold ethanol."].enumerated() { put("\(i + 1).", 188 + CGFloat(i) * 24); put(step, x: 92, 188 + CGFloat(i) * 24) }
            put("Amounts", 326, 15, true)
            for (i, row) in [("Compound", "Molar mass", "Amount"), ("Aluminum", "26.98 g/mol", "1.0 g"), ("Potassium hydroxide", "56.11 g/mol", "50 mL, 1.4 M"), ("Sulfuric acid", "98.08 g/mol", "20 mL, 9 M"), ("Alum", "474.39 g/mol", "Weigh it")].enumerated() {
                let y = 354 + CGFloat(i) * 25
                put(row.0, y, 12, i == 0); put(row.1, x: 240, y, 12, i == 0); put(row.2, x: 380, y, 12, i == 0)
                NSColor(white: 0.82, alpha: 1).setFill(); CGRect(x: 72, y: 792 - y - 20, width: 468, height: 0.6).fill()
            }
            put("Solubility of alum in water", 500, 15, true)
            let area = CGRect(x: 100, y: 92, width: 420, height: 160), points: [(CGFloat, CGFloat)] = [(0, 3), (10, 4), (20, 5.9), (30, 8.4), (40, 11.7), (50, 17), (60, 24.8)]
            for i in 0...3 { let y = area.minY + CGFloat(i) * area.height / 3; NSColor(white: 0.88, alpha: 1).setFill(); CGRect(x: area.minX, y: y, width: area.width, height: 0.6).fill(); put("\(i * 10)", x: 78, 792 - y - 7, 10) }
            for i in 0...6 { put("\(i * 10) °C", x: area.minX + CGFloat(i) * area.width / 6 - 12, 792 - area.minY + 8, 10) }
            let line = NSBezierPath(); line.lineWidth = 2; line.lineJoinStyle = .round
            for (i, p) in points.enumerated() { let at = NSPoint(x: area.minX + p.0 / 60 * area.width, y: area.minY + p.1 / 30 * area.height); if i == 0 { line.move(to: at) } else { line.line(to: at) } }
            NSColor(red: 0.13, green: 0.45, blue: 0.72, alpha: 1).setStroke(); line.stroke()
            put("Page \(page)", 740, 10); c.endPDFPage()
        }
        c.closePDF(); return data as Data
    }
}
#endif
