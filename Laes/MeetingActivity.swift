import Foundation
#if os(iOS)
import ActivityKit
#endif

/// The Live Activity for the next meetings: from 10 minutes before each until it ends, on the Lock Screen and in the
/// Dynamic Island, with a countdown and Join. Fed by the widgets' snapshot, so a hidden private group stays hidden.
/// Compiled into the apps and the widgets; the Mac uses only `upcoming`.
enum MeetingActivity {
    static let lead: TimeInterval = 10 * 60
    static let limit = 4   // scheduled at a time; each later sync schedules the ones after

    /// Timed meetings that haven't ended, earliest first.
    static func upcoming(_ meetings: [TodaySnapshot.Meeting], now: Date) -> [TodaySnapshot.Meeting] {
        Array(meetings.filter { !$0.isAllDay && $0.end > now }.sorted { ($0.start, $0.title) < ($1.start, $1.title) }.prefix(limit))
    }
}

#if os(iOS)
/// One meeting's activity; its content is the meeting itself, so a moved or renamed meeting gets a new one.
nonisolated struct MeetingAttributes: ActivityAttributes {
    typealias ContentState = TodaySnapshot.Meeting
    var meetingID: String
}
#endif
