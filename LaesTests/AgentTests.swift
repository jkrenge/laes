import Testing
import Foundation
@testable import Laes

@MainActor struct AgentTests {
    let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    let day: TimeInterval = 24 * 60 * 60

    private func shows(firstLaunch: TimeInterval = -2 * 86_400, lastShown: TimeInterval? = nil, never: Bool = false,
                       enabled: Bool = false, lastUsed: TimeInterval? = nil, signedIn: Bool = true) -> Bool {
        AgentReminder.shouldShow(now: now, firstLaunch: now + firstLaunch, lastShown: lastShown.map { now + $0 }, never: never,
                                 enabled: enabled, lastUsed: lastUsed.map { now + $0 }, signedIn: signedIn)
    }

    @Test func reminderRules() {
        #expect(shows())                                          // off, a while after the first launch, never shown
        #expect(!shows(signedIn: false))                          // sample data
        #expect(!shows(never: true))                              // Don't Show Again
        #expect(shows(enabled: true))                             // on, but no tool has connected
        #expect(!shows(enabled: true, lastUsed: -3 * day))        // on and used
        #expect(shows(enabled: false, lastUsed: -3 * day))        // used once, since turned off
        #expect(!shows(firstLaunch: -day + 60))                   // not on the first day
        #expect(shows(firstLaunch: -day))
        #expect(!shows(lastShown: -7 * day + 60))                 // at most weekly
        #expect(shows(lastShown: -7 * day))
    }

    @Test func activitySummaries() {
        let read = MCPServer.activity("list_events", Array(repeating: [String: Any](), count: 12))
        #expect(read.summary == "Read 12 events" && read.title == nil && !read.changed)
        #expect(MCPServer.activity("list_task_lists", [[String: Any]()]).summary == "Read 1 list")
        let created = MCPServer.activity("create_task", ["title": "Call Max"])
        #expect(created.summary == "Created task" && created.title == "Call Max" && created.changed)
        let changed = MCPServer.activity("update_note", ["title": "Standup"])
        #expect(changed.summary == "Changed note" && changed.title == "Standup" && changed.changed)
        #expect(MCPServer.activity("complete_task", ["title": "A"]).changed)
    }

    @Test func promptsAndToolsAreListed() {
        let tools = MCPServer.tools.compactMap { $0["name"] as? String }
        #expect(tools.contains("complete_task") && tools.contains("reopen_task"))
        #expect(MCPServer.prompts.map(\.name) == ["plan_my_week", "prepare_meeting"])
    }
}
