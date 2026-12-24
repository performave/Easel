import SwiftUI

/// How Canvas adds a course up: weighted groups, dropped scores, excused work left out.
enum GradeMath {
    struct Work { var id: Int; var score: Double; var possible: Double }

    /// Keeps the set of scores that gives the best ratio when some may be dropped.
    static func kept(_ all: [Work], _ rules: AssignmentGroup.Rules?) -> (kept: [Work], dropped: Set<Int>) {
        let low = rules?.dropLowest ?? 0, high = rules?.dropHighest ?? 0
        guard low + high > 0 else { return (all, []) }
        let never = Set(rules?.neverDrop ?? []), safe = all.filter { never.contains($0.id) }
        var free = all.filter { !never.contains($0.id) }
        func cut(_ n: Int, best: Bool) {
            let keep = max(free.count - n, safe.isEmpty ? 1 : 0)
            guard keep < free.count else { return }
            if free.allSatisfy({ $0.possible == 0 }) { free = Array(free.sorted { best ? $0.score > $1.score : $0.score < $1.score }.prefix(keep)); return }
            var ratio = 0.0, chosen = free
            for _ in 0..<40 {
                chosen = Array(free.sorted { let a = $0.score - ratio * $0.possible, b = $1.score - ratio * $1.possible; return a == b ? $0.id < $1.id : best ? a > b : a < b }.prefix(keep))
                let whole = chosen + safe, possible = whole.reduce(0) { $0 + $1.possible }
                guard possible > 0 else { break }
                let next = whole.reduce(0) { $0 + $1.score } / possible
                if abs(next - ratio) < 1e-9 { break }
                ratio = next
            }
            free = chosen
        }
        cut(low, best: true); cut(high, best: false)
        let kept = safe + free, ids = Set(kept.map(\.id))
        return (kept, Set(all.map(\.id)).subtracting(ids))
    }

    /// The score on one piece of work that brings the course to a goal, everything else as it stands. Nil when even full marks, or more, won't.
    static func needed(for a: Assignment, goal: Double, _ groups: [AssignmentGroup], weighted: Bool, tries: [Int: Double]) -> (score: Double, reach: Double, best: Double)? {
        guard let p = a.pointsPossible, p > 0 else { return nil }
        func at(_ s: Double) -> Double { total(groups, weighted: weighted, tries: tries.merging([a.id: s]) { $1 }).percent ?? 0 }
        let best = at(p)
        if at(0) >= goal - 0.005 { return (0, at(0), best) }
        guard best >= goal - 0.005 else { return (.infinity, best, best) }
        var low = 0.0, high = p
        for _ in 0..<40 { let mid = (low + high) / 2; if at(mid) >= goal - 0.005 { high = mid } else { low = mid } }
        return ((high * 10).rounded(.up) / 10, goal, best)
    }

    static func total(_ groups: [AssignmentGroup], weighted: Bool, tries: [Int: Double]) -> (percent: Double?, dropped: Set<Int>, byGroup: [Int: (score: Double, possible: Double)]) {
        var dropped: Set<Int> = [], byGroup: [Int: (score: Double, possible: Double)] = [:]
        for g in groups {
            let work: [Work] = (g.assignments ?? []).compactMap { a in
                guard a.omitFromFinalGrade != true, a.gradingType != "not_graded", let p = a.pointsPossible else { return nil }
                if let t = tries[a.id] { return Work(id: a.id, score: t, possible: p) }
                guard let s = a.submission, s.excused != true, let score = s.score, s.workflowState == "graded" else { return nil }
                return Work(id: a.id, score: score, possible: p)
            }
            guard !work.isEmpty else { continue }
            let k = kept(work, g.rules); dropped.formUnion(k.dropped)
            byGroup[g.id] = (k.kept.reduce(0) { $0 + $1.score }, k.kept.reduce(0) { $0 + $1.possible })
        }
        if weighted {
            var sum = 0.0, weight = 0.0
            for g in groups { if let r = byGroup[g.id], r.possible > 0, let w = g.groupWeight { sum += r.score / r.possible * w; weight += w } }
            // Weights short of 100 are scaled up; extra credit past 100 is left alone.
            return (weight > 0 ? sum * 100 / min(weight, 100) : nil, dropped, byGroup)
        }
        let possible = byGroup.values.reduce(0) { $0 + $1.possible }
        return (possible > 0 ? byGroup.values.reduce(0) { $0 + $1.score } / possible * 100 : nil, dropped, byGroup)
    }
}

