import SwiftUI

extension Date {
    private var calendar: Calendar { .current }
    var time: String { formatted(date: .omitted, time: .shortened) }
    private var clock: (Int, Int) { let c = calendar.dateComponents([.hour, .minute], from: self); return (c.hour ?? 0, c.minute ?? 0) }
    /// 11:59 PM, the end of the day it is on.
    var endsDay: Bool { clock == (23, 59) }
    /// 12:00 AM. Due then means the night before, which is the day people have to plan for.
    var isMidnight: Bool { clock == (0, 0) }
    /// The day a deadline has to be met on.
    var dueDay: Date { isMidnight ? addingTimeInterval(-60) : self }

    /// "Today, 5:00 PM", "Fri, April 3", "Thu, midnight". Lists leave out the time only when it is the end of that day.
    var due: String {
        let day = dueDay, days = calendar.dateComponents([.day], from: Date.now.midnight, to: day.midnight).day ?? 0
        let when = endsDay ? "" : ", " + (isMidnight ? "midnight" : time)
        switch days {
        case 0: return (isMidnight ? "Tonight" : "Today") + when
        case 1: return "Tomorrow" + when
        case -1: return "Yesterday" + when
        case 2...6: return day.formatted(.dateTime.weekday(.abbreviated)) + when
        default: return abs(days) < 150 ? day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) + when : day.formatted(.dateTime.month(.abbreviated).day().year())
        }
    }
    /// A deadline in full, always with its time.
    var dueFull: String { dueDay.formatted(.dateTime.weekday(.wide).month(.wide).day()) + ", " + (isMidnight ? "midnight" : time) }
    /// Any other moment in full: when something opens, starts or was sent.
    var full: String { formatted(.dateTime.weekday(.wide).month(.wide).day()) + ", " + time }
    var ago: String {
        let days = calendar.dateComponents([.day], from: midnight, to: Date.now.midnight).day ?? 0
        if days == 0 { return time }
        if days == 1 { return "Yesterday" }
        if days < 7, days > 0 { return formatted(.dateTime.weekday(.wide)) }
        return calendar.isDate(self, equalTo: .now, toGranularity: .year) ? formatted(.dateTime.month(.abbreviated).day()) : formatted(.dateTime.month(.abbreviated).day().year())
    }
}

extension Double {
    var points: String { formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) }
}

func count(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n) \(n == 1 ? one : many ?? one + "s")" }
