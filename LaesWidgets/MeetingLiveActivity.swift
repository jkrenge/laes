import ActivityKit
import SwiftUI
import WidgetKit

/// A meeting from 10 minutes before until it ends: "Starts in" counting down, then "Ends in" from its start (the content
/// turns stale then), with Join for online meetings. Tapping it opens the meeting.
struct MeetingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MeetingAttributes.self) { context in
            LockScreenMeeting(meeting: context.state, started: context.isStale)
                .widgetURL(DeepLink.event(context.state.id).url)
        } dynamicIsland: { context in
            let meeting = context.state, started = context.isStale
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(meeting.title).font(.headline).lineLimit(2).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Countdown(meeting: meeting, started: started).font(.title3.weight(.semibold)).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(times(meeting)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 8)
                        if let link = meeting.joinURL { JoinButton(link: link) }
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: meeting.joinURL == nil ? "calendar" : "video.fill").foregroundStyle(Color.brandText)
                    .accessibilityLabel(meeting.title)
            } compactTrailing: {
                Countdown(meeting: meeting, started: started, label: false).frame(maxWidth: 52)
            } minimal: {
                Image(systemName: meeting.joinURL == nil ? "calendar" : "video.fill").foregroundStyle(Color.brandText)
                    .accessibilityLabel(meeting.title)
            }
            .widgetURL(DeepLink.event(meeting.id).url)
            .keylineTint(Color.brandText)
        }
    }
}

private func times(_ meeting: TodaySnapshot.Meeting) -> String {
    let range = "\(meeting.start.formatted(date: .omitted, time: .shortened))–\(meeting.end.formatted(date: .omitted, time: .shortened))"
    return [range, meeting.location].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · ")
}

/// Minutes and seconds to the start, or from the start to the end. A label above it only where there is room.
private struct Countdown: View {
    let meeting: TodaySnapshot.Meeting
    let started: Bool
    var label = true

    var body: some View {
        let timer = Text(timerInterval: started ? meeting.start...meeting.end : Date.now...max(meeting.start, .now), countsDown: true)
            .monospacedDigit().multilineTextAlignment(.trailing).foregroundStyle(Color.brandText)
        if label {
            VStack(alignment: .trailing, spacing: 0) {
                Text(started ? "Ends in" : "Starts in").font(.caption).foregroundStyle(.secondary)
                timer
            }
            .accessibilityElement(children: .combine)
        } else {
            timer.accessibilityLabel(started ? "Ends in" : "Starts in")
        }
    }
}

private struct JoinButton: View {
    let link: URL

    var body: some View {
        Link(destination: DeepLink.join(link).url) {
            Label("Join", systemImage: "video.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(Color(red: 0x3D / 255, green: 0x3A / 255, blue: 0xD3 / 255), in: Capsule())   // the solid brand: white text stays readable on the dark island
        }
    }
}

private struct LockScreenMeeting: View {
    let meeting: TodaySnapshot.Meeting
    let started: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(meeting.title).font(.headline).lineLimit(2)
                    Text(times(meeting)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Countdown(meeting: meeting, started: started).font(.title2.weight(.semibold))
            }
            if let link = meeting.joinURL {
                JoinButton(link: link)
            }
        }
        .padding(16)
    }
}

#Preview("Lock Screen", as: .content, using: MeetingAttributes(meetingID: "1")) {
    MeetingLiveActivity()
} contentStates: {
    TodaySnapshot.Meeting(id: "1", title: "Weekly sync", start: .now.addingTimeInterval(540), end: .now.addingTimeInterval(3240),
                          location: "Microsoft Teams Meeting", joinURL: URL(string: "https://teams.microsoft.com/l/meetup-join/1"))
    TodaySnapshot.Meeting(id: "1", title: "Budget review", start: .now.addingTimeInterval(540), end: .now.addingTimeInterval(3240), location: "Room 2.14")
}
