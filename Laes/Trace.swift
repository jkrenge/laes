import Foundation
import os

/// Local timings, to find what's slow: a signpost per measurement for Instruments (os_signpost, category "perf")
/// and a log line with the milliseconds. Nothing leaves the device. Watch them live with
///   log stream --level debug --predicate 'subsystem == "app.laes.Laes" && category == "perf"'
/// Measurements over 100 ms are logged as SLOW at notice level, so they're also kept in the system log.
nonisolated enum Trace {
    static let signposter = OSSignposter(subsystem: "app.laes.Laes", category: "perf")
    static let log = Logger(subsystem: "app.laes.Laes", category: "perf")

    /// A change on screen: from now until the main thread is free again, by when SwiftUI has laid out and drawn it.
    @MainActor static func ui(_ name: StaticString, _ detail: String = "") {
        let span = Span(name, detail)
        DispatchQueue.main.async { span.end() }
    }

    static func measure<T>(_ name: StaticString, _ detail: String = "", _ work: () throws -> T) rethrows -> T {
        let span = Span(name, detail)
        defer { span.end() }
        return try work()
    }

    static func measure<T>(_ name: StaticString, _ detail: String = "", _ work: () async throws -> T) async rethrows -> T {
        let span = Span(name, detail)
        defer { span.end() }
        return try await work()
    }

    /// One measurement; `detail` is a fixed label (a view's or operation's name), never the user's data.
    struct Span: Sendable {
        let name: StaticString
        let detail: String
        let start = ContinuousClock.now
        let state: OSSignpostIntervalState

        init(_ name: StaticString, _ detail: String = "") {
            (self.name, self.detail) = (name, detail)
            state = Trace.signposter.beginInterval(name, id: Trace.signposter.makeSignpostID(), "\(detail, privacy: .public)")
        }

        func end() {
            Trace.signposter.endInterval(name, state)
            let ms = Double((ContinuousClock.now - start) / .microseconds(1)) / 1000
            let what = detail.isEmpty ? "\(name)" : "\(name) · \(detail)"
            if ms > 100 {
                Trace.log.notice("SLOW \(what, privacy: .public): \(ms, format: .fixed(precision: 1)) ms")
            } else {
                Trace.log.debug("\(what, privacy: .public): \(ms, format: .fixed(precision: 1)) ms")
            }
        }
    }
}