/// One course's grades. Type over any score to see what it would do to the total.
struct GradeSheet: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    var course: Int
    private var tries: [Int: Double] { get { library.desk.tries(course) } nonmutating set { library.desk.setTries(course, newValue) } }
    @State private var period: Int?
    @State private var zeros = false
    var body: some View {
        let info = library.query(API.course(course)).value ?? library.course(course), groups = library.query(API.assignmentGroups(course, period: period))
        Loaded(groups) { groups in
            let weighted = info?.applyAssignmentGroupWeights ?? groups.contains { ($0.groupWeight ?? 0) > 0 }
            let every = groups.flatMap { $0.assignments ?? [] }.filter { $0.gradingType != "not_graded" && $0.omitFromFinalGrade != true && ($0.pointsPossible ?? 0) > 0 }
            let missing = every.filter { $0.submission?.missing == true && $0.submission?.score == nil }, waiting = every.filter { $0.submission?.score == nil && $0.submission?.missing != true && $0.submission?.excused != true }
            let changed = zeros ? Dictionary(uniqueKeysWithValues: missing.map { ($0.id, 0.0) }).merging(tries) { $1 } : tries
            let sum = GradeMath.total(groups, weighted: weighted, tries: changed), hidden = info?.hideFinalGrades == true, plain = changed.isEmpty
            let real = period == nil ? info?.enrollments?.first?.computedCurrentScore : nil
            let base = GradeMath.total(groups, weighted: weighted, tries: [:]).percent
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        if hidden { Text("\(info?.teachers?.first?.label ?? "Your instructor") keeps the total hidden").font(.geist(15, .medium)).foregroundStyle(Color.ink) } else {
                            let shown = plain ? real ?? sum.percent : sum.percent
                            if !plain { Text("With your changes").foregroundStyle(Color.focus) }
                            Text(shown.map(Self.percent) ?? "No grade yet").font(.geist(26, .medium)).foregroundStyle(plain ? Color.ink : Color.focus).contentTransition(.numericText())
                            if let shown, let letter = plain && period == nil ? info?.enrollments?.first?.computedCurrentGrade ?? nil : info?.enrollments?.first?.computedCurrentGrade == nil ? nil : info?.letter(shown) { Text(letter).font(.geist(18, .medium)).foregroundStyle(plain ? Color.ink : Color.focus) }
                        }
                        Spacer()
                        if !tries.isEmpty { Button("Reset") { withAnimation { tries = [:] } }.buttonStyle(QuietButton(height: 28)) }
                        if let periods = info?.gradingPeriods, !periods.isEmpty {
                            Choice(label: "Period", value: $period, options: [(nil, "All periods")] + periods.map { ($0.id, $0.title ?? "") }).fixedSize()
                        }
                    }
                    if !hidden {
                        HStack(spacing: 12) {
                            Text(plain ? "Graded work only. " + [waiting.isEmpty ? nil : "\(waiting.count) not graded yet", missing.isEmpty ? nil : "\(missing.count) missing"].compactMap { $0 }.joined(separator: ", ") : "Canvas says \((real ?? base).map(Self.percent) ?? "nothing yet").").font(.geist(13)).lineLimit(1)
                            Spacer(minLength: 0)
                            if !missing.isEmpty { Toggle("Count missing as 0", isOn: $zeros.animation()).toggleStyle(.checkbox).font(.geist(13)).foregroundStyle(Color.ink).fixedSize() }
                        }
                        if !plain, let real, let base, abs(real - base) > 0.05 { Text("Easel’s sum comes to \(Self.percent(base)) before your changes, so treat this as an estimate.").font(.geist(13)).fixedSize(horizontal: false, vertical: true) }
                    }
                }.padding(.leading, 18).padding(.trailing, 14).padding(.vertical, 12).hairline(.bottom)
                SectionList {
                    ForEach(groups) { g in
                        if let list = g.assignments, !list.isEmpty {
                            Tray(title: g.name ?? "Assignments") {
                                Text([weighted && (g.groupWeight ?? 0) > 0 ? "\(g.groupWeight!.points)% of grade" : nil, hidden ? nil : sum.byGroup[g.id].flatMap { $0.possible > 0 ? "you have \(Self.percent($0.score / $0.possible * 100))" : nil }].compactMap { $0 }.joined(separator: ", ")).font(.geist(13))
                            } content: {
                            Rows(list.sorted { ($0.dueAt ?? .distantFuture) < ($1.dueAt ?? .distantFuture) }) { a in
                                GradeRow(assignment: a, course: course, dropped: sum.dropped.contains(a.id), notes: notes(a), fixed: hidden, attempt: .init(get: { tries[a.id] }, set: { v in withAnimation { tries[a.id] = v } })) { goal in
                                    GradeMath.needed(for: a, goal: goal, groups, weighted: weighted, tries: changed)
                                } goals: { Self.goals(info) }
                            }
                            }.padding(.bottom, 12)
                        }
                    }
                }
            }
        }
        .task { await library.query(API.course(course)).load(maxAge: 120) }
        .task { await library.query(API.work(course)).load(maxAge: 300) }
    }
    static func percent(_ p: Double) -> String { ((p * 100).rounded() / 100).points + "%" }
    /// The grades worth aiming for: the school's own letters, or round numbers.
    private static func goals(_ c: Course?) -> [(String, Double)] {
        let own = (c?.gradingScheme ?? []).compactMap { r in r.count > 1 ? Double(r[1].text).map { ("\(r[0].text), \(($0 * 100).points)%", $0 * 100) } : nil }.filter { $0.1 >= 60 }
        return own.isEmpty ? [90.0, 80, 70, 60].map { ("\($0.points)%", $0) } : own
    }
    /// What other people said about this work, and whether any of it is new.
    private func notes(_ a: Assignment) -> (some: Bool, new: Bool) {
        let me = library.query(API.me).value?.id
        let said = (library.query(API.work(course)).value?.first { $0.assignmentId == a.id }?.submissionComments ?? []).filter { $0.authorId != me }
        let seen = library.desk.seen("courses/\(course)/\(a.id)")
        return (!said.isEmpty, said.contains { ($0.createdAt ?? .distantPast) > seen ?? .now.addingTimeInterval(-21 * 86400) })
    }
}

