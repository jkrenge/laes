import BoringKit
import Foundation
import Testing
@testable import Laes

struct FeedbackInboxTests {
    @Test func sentFeedbackGetsItsReplyAndOlderRepliesStay() throws {
        let json = #"[{"id":2,"message":"Dark mode?","reply":"Coming in 1.1","repliedAt":"2026-11-30 10:00:00"},{"id":1,"message":"From an old version","reply":"Thanks!","repliedAt":"2026-11-29 09:00:00"}]"#
        let replies = try JSONDecoder().decode([FeedbackReply].self, from: Data(json.utf8))
        let sent = [FeedbackInbox.Sent(message: "Dark mode?", date: .distantPast), FeedbackInbox.Sent(message: "Love it", date: .now)]
        let entries = FeedbackInbox.entries(sent: sent, replies: replies)
        #expect(entries.map(\.message) == ["Love it", "Dark mode?", "From an old version"])
        #expect(entries.map(\.reply) == [nil, "Coming in 1.1", "Thanks!"])
    }
}
