import Foundation

/// Client-side requests-per-minute limiter, kept separately for every model
/// (Google AI Studio counts limits per model). Also remembers models that answered 429,
/// so they are not asked again until their pause is over — for a daily quota that is
/// midnight Pacific time. Pauses survive a restart of the app.
actor RateLimiter {
    static let shared = RateLimiter()

    private var sent: [String: [Date]] = [:]
    private var blockedUntil: [String: Date]
    private static let storeKey = "rateLimitBlockedUntil"

    init() {
        let raw = UserDefaults.standard.dictionary(forKey: Self.storeKey) as? [String: Double] ?? [:]
        let now = Date()
        blockedUntil = raw.mapValues { Date(timeIntervalSince1970: $0) }.filter { $0.value > now }
    }

    /// Seconds to wait before `model` may be called again (0 = right now).
    func waitTime(for model: String, rpm: Int) -> TimeInterval {
        let now = Date()
        var wait: TimeInterval = 0
        if let until = blockedUntil[model], until > now {
            wait = until.timeIntervalSince(now)
        }
        if rpm > 0 {
            let recent = (sent[model] ?? []).filter { now.timeIntervalSince($0) < 60 }
            sent[model] = recent
            if recent.count >= rpm, let oldest = recent.first {
                wait = max(wait, 60 - now.timeIntervalSince(oldest) + 1)
            }
        }
        return wait
    }

    func record(_ model: String) {
        sent[model, default: []].append(Date())
    }

    func block(_ model: String, until date: Date) {
        if let current = blockedUntil[model], current > date { return }
        blockedUntil[model] = date
        persist()
    }

    /// "https://api.groq.com/openai/v1#model" (a further service) → "api.groq.com · model".
    nonisolated static func displayName(_ key: String) -> String {
        guard let hash = key.lastIndex(of: "#") else { return key }
        let host = URL(string: String(key[..<hash]))?.host ?? String(key[..<hash])
        return host + " · " + key[key.index(after: hash)...]
    }

    func clearPauses() {
        blockedUntil = [:]
        persist()
    }

    private func persist() {
        let raw = blockedUntil.mapValues { $0.timeIntervalSince1970 }
        UserDefaults.standard.set(raw, forKey: Self.storeKey)
    }

    /// Next midnight in Pacific time, when Google resets daily (RPD) quotas.
    static func nextPacificMidnight() -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        let next = cal.nextDate(after: Date(), matching: DateComponents(hour: 0, minute: 0),
                                matchingPolicy: .nextTime) ?? Date().addingTimeInterval(3600)
        return next.addingTimeInterval(60)
    }
}