private struct GradeRow: View {
    @Environment(Opener.self) private var opener
    var assignment: Assignment, course: Int, dropped: Bool, notes: (some: Bool, new: Bool)
    /// Scores can't be tried where the total is hidden.
    var fixed: Bool
    @Binding var attempt: Double?
    var needed: (Double) -> (score: Double, reach: Double, best: Double)?
    var goals: () -> [(String, Double)]
    @State private var text = ""
    @State private var editing = false
    @State private var asking = false
    @State private var over = false
    @FocusState private var focused: Bool

    /// Quizzes, discussions and tools open as themselves; everything else opens on its own page.
    private var item: Item {
        let a = assignment, c = "courses/\(course)"
        if a.submission?.grade == nil || a.submission?.submissionComments?.isEmpty != false {
            if a.takes("online_quiz"), let q = a.quizId { return .init(kind: .quiz, context: c, ref: String(q), title: a.title) }
            if a.takes("discussion_topic"), let t = a.discussionTopic, !notes.some { return .init(kind: .topic, context: c, ref: String(t.id), title: a.title) }
            if a.takes("external_tool"), let u = a.htmlUrl, !notes.some { return .web(u, a.title) }
        }
        return .init(kind: .submission, context: c, ref: String(a.id), title: a.title)
    }
    private var standing: String? {
        let a = assignment, s = a.submission
        if dropped { return "Dropped, doesn’t count" }
        if s?.excused == true { return "Excused" }
        if s?.missing == true { return "Missing" }
        if s?.workflowState == "pending_review" { return "Part of it isn’t graded yet" }
        if s?.grade != nil || s?.score != nil { return s?.submittedAt.map { (s?.late == true ? "Submitted late " : "Submitted ") + $0.dueShort } }
        if s?.workflowState == "graded" { return "Graded, not released yet" }
        if s?.submittedAt != nil { return s?.late == true ? "Submitted late, not graded yet" : "Submitted, not graded yet" }
        return a.takesNothing ? nil : "Not submitted"
    }
    private var letters: Bool { ["letter_grade", "gpa_scale", "pass_fail"].contains(assignment.gradingType) }

