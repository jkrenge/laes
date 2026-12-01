import BoringKit
import Foundation

/// Crash reports, usage counts and feedback go to lães's own server (BoringKit, a Cloudflare Worker).
/// Nothing from the calendar, tasks or notes ever does: events carry fixed names and numbers only.
enum Reporting {
    // Installed versions keep calling this address, so it can't move once a release is out.
    static let api = URL(string: "https://api.laesapp.com")!

    /// First thing at launch: anything that crashes before it goes unseen.
    static func start() {
        guard !Keychain.isTesting else { return }   // no crash handler or counts from test runs
        BoringKit.start(api: api)
        Aptabase.shared.trackEvent("app_opened")
        Task { await FeedbackInbox.shared.check() }
    }

    /// An error the app didn't expect. Microsoft's messages can name people and items,
    /// so only the kind of error and the HTTP status go out, never the message.
    static func failed(_ what: String, _ error: Error) {
        Aptabase.shared.trackEvent("\(what)_failed", with: [
            "type": String(describing: type(of: error)),
            "status": (error as? GraphError)?.status ?? 0,
        ])
    }
}

/// Feedback sent from this device and the developer's replies. Settings › Feedback shows both, and the gear
/// carries a dot while a reply is unread.
@Observable final class FeedbackInbox {
    static let shared = FeedbackInbox()
    struct Sent: Codable, Hashable { let message: String; let date: Date }
    struct Entry: Identifiable { let id: String; let message: String; let date: Date?; let reply: String?; let isNew: Bool }

    private(set) var unread = false
    private(set) var replies: [FeedbackReply] = []
    // The server only returns feedback that has a reply, so what was sent is kept here too.
    private(set) var sent: [Sent] = (UserDefaults.standard.data(forKey: "feedbackSent")).flatMap { try? JSONDecoder().decode([Sent].self, from: $0) } ?? []

    /// Newest first: what was sent here, with its reply if there is one, then replies to feedback sent before this version.
    var entries: [Entry] { Self.entries(sent: sent, replies: replies) }

    static func entries(sent: [Sent], replies: [FeedbackReply]) -> [Entry] {
        var left = replies
        let mine = sent.enumerated().reversed().map { index, sent in
            let reply = left.firstIndex { $0.message == sent.message }.map { left.remove(at: $0) }
            return Entry(id: "sent\(index)", message: sent.message, date: sent.date, reply: reply?.reply, isNew: reply?.isNew ?? false)
        }
        return mine + left.map { Entry(id: "reply\($0.id)", message: $0.message, date: nil, reply: $0.reply, isNew: $0.isNew) }
    }

    /// Learned from the launch ping; costs no request.
    func check() async { unread = await BoringKit.hasUnreadReply() }

    /// Fetches the replies and marks them read.
    func load() async {
        replies = await BoringKit.feedbackReplies()
        unread = false
    }

    func send(_ message: String) async -> Bool {
        guard await BoringKit.sendFeedback(message) else { return false }
        sent.append(Sent(message: message, date: .now))
        UserDefaults.standard.set(try? JSONEncoder().encode(sent), forKey: "feedbackSent")
        return true
    }
}
