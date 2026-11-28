import Foundation
import UserNotifications
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A notification five minutes before each meeting that has notes. Tapping it opens the first note; one with a
/// meeting link has a Join button.
final class NoteReminders: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NoteReminders()
    static let lead: TimeInterval = 5 * 60
    nonisolated static let joinCategory = "meeting-join", joinAction = "join"
    var open: ((String) -> Void)?

    func start(open: @escaping (String) -> Void) {
        self.open = open
        UNUserNotificationCenter.current().delegate = self
        // iOS opens a link only from the front, so there Join brings the app forward first; the Mac opens it from behind.
        #if os(macOS)
        let options: UNNotificationActionOptions = []
        #else
        let options: UNNotificationActionOptions = [.foreground]
        #endif
        UNUserNotificationCenter.current().setNotificationCategories([UNNotificationCategory(
            identifier: Self.joinCategory, actions: [UNNotificationAction(identifier: Self.joinAction, title: "Join", options: options)],
            intentIdentifiers: [])])
    }

    /// A meeting's reminder. Only web links are joined, as everywhere in the app.
    static func content(for event: CalendarEvent, notes: [Note]) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = event.title
        content.body = "Starts in 5 minutes. Your notes: " + notes.map(\.title).joined(separator: ", ")
        content.sound = .default
        content.userInfo = ["note": notes[0].name]
        if let url = event.joinURL, url.scheme == "https" {
            content.categoryIdentifier = joinCategory
            content.userInfo["join"] = url.absoluteString
        }
        return content
    }

    /// The meetings that have notes, taken from the notes themselves: each knows its meeting's id, title and start, so
    /// meetings outside the weeks on screen get their reminder too (one an AI tool wrote notes for, say). A loaded
    /// meeting's current time and title win, in case it moved; one that was cancelled or declined gets none.
    static func meetings(for notes: [Note], loaded events: [CalendarEvent]) -> [(event: CalendarEvent, notes: [Note])] {
        Dictionary(grouping: notes.filter { $0.eventID != nil }, by: { $0.eventID! }).compactMap { id, notes in
            if let event = events.first(where: { $0.id == id }) {
                return event.isCancelled || event.response == .declined ? nil : (event, notes)
            }
            guard let start = notes.compactMap(\.eventStart).first else { return nil }
            let title = notes.compactMap { $0.meta("event_title") }.first ?? "Meeting"
            return (CalendarEvent(id: id, title: title, start: start, end: start), notes)
        }
    }

    /// Replaces all scheduled reminders. Asks for permission the first time there is something to remind of.
    func schedule(_ meetings: [(event: CalendarEvent, notes: [Note])]) async {
        let center = UNUserNotificationCenter.current()
        let ours = await center.pendingNotificationRequests().map(\.identifier).filter { !$0.hasPrefix(TodoAlerts.prefix) }
        center.removePendingNotificationRequests(withIdentifiers: ours)
        // iOS keeps at most 64 pending notifications; the next sync schedules the ones after these.
        let upcoming = meetings.filter { $0.event.start.addingTimeInterval(-Self.lead) > .now && !$0.notes.isEmpty }
            .sorted { $0.event.start < $1.event.start }.prefix(30)
        guard !upcoming.isEmpty, (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) == true else { return }
        for (event, notes) in upcoming {
            let content = Self.content(for: event, notes: notes)
            let at = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: event.start.addingTimeInterval(-Self.lead))
            try? await center.add(UNNotificationRequest(identifier: event.id, content: content,
                                                        trigger: UNCalendarNotificationTrigger(dateMatching: at, repeats: false)))
        }
    }

    // Shown even while the app is in front: that is where it usually is before a meeting. The midnight badge
    // updates have no text to show.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        notification.request.content.title.isEmpty ? [.badge] : [.banner, .sound, .badge]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        if response.actionIdentifier == Self.joinAction {
            guard let link = info["join"] as? String, let url = URL(string: link), url.scheme == "https" else { return }
            await MainActor.run {
                #if os(macOS)
                _ = NSWorkspace.shared.open(url)
                #else
                UIApplication.shared.open(url)
                #endif
            }
            return
        }
        guard let name = info["note"] as? String else { return }
        await MainActor.run { open?(name) }
    }
}