    var body: some View {
        let a = assignment, s = a.submission
        HStack(spacing: 8) {
            Button { opener.open(item) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) { Text(a.title).font(.geist(14, .medium)).foregroundStyle(Color.ink).lineLimit(1); if notes.some { Icon("speech", size: 14, tint: notes.new ? .focus : .second).accessibilityLabel(notes.new ? "New comment" : "Has comments") }; if notes.new { Text("New comment").font(.geist(13, .medium)).foregroundStyle(Color.focus) } }
                    Text([a.dueAt.map { "Due \($0.due.lowerDay)" } ?? "No due date", standing].compactMap { $0 }.joined(separator: ", ")).font(.geist(13)).foregroundStyle(standing == "Missing" ? Color.late : Color.second).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }.buttonStyle(.plain)
            if let p = a.pointsPossible, a.gradingType != "not_graded" {
                if over || asking, !fixed, s?.score == nil, s?.excused != true, p > 0, a.omitFromFinalGrade != true {
                    Button("What do I need?") { asking = true }.buttonStyle(QuietButton(height: 26)).popover(isPresented: $asking, arrowEdge: .bottom) { need(p) }
                }
                if letters, let g = s?.grade { Text(g.sentence).font(.geist(14, .medium)).foregroundStyle(Color.ink) }
                if a.gradingType == "pass_fail", p == 0 { EmptyView() }
                else if editing {
                    TextField("", text: $text, prompt: .quiet("Score")).labelsHidden().accessibilityLabel("Score").textFieldStyle(.plain).multilineTextAlignment(.trailing).focused($focused).frame(width: 56).foregroundStyle(Color.focus)
                        .onSubmit { attempt = Double(text.replacingOccurrences(of: ",", with: ".")); editing = false }.onExitCommand { editing = false }.onChange(of: focused) { if !focused { attempt = Double(text.replacingOccurrences(of: ",", with: ".")) ?? attempt; editing = false } }
                    Text("/ \(p.points)").frame(minWidth: 44, alignment: .leading)
                } else {
                    let mark = Text(attempt?.points ?? s?.score?.points ?? "–").font(.geist(14, attempt != nil ? .medium : .regular)).foregroundStyle(attempt != nil ? Color.focus : Color.ink).padding(.horizontal, 6).frame(minWidth: 40, minHeight: 26, alignment: .trailing)
                    // A box appears only for trying a score, so real grades don't look like something to fill in.
                    if fixed { mark } else {
                        Button { text = (attempt ?? s?.score).map(\.points) ?? ""; editing = true; focused = true } label: { mark.overlay { if attempt != nil || over { RoundedRectangle(cornerRadius: 6).strokeBorder(attempt != nil ? Color.focus.opacity(0.5) : Color.ring) } } }.buttonStyle(.plain).help("Try a score").accessibilityHint("Try a score")
                    }
                    Text("/ \(p.points)").frame(minWidth: 44, alignment: .leading)
                }
            }
            ApartButton { opener.open(item, apart: true) }
        }
        .openMenu(item, opener)
        .padding(.leading, 12).padding(.trailing, 8).frame(minHeight: 50).opacity(dropped ? 0.55 : 1).rowHover().onHover { over = $0 }
    }

    private func need(_ p: Double) -> some View {
        let all = goals(), far = all.filter { needed($0.1)?.score.isInfinite == true }, near = all.filter { needed($0.1)?.score.isInfinite == false }
        return VStack(alignment: .leading, spacing: 8) {
            Text(assignment.title).font(.geist(14, .medium)).foregroundStyle(Color.ink).lineLimit(1)
            if let top = far.first, let best = needed(top.1)?.best { Text("Full marks gets you \(GradeSheet.percent(best))\(near.isEmpty ? "." : ", so the first in reach is:")").foregroundStyle(Color.ink) }
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                ForEach(near, id: \.0) { name, goal in
                    GridRow {
                        Text("For \(name)")
                        if let n = needed(goal) {
                            if n.score == 0 { Text("Already there, even with 0") }
                            else { Button("\(n.score.points) / \(p.points)") { attempt = n.score; asking = false }.buttonStyle(.plain).font(.geist(14, .medium)).foregroundStyle(Color.focus).help("Try this score") }
                        }
                    }
                }
            }
            Text("If everything else stays as it is now.").font(.geist(13))
        }.padding(16).font(.geist()).foregroundStyle(Color.second).frame(minWidth: 280, alignment: .leading)
    }
}

