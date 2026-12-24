import Foundation

// Canvas leaves fields out depending on the call and the person's role, so nearly everything is optional.

struct User: Decodable, Identifiable, Hashable {
    var id: Int
    var name: String?
    var shortName: String?
    var displayName: String?
    var avatarUrl: String?
    var avatarImageUrl: String?
    var pronouns: String?
    var primaryEmail: String?
    var bio: String?
    var enrollments: [Enrollment]?
    /// Roles in the courses shared with this person, by course.
    var commonCourses: [String: [String]]?
    var label: String { displayName ?? name ?? shortName ?? "Someone" }
    private var roles: [String] { (enrollments ?? []).compactMap(\.type) + (commonCourses ?? [:]).values.flatMap { $0 } }
    /// What they do in the course, when Canvas says.
    var part: Part? {
        let r = roles.joined(separator: " ").lowercased()
        return r.isEmpty ? nil : r.contains("teacher") ? .instructor : r.contains("ta") && !r.contains("student") || r.contains("taenrollment") ? .assistant : r.contains("designer") ? .designer : r.contains("observer") ? .observer : .student
    }
    enum Part: String, CaseIterable { case instructor = "Instructor", assistant = "Teaching assistant", designer = "Course designer", student = "Student", observer = "Observer"
        var plural: String { rawValue + "s" }
        var leads: Bool { self == .instructor || self == .assistant }
    }
    var picture: String? { (avatarUrl ?? avatarImageUrl).flatMap { $0.contains("avatar-50") || $0.contains("dotted_pic") ? nil : $0 } }
}

struct Enrollment: Decodable, Hashable {
    var type: String?
    var role: String?
    var courseSectionId: Int?
    var enrollmentState: String?
    var computedCurrentScore: Double?
    var computedCurrentGrade: String?
    var computedFinalScore: Double?
    var currentPeriodComputedCurrentScore: Double?
    var currentPeriodComputedCurrentGrade: String?
}

struct Term: Decodable, Hashable { var id: Int; var name: String?; var startAt: Date?; var endAt: Date? }

