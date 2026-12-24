import SwiftUI

/// What each part is worth, the level reached, and why.
struct RubricList: View {
    var rubric: [Rubric], marks: [String: Submission.Mark]?
    var body: some View {
        VStack(spacing: 0) {
            ForEach(rubric) { r in
                let mark = marks?[r.id], whole = r.points ?? 0
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(r.description ?? "").font(.geist(14, .medium)).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if let got = mark?.points {
                            if got < whole { Text("-\((whole - got).points)").font(.geist(14, .medium)).foregroundStyle(Color.soon).accessibilityLabel("\((whole - got).points) lost") }
                            Text("\(got.points) / \(whole.points)").font(.geist(14, .medium)).foregroundStyle(Color.ink)
                        } else { Text(count(whole, "point")).font(.geist(14, .medium)).foregroundStyle(Color.ink) }
                    }
                    if let d = r.longDescription?.plain, !d.isEmpty { Text(d).fixedSize(horizontal: false, vertical: true) }
                    if let c = mark?.comments, !c.isEmpty { Text(c).foregroundStyle(Color.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                    if let levels = r.ratings, !levels.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8, alignment: .topLeading)], alignment: .leading, spacing: 8) {
                            ForEach(levels, id: \.self) { level in
                                let on = mark != nil && (mark?.ratingId == level.id || (mark?.ratingId == nil && mark?.points == level.points))
                                VStack(alignment: .leading, spacing: 1) {
                                    HStack(spacing: 5) { Text((level.points ?? 0).points + "  " + (level.description ?? "")).font(.geist(13, .medium)).foregroundStyle(Color.ink); if on { Icon("check", size: 13).foregroundStyle(Color.done) } }
                                    if let d = level.longDescription?.plain, !d.isEmpty { Text(d).font(.geist(13)) }
                                }
                                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 10).padding(.vertical, 7).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .background(on ? Color.done.opacity(0.13) : Color.ink.opacity(0.055), in: .rect(cornerRadius: 8))
                                .accessibilityElement(children: .combine).accessibilityValue(on ? "Your level" : "")
                            }
                        }
                    }
                }.padding(.vertical, 14).overlay(alignment: .top) { if r.id != rubric.first?.id { Color.hairline.frame(height: 1) } }
            }
        }
    }
    static func total(_ rubric: [Rubric]) -> String { count(rubric.reduce(0) { $0 + ($1.points ?? 0) }, "point") }
}

/// The rubric beside whatever is being written.
struct RubricDoc: View {
    @Environment(Library.self) private var library
    var item: Item
    var body: some View {
        Loaded(library.query(API.assignment(item.course ?? 0, item.number))) { a in
            ScrollView { Part(title: "Rubric") { Text(RubricList.total(a.rubric ?? [])) } content: { RubricList(rubric: a.rubric ?? [], marks: library.query(API.submission(item.course ?? 0, item.number)).value?.rubricAssessment) }.padding(24).frame(maxWidth: 720) }
        }
    }
}
