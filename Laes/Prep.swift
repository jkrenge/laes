import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// Meeting prep: a short briefing for one meeting, written on this device from what Ask's search finds about it.

/// Words too common in meeting titles to search for.
private let prepCommonWords: Set<String> = [
    "meeting", "weekly", "daily", "monthly", "sync", "call", "check", "catch", "update", "standup", "team", "with",
    "and", "the", "for", "jour", "fixe", "und", "mit", "der", "die", "das", "für",
]

/// The meeting's title words, without common ones, and its attendees' names.
func prepKeywords(_ event: CalendarEvent) -> [String] {
    let title = event.title.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        .filter { $0.count > 2 && !prepCommonWords.contains($0.lowercased()) }
    return title + event.attendees.prefix(8)
}

/// What a briefing is written from, best first: the meeting's own notes, the newest two of earlier meetings with its
/// title, then notes and open to-dos that mention its title words or attendees. Only from `sources`, which are visible.
func prepItems(for event: CalendarEvent, in sources: AskSources, now: Date) -> [AskItem] {
    func item(_ note: Note, _ label: String) -> AskItem {
        askItem(NoteHit(note: note, score: 0, snippet: askText(note)), label: label, now: now)
    }
    func held(_ note: Note) -> Date { note.eventStart ?? note.modified }
    let linked = sources.notes.filter { $0.eventID == event.id }.map { item($0, "Note for this meeting") }
    let earlier = sources.notes
        .filter { $0.eventID != nil && $0.eventID != event.id && held($0) < event.start
            && $0.meta("event_title")?.caseInsensitiveCompare(event.title) == .orderedSame }
        .sorted { held($0) > held($1) }.prefix(2)
        .map { item($0, "Note from this meeting on " + askDay(held($0), now: now)) }
    let found = askRetrieve(AskPlan(keywords: prepKeywords(event), kinds: [.tasks, .notes]),
                            in: AskSources(tasks: sources.tasks, notes: sources.notes), now: now)
    var seen = Set<String>()
    return (linked + earlier + found).filter { seen.insert($0.hit.id).inserted }
}

extension AskModel {
    /// Writes a briefing for `event`; without anything relevant, says so without asking the model.
    func prepare(_ event: CalendarEvent, from sources: AskSources, now: Date = .now) {
        begin(event.title, nothing: "No notes or to-dos relate to this meeting yet.") { found, text in
            let items = prepItems(for: event, in: sources, now: now)
            guard !items.isEmpty else { return [] }
            #if canImport(FoundationModels)
            if #available(macOS 26.0, iOS 26.0, *) {
                let model = SystemLanguageModel.default
                let packed = askPack(items, tokens: model.contextSize - 1200, long: 1500)   // room for instructions and answer
                found(packed.items)
                let session = LanguageModelSession(model: model, instructions: """
                    Prepare the user for this meeting using only the numbered items: what was decided or left open last time, \
                    open to-dos that relate, and up to three points to raise. If there is nothing relevant, say so in one sentence.
                    \(askWritingRules)
                    """)
                let with = event.attendees.isEmpty ? "" : " with " + event.attendees.prefix(8).joined(separator: ", ")
                let prompt = "Today is \(askToday(now)).\n\nMeeting: \(event.title), \(askDay(event.start, time: true, now: now))\(with)\n\nItems:\n\(packed.text)"
                for try await snapshot in session.streamResponse(to: prompt) { text(snapshot.content) }
                return packed.items
            }
            #endif
            throw CancellationError()   // not reached: Prepare isn't offered without the model
        }
    }
}