struct Course: Decodable, Identifiable, Hashable {
    var id: Int
    var name: String?
    var originalName: String?
    var courseCode: String?
    var term: Term?
    var enrollments: [Enrollment]?
    var isFavorite: Bool?
    var defaultView: String?
    var syllabusBody: String?
    var imageDownloadUrl: String?
    var teachers: [User]?
    var concluded: Bool?
    var applyAssignmentGroupWeights: Bool?
    var hideFinalGrades: Bool?
    /// [["A", 0.94], ...], best first.
    var gradingScheme: [[JSONValue]]?
    func letter(_ percent: Double) -> String? { gradingScheme?.first { $0.count > 1 && percent / 100 >= (Double($0[1].text) ?? 2) - 1e-9 }?.first?.text }
    var gradingPeriods: [GradingPeriod]?
    var publicDescription: String?
    var workflowState: String?
    static func == (a: Course, b: Course) -> Bool { a.id == b.id && a.name == b.name && a.isFavorite == b.isFavorite }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct GradingPeriod: Decodable, Identifiable, Hashable { var id: Int; var title: String?; var startDate: Date?; var endDate: Date? }

struct CourseTab: Decodable, Identifiable, Hashable {
    var id: String
    var label: String?
    var type: String?
    var hidden: Bool?
    var visibility: String?
    var htmlUrl: String?
    var fullUrl: String?
    var url: String?
    var position: Int?
}

struct Rubric: Decodable, Hashable, Identifiable {
    struct Rating: Decodable, Hashable { var id: String?; var points: Double?; var description: String?; var longDescription: String? }
    var id: String
    var points: Double?
    var description: String?
    var longDescription: String?
    var ratings: [Rating]?
}

struct Assignment: Decodable, Identifiable, Hashable {
    struct Stats: Decodable, Hashable { var min: Double?; var max: Double?; var mean: Double? }
    struct Lock: Decodable, Hashable { var unlockAt: Date?; var lockAt: Date? }
    var id: Int
    var courseId: Int?
    var name: String?
    var description: String?
    var dueAt: Date?
    var unlockAt: Date?
    var lockAt: Date?
    var pointsPossible: Double?
    var gradingType: String?
    var submissionTypes: [String]?
    var allowedExtensions: [String]?
    var allowedAttempts: Int?
    var htmlUrl: String?
    var submission: Submission?
    var assignmentGroupId: Int?
    var position: Int?
    var lockedForUser: Bool?
    var lockExplanation: String?
    var omitFromFinalGrade: Bool?
    var rubric: [Rubric]?
    var scoreStatistics: Stats?
    var quizId: Int?
    var discussionTopic: Marked?
    var peerReviews: Bool?
    var checkpoints: [Checkpoint]?
    var plannerOverride: PlannerItem.Override?
    struct Checkpoint: Decodable, Hashable { var tag: String?; var dueAt: Date?; var pointsPossible: Double? }
    var anonymousPeerReviews: Bool?
    var groupCategoryId: Int?
    var published: Bool?
    static func == (a: Assignment, b: Assignment) -> Bool { a.id == b.id && a.dueAt == b.dueAt && a.submission == b.submission && a.description == b.description }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
    var title: String { name ?? "Untitled" }
    func takes(_ type: String) -> Bool { submissionTypes?.contains(type) ?? false }
    /// Why nothing can be submitted right now, when nothing can.
    @MainActor func shut(_ s: Submission?) -> String? {
        if let open = unlockAt, open > .now { return "Opens \(open.full)." }
        if let lock = lockAt, lock < .now { return "Closed \(lock.dueFull). Canvas no longer takes submissions." }
        if lockedForUser == true { return lockExplanation?.plain ?? "This is locked." }
        if let limit = allowedAttempts, limit > 0, (s?.attempt ?? 0) >= limit + (s?.extraAttempts ?? 0) { return limit == 1 ? "This takes one attempt, and you’ve used it." : "You’ve used all \(limit) attempts." }
        return nil
    }
    var takesNothing: Bool { Set(submissionTypes ?? []).isSubset(of: ["none", "not_graded", "on_paper", ""]) }
}

struct Submission: Decodable, Hashable {
    struct Comment: Decodable, Hashable, Identifiable {
        var id: Int; var comment: String?; var authorName: String?; var createdAt: Date?; var attachments: [CanvasFile]?; var authorId: Int?
    }
    struct Mark: Decodable, Hashable { var points: Double?; var comments: String?; var ratingId: String? }
    var id: Int?
    var assignmentId: Int?
    var score: Double?
    var grade: String?
    var enteredScore: Double?
    var pointsDeducted: Double?
    var submittedAt: Date?
    var gradedAt: Date?
    var postedAt: Date?
    var workflowState: String?
    var submissionType: String?
    var late: Bool?
    var missing: Bool?
    var excused: Bool?
    var attempt: Int?
    var body: String?
    var url: String?
    var previewUrl: String?
    var attachments: [CanvasFile]?
    var submissionComments: [Comment]?
    var submissionHistory: [Submission]?
    var rubricAssessment: [String: Mark]?
    var extraAttempts: Int?
    /// Who graded it. Below zero when a quiz or a tool did.
    var graderId: Int?
    var secondsLate: Int?
    var isIn: Bool { submittedAt != nil || workflowState == "graded" || workflowState == "submitted" || workflowState == "pending_review" || excused == true }
}

struct AssignmentGroup: Decodable, Identifiable, Hashable {
    struct Rules: Decodable, Hashable { var dropLowest: Int?; var dropHighest: Int?; var neverDrop: [Int]? }
    var id: Int
    var name: String?
    var position: Int?
    var groupWeight: Double?
    var rules: Rules?
    var assignments: [Assignment]?
}

struct Module: Decodable, Identifiable, Hashable {
    var id: Int
    var name: String?
    var position: Int?
    var state: String?
    var unlockAt: Date?
    var requireSequentialProgress: Bool?
    var prerequisiteModuleIds: [Int]?
    var itemsCount: Int?
    var items: [ModuleItem]?
}

struct ModuleItem: Decodable, Identifiable, Hashable {
    struct Need: Decodable, Hashable { var type: String?; var minScore: Double?; var completed: Bool? }
    struct Details: Decodable, Hashable { var pointsPossible: Double?; var dueAt: Date?; var lockedForUser: Bool?; var lockExplanation: String? }
    var id: Int
    var moduleId: Int?
    var position: Int?
    var title: String?
    var indent: Int?
    var type: String?
    var contentId: Int?
    var pageUrl: String?
    var htmlUrl: String?
    var externalUrl: String?
    var newTab: Bool?
    var completionRequirement: Need?
    var contentDetails: Details?
}

struct WikiPage: Decodable, Identifiable, Hashable {
    var pageId: Int?
    var url: String?
    var title: String?
    var body: String?
    var updatedAt: Date?
    var frontPage: Bool?
    var lockedForUser: Bool?
    var lockExplanation: String?
    var id: String { url ?? title ?? "" }
}

struct CanvasFile: Decodable, Identifiable, Hashable {
    var id: Int
    var displayName: String?
    var filename: String?
    var url: String?
    var size: Int?
    var updatedAt: Date?
    var contentType: String?
    var lockedForUser: Bool?
    var previewUrl: String?
    enum CodingKeys: String, CodingKey { case id, displayName, filename, url, size, updatedAt, contentType = "content-type", lockedForUser, previewUrl }
    var label: String { displayName ?? filename ?? "File" }
}

struct Folder: Decodable, Identifiable, Hashable { var id: Int; var name: String?; var fullName: String?; var parentFolderId: Int?; var filesCount: Int?; var foldersCount: Int?; var lockedForUser: Bool? }

struct Topic: Decodable, Identifiable, Hashable {
    var id: Int
    var title: String?
    var message: String?
    var postedAt: Date?
    var lastReplyAt: Date?
    var delayedPostAt: Date?
    var discussionSubentryCount: Int?
    var unreadCount: Int?
    var readState: String?
    var subscribed: Bool?
    var pinned: Bool?
    var locked: Bool?
    var lockedForUser: Bool?
    var requireInitialPost: Bool?
    var userCanSeePosts: Bool?
    var allowRating: Bool?
    var author: User?
    var contextCode: String?
    var assignmentId: Int?
    var assignment: Assignment?
    var attachments: [CanvasFile]?
    var htmlUrl: String?
    var isAnnouncement: Bool?
    var permissions: Permissions?
    struct Permissions: Decodable, Hashable { var attach: Bool?; var reply: Bool?; var update: Bool?; var delete: Bool? }
    struct Child: Decodable, Hashable { var id: Int; var groupId: Int }
    var groupTopicChildren: [Child]?
    var groupCategoryId: Int?
    var anonymousState: String?
    var lockExplanation: String?
    var lockAt: Date?
    var replyToEntryRequiredCount: Int?
    enum CodingKeys: String, CodingKey { case id, title, message, postedAt, lastReplyAt, delayedPostAt, discussionSubentryCount, unreadCount, readState, subscribed, pinned, locked, lockedForUser, requireInitialPost, userCanSeePosts, allowRating, author, contextCode, assignmentId, assignment, attachments, htmlUrl, isAnnouncement, permissions, groupTopicChildren, groupCategoryId, anonymousState, lockExplanation, lockAt, replyToEntryRequiredCount }
    static func == (a: Topic, b: Topic) -> Bool { a.id == b.id && a.readState == b.readState && a.discussionSubentryCount == b.discussionSubentryCount && a.subscribed == b.subscribed }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// The whole of a discussion in one call.
struct Thread: Decodable {
    struct Entry: Decodable, Identifiable {
        var id: Int; var userId: Int?; var parentId: Int?; var createdAt: Date?; var message: String?; var deleted: Bool?; var ratingSum: Int?; var replies: [Entry]?; var attachment: CanvasFile?; var attachments: [CanvasFile]?
    }
    var unreadEntries: [Int]?
    var participants: [User]?
    var view: [Entry]?
    var newEntries: [Entry]?
    var entryRatings: [String: Int]?
}

struct Quiz: Decodable, Identifiable, Hashable {
    var id: Int
    var title: String?
    var htmlUrl: String?
    var description: String?
    var quizType: String?
    var timeLimit: Int?
    var allowedAttempts: Int?
    var questionCount: Int?
    var pointsPossible: Double?
    var dueAt: Date?
    var unlockAt: Date?
    var lockAt: Date?
    var lockedForUser: Bool?
    var lockExplanation: String?
    var assignmentId: Int?
    var oneQuestionAtATime: Bool?
    var hasAccessCode: Bool?
    var requireLockdownBrowser: Bool?
    var timerAutosubmitDisabled: Bool?
    var oneTimeResults: Bool?
    var hideResults: String?
    var scoringPolicy: String?
    var cantGoBack: Bool?
}

struct CalendarEvent: Decodable, Identifiable, Hashable {
    var id: String
    var title: String?
    var startAt: Date?
    var endAt: Date?
    var allDay: Bool?
    var contextCode: String?
    var contextName: String?
    var description: String?
    var locationName: String?
    var htmlUrl: String?
    var assignment: Assignment?
    enum CodingKeys: String, CodingKey { case id, title, startAt, endAt, allDay, contextCode, contextName, description, locationName, htmlUrl, assignment }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try (try? c.decode(Int.self, forKey: .id)).map(String.init) ?? c.decode(String.self, forKey: .id)
        title = try? c.decode(String.self, forKey: .title)
        startAt = try? c.decode(Date.self, forKey: .startAt)
        endAt = try? c.decode(Date.self, forKey: .endAt)
        allDay = try? c.decode(Bool.self, forKey: .allDay)
        contextCode = try? c.decode(String.self, forKey: .contextCode)
        contextName = try? c.decode(String.self, forKey: .contextName)
        description = try? c.decode(String.self, forKey: .description)
        locationName = try? c.decode(String.self, forKey: .locationName)
        htmlUrl = try? c.decode(String.self, forKey: .htmlUrl)
        assignment = try? c.decode(Assignment.self, forKey: .assignment)
    }
}

struct PlannerItem: Decodable, Identifiable, Hashable {
    struct Thing: Decodable, Hashable { var id: Int?; var title: String?; var dueAt: Date?; var todoDate: Date?; var pointsPossible: Double?; var assignmentId: Int?; var details: String?; var startAt: Date?; var unreadCount: Int? }
    struct Override: Decodable, Hashable { var id: Int?; var markedComplete: Bool?; var dismissed: Bool?; var updatedAt: Date? }
    struct State: Decodable, Hashable { var submitted: Bool?; var graded: Bool?; var missing: Bool?; var excused: Bool?; var late: Bool?; var hasFeedback: Bool?; var needsGrading: Bool? }
    var contextType: String?
    var courseId: Int?
    var groupId: Int?
    var plannableId: Int
    var plannableType: String
    var plannableDate: Date?
    var plannable: Thing?
    var plannerOverride: Override?
    var submissions: State?
    var newActivity: Bool?
    var htmlUrl: String?
    var id: String { "\(plannableType)-\(plannableId)" }
    enum CodingKeys: String, CodingKey { case contextType, courseId, groupId, plannableId, plannableType, plannableDate, plannable, plannerOverride, submissions, newActivity, htmlUrl }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        contextType = try? c.decode(String.self, forKey: .contextType)
        courseId = try? c.decode(Int.self, forKey: .courseId)
        groupId = try? c.decode(Int.self, forKey: .groupId)
        plannableId = try (try? c.decode(Int.self, forKey: .plannableId)) ?? Int(c.decode(String.self, forKey: .plannableId)) ?? 0
        plannableType = try c.decode(String.self, forKey: .plannableType)
        plannableDate = try? c.decode(Date.self, forKey: .plannableDate)
        plannable = try? c.decode(Thing.self, forKey: .plannable)
        plannerOverride = try? c.decode(Override.self, forKey: .plannerOverride)
        // `false` when there is nothing to submit.
        submissions = try? c.decode(State.self, forKey: .submissions)
        newActivity = try? c.decode(Bool.self, forKey: .newActivity)
        htmlUrl = try? c.decode(String.self, forKey: .htmlUrl)
    }
}

