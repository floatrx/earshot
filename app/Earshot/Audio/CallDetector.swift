import Foundation

/// Decides when a call starts and ends from snapshots of audio processes (pure; a 2 s poller feeds it).
enum CallDetector {
    /// Whitelisted call apps: base bundle id → display name. Matched by case-insensitive prefix,
    /// so helper processes count (Arc's helpers report `company.thebrowser.browser.helper`).
    static let apps: [(base: String, name: String)] = [
        ("us.zoom.xos", "Zoom"), ("com.google.Chrome", "Chrome"), ("company.thebrowser.Browser", "Arc"),
        ("com.apple.Safari", "Safari"), ("ru.keepcoder.Telegram", "Telegram"), ("org.telegram.desktop", "Telegram"),
        ("com.tinyspeck.slackmacgap", "Slack"), ("com.microsoft.teams2", "Teams"), ("com.apple.FaceTime", "FaceTime"),
    ]
    static let endAfter: TimeInterval = 60

    enum Event: Equatable { case callStarted(String), callEnded(String) }

    struct Session: Equatable {
        var lastInputAt: Date
        var muted = false
    }

    struct State: Equatable {
        var sessions: [String: Session] = [:]
        /// «Не зараз»: no more prompts until this call ends.
        mutating func dismiss(_ base: String) { sessions[base]?.muted = true }
    }

    static func base(for bundleID: String) -> String? {
        let id = bundleID.lowercased()
        return apps.first { id.hasPrefix($0.base.lowercased()) }?.base
    }

    static func appName(for base: String) -> String { apps.first { $0.base == base }?.name ?? base }

    static func evaluate(snapshot: [AudioProcess], state: State, now: Date,
                         ownPid: pid_t) -> (State, [Event]) {
        var next = state
        var events: [Event] = []
        let reading = Set(snapshot.filter { $0.pid != ownPid && $0.isRunningInput }.compactMap { base(for: $0.bundleID) })
        for b in reading.sorted() {
            if next.sessions[b] == nil {
                next.sessions[b] = Session(lastInputAt: now)
                events.append(.callStarted(b))
            } else {
                next.sessions[b]?.lastInputAt = now
            }
        }
        for (b, s) in next.sessions.sorted(by: { $0.key < $1.key }) where !reading.contains(b) {
            if now.timeIntervalSince(s.lastInputAt) > endAfter {
                next.sessions[b] = nil
                events.append(.callEnded(b))
            }
        }
        return (next, events)
    }
}
