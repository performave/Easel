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

    /// "Today, 5:00 PM", "Fri, Apr 3, 11:59 PM", "Thu, Apr 2, midnight". Always with its time.
    var due: String {
        let days = calendar.dateComponents([.day], from: Date.now.midnight, to: dueDay.midnight).day ?? 0
        let when = ", " + (isMidnight ? "midnight" : time)
        switch days {
        case 0: return (isMidnight ? "Tonight" : "Today") + when
        case 1: return "Tomorrow" + when
        case -1: return "Yesterday" + when
        default: return dueShort
        }
    }
    /// "Sat, Jan 2, 11:59 PM", with the year only when it isn't this one or the next few months.
    var dueShort: String {
        let day = dueDay, far = abs(day.timeIntervalSinceNow) > 200 * 86400
        return (far ? day.formatted(.dateTime.month(.abbreviated).day().year()) : day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) + ", " + (isMidnight ? "midnight" : time)
    }
    /// The time work is due, with midnight in words.
    var clockTime: String { isMidnight ? "midnight" : time }
    /// "In 9 days", "Tomorrow", "In 3 hours", "2 days ago".
    var left: String {
        let days = calendar.dateComponents([.day], from: Date.now.midnight, to: dueDay.midnight).day ?? 0, minutes = Int(timeIntervalSinceNow / 60)
        if minutes < 0 { return minutes > -60 ? "\(count(max(1, -minutes), "minute")) ago" : days == 0 ? "\(count(-minutes / 60, "hour")) ago" : days == -1 ? "Yesterday" : "\(-days) days ago" }
        return minutes < 60 ? "In \(count(max(1, minutes), "minute"))" : days == 0 ? "In \(count(minutes / 60, "hour"))" : days == 1 ? "Tomorrow" : "In \(days) days"
    }
    /// A deadline in full, always with its time.
    var dueFull: String { dueDay.formatted(.dateTime.weekday(.wide).month(.wide).day()) + ", " + (isMidnight ? "midnight" : time) }
    /// Any other moment in full: when something opens, starts or was sent.
    var full: String { formatted(.dateTime.weekday(.wide).month(.wide).day()) + ", " + time }
    var ago: String {
        let days = calendar.dateComponents([.day], from: midnight, to: Date.now.midnight).day ?? 0
        if days == 0 { return time }
        if days == 1 { return "Yesterday, \(time)" }
        if days < 7, days > 0 { return formatted(.dateTime.weekday(.abbreviated)) + ", \(time)" }
        return calendar.isDate(self, equalTo: .now, toGranularity: .year) ? formatted(.dateTime.month(.abbreviated).day()) : formatted(.dateTime.month(.abbreviated).day().year())
    }
}

extension Double {
    var points: String { formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) }
}

func count(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n) \(n == 1 ? one : many ?? one + "s")" }
extension String {
    /// "tomorrow, 5:00 PM", for the middle of a line. Weekdays and months keep their capital.
    var lowerDay: String { ["Today", "Tomorrow", "Yesterday"].contains { hasPrefix($0) } ? prefix(1).lowercased() + dropFirst() : self }
}
func count(_ n: Double, _ one: String) -> String { "\(n.points) \(n == 1 ? one : one + "s")" }