struct Conversation: Decodable, Identifiable, Hashable {
    struct Message: Decodable, Identifiable, Hashable {
        var id: Int; var createdAt: Date?; var body: String?; var authorId: Int?; var attachments: [CanvasFile]?; var participatingUserIds: [Int]?; var mediaComment: Media?; var forwardedMessages: [Message]?
    }
    struct Media: Decodable, Hashable { var mediaType: String?; var displayName: String?; var url: String? }
    var id: Int
    var audience: [Int]?
    var subject: String?
    var workflowState: String?
    var lastMessage: String?
    var lastAuthoredMessage: String?
    var lastMessageAt: Date?
    var lastAuthoredMessageAt: Date?
    var messageCount: Int?
    var starred: Bool?
    var participants: [User]?
    var contextName: String?
    var contextCode: String?
    var messages: [Message]?
    var cannotReply: Bool?
    /// "attachments", "media_objects", "last_author".
    var properties: [String]?
}

struct Recipient: Decodable, Identifiable, Hashable {
    var id: String
    var name: String?
    var avatarUrl: String?
    var userCount: Int?
    enum CodingKeys: String, CodingKey { case id, name, avatarUrl, userCount }
    init(id: String, name: String?, userCount: Int? = nil) { self.id = id; self.name = name; self.userCount = userCount }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try (try? c.decode(Int.self, forKey: .id)).map(String.init) ?? c.decode(String.self, forKey: .id)
        name = try? c.decode(String.self, forKey: .name)
        avatarUrl = try? c.decode(String.self, forKey: .avatarUrl)
        userCount = try? c.decode(Int.self, forKey: .userCount)
    }
}

struct StudentGroup: Decodable, Identifiable, Hashable {
    struct Can: Decodable, Hashable { var join: Bool? }
    var id: Int; var name: String?; var courseId: Int?; var membersCount: Int?; var concluded: Bool?; var maxMembership: Int?; var joinLevel: String?; var permissions: Can?; var groupCategoryId: Int?
}
struct Conference: Decodable, Identifiable, Hashable {
    struct Recording: Decodable, Hashable { var title: String?; var playbackUrl: String?; var durationMinutes: Int? }
    var id: Int; var title: String?; var description: String?; var startedAt: Date?; var endedAt: Date?; var joinUrl: String?; var recordings: [Recording]?; var longRunning: Int?
}
struct Conferences: Decodable { var conferences: [Conference] }
struct Notice: Decodable, Identifiable, Hashable { var id: Int; var subject: String?; var message: String?; var icon: String?; var startAt: Date? }
struct Colors: Decodable { var customColors: [String: String]? }
struct Unread: Decodable { var unreadCount: String? }
struct HelpLink: Decodable, Hashable { var text: String?; var url: String?; var subtext: String? }
struct Marked: Decodable, Hashable { var id: Int }
struct Rights: Decodable, Hashable { var createDiscussionTopic: Bool? }
