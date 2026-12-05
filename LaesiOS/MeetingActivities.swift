import ActivityKit
import Foundation

extension MeetingActivity {
    /// Meeting id → start of the meetings that got an activity, so one the user swiped away (or that ended) isn't asked
    /// for again, unless its meeting moves.
    private static let requestedKey = "meetingActivities"

    /// Brings the activities in line with `meetings`: ends the ones for meetings that are gone, over or moved, updates
    /// the rest, and asks for the missing ones. iOS 26 starts each by itself 10 minutes before its meeting; earlier
    /// systems only start one that close. Asking works only while lães is in front, so the meetings get their activities
    /// whenever it's opened; ending and updating work from the background too.
    static func sync(_ meetings: [TodaySnapshot.Meeting], now: Date = .now) async {
        let wanted = ActivityAuthorizationInfo().areActivitiesEnabled ? upcoming(meetings, now: now) : []
        let saved = UserDefaults.standard.dictionary(forKey: requestedKey) as? [String: Double] ?? [:]
        var requested = saved.filter { id, _ in wanted.contains { $0.id == id } }
        for activity in Activity<MeetingAttributes>.activities where activity.activityState != .ended && activity.activityState != .dismissed {
            guard let meeting = wanted.first(where: { $0.id == activity.attributes.meetingID }) else {
                await activity.end(nil, dismissalPolicy: .immediate)
                continue
            }
            if activity.content.state.start != meeting.start {
                await activity.end(nil, dismissalPolicy: .immediate)   // a scheduled start can't be moved: asked for anew below
            } else if activity.content.state != meeting {
                await activity.update(ActivityContent(state: meeting, staleDate: meeting.start))
            }
        }
        for meeting in wanted where requested[meeting.id] != meeting.start.timeIntervalSinceReferenceDate {
            let attributes = MeetingAttributes(meetingID: meeting.id)
            let content = ActivityContent(state: meeting, staleDate: meeting.start)   // stale from the start: "Ends in" then
            let start = meeting.start.addingTimeInterval(-lead)
            var activity: Activity<MeetingAttributes>?
            if start <= now {
                activity = try? Activity.request(attributes: attributes, content: content)
            } else if #available(iOS 26.0, *) {
                let alert = AlertConfiguration(title: "\(meeting.title)", body: "Starts in 10 minutes", sound: .default)
                activity = try? Activity.request(attributes: attributes, content: content, style: .standard, alertConfiguration: alert, start: start)
            }
            if activity != nil { requested[meeting.id] = meeting.start.timeIntervalSinceReferenceDate }
        }
        if requested != saved { UserDefaults.standard.set(requested, forKey: requestedKey) }
    }
}