/// Every course's standing in one list.
struct AllGradesView: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    @State private var chosen: Int?
    var body: some View {
        GeometryReader { frame in
            let split = frame.size.width > 760, id = chosen ?? library.active.first?.id
            HStack(spacing: 0) {
                if split || chosen == nil {
                    ScrollView {
                        VStack(spacing: 16) {
                            if !library.active.isEmpty { Tray("Now") { Rows(library.active) { row($0, $0.id == id && split) } } }
                            ForEach(terms, id: \.0) { term, courses in Tray(term) { Rows(courses) { row($0, $0.id == id && split) } } }
                        }.padding(16)
                    }.frame(width: split ? 380 : nil)
                }
                if let id, split || chosen != nil {
                    VStack(spacing: 0) {
                        if !split { HStack { IconButton("chevronLeft", "All grades") { chosen = nil }; Text(library.name("courses/\(id)")).font(.geist(14, .medium)).foregroundStyle(Color.ink); Spacer() }.padding(8) }
                        GradeSheet(course: id).id(id)
                    }.frame(maxWidth: .infinity).cardSurface(10).padding(16)
                }
            }
        }
    }
    private var terms: [(String, [Course])] {
        let groups = Dictionary(grouping: library.past) { $0.term?.name ?? "Earlier" }
        return groups.sorted { ($0.value.compactMap(\.term?.startAt).max() ?? .distantPast, $0.value.map(\.id).max() ?? 0) > ($1.value.compactMap(\.term?.startAt).max() ?? .distantPast, $1.value.map(\.id).max() ?? 0) }.map { ($0.key, $0.value) }
    }
    private func row(_ c: Course, _ on: Bool) -> some View {
        Button { chosen = c.id } label: {
            HStack(spacing: 12) {
                ContextMark(context: "courses/\(c.id)", size: 20)
                Text(library.shortName(c)).foregroundStyle(Color.ink).lineLimit(1)
                Spacer()
                if let e = c.enrollments?.first, c.hideFinalGrades != true, let score = e.computedCurrentScore { if let g = e.computedCurrentGrade { Text(g).font(.geist(14, .medium)).foregroundStyle(Color.ink) }; Text("\(score.points)%").foregroundStyle(Color.ink) } else { Text(c.hideFinalGrades == true ? "Total hidden" : "No grade yet").font(.geist(13)) }
            }.padding(.horizontal, 14).frame(height: 46).background(on ? Color.chosen : .clear).rowHover(radius: 0)
        }.buttonStyle(.plain)
    }
}

/// All courses, by term, with everything the dashboard's cards can do.
struct CoursesView: View {
    @Environment(Library.self) private var library
    @Environment(Opener.self) private var opener
    @State private var find = ""
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Field(prompt: "Find a course", text: $find, icon: "search").frame(maxWidth: 320)
                let all = [("Now", library.active)] + Dictionary(grouping: library.past) { $0.term?.name ?? "Earlier" }.sorted { ($0.value.map(\.id).max() ?? 0) > ($1.value.map(\.id).max() ?? 0) }.map { ($0.key, $0.value) }
                ForEach(all, id: \.0) { term, courses in
                    let shown = courses.filter { find.isEmpty || "\($0.name ?? "") \($0.courseCode ?? "")".localizedCaseInsensitiveContains(find) }
                    if !shown.isEmpty { Tray(term) { Rows(shown) { c in row(c, now: term == "Now") } } }
                }
            }.padding(24).frame(maxWidth: 860).frame(maxWidth: .infinity)
        }
    }
    private func row(_ c: Course, now: Bool) -> some View {
        let context = "courses/\(c.id)"
        return HStack(spacing: 6) {
            Button { opener.go(.workspace(.init(context: context, assignment: nil, title: library.shortName(c)))) } label: {
                HStack(spacing: 12) {
                    ContextMark(context: context, size: 22)
                    VStack(alignment: .leading, spacing: 1) { Text(library.shortName(c)).font(.geist(14, .medium)).foregroundStyle(Color.ink).lineLimit(1); Text((c.teachers ?? []).prefix(3).map(\.label).formatted()).font(.geist(13)).lineLimit(1) }
                    Spacer()
                }.frame(maxHeight: .infinity).contentShape(.rect)
            }.buttonStyle(.plain)
            if now { IconButton(c.isFavorite == true ? "favoriteOn" : "favorite", c.isFavorite == true ? "Remove from sidebar" : "Keep in sidebar") { Task { await library.setStar(c, c.isFavorite != true) } } }
            Menu { CourseMenu(course: c) } label: { Icon("more", size: 17).frame(width: 30, height: 30).contentShape(.rect) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("More for \(library.shortName(c))")
        }.padding(.leading, 14).padding(.trailing, 8).frame(height: 56).rowHover(radius: 0)
    }
}
