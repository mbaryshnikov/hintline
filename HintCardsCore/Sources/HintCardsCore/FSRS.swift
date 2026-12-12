import Foundation

/// FSRS-5 scheduler (Free Spaced Repetition Scheduler, open-spaced-repetition), default parameters.
/// Ratings: 1 Again · 2 Hard · 3 Good · 4 Easy.
public struct FSRS: Sendable {
    public var w: [Double] = [0.40255, 1.18385, 3.173, 15.69105, 7.1949, 0.5345, 1.4604, 0.0046, 1.54575,
                              0.1192, 1.01925, 1.9395, 0.11, 0.29605, 2.2698, 0.2315, 2.9898, 0.51655, 0.6621]
    /// Desired probability of remembering at review time (0.85 easy · 0.90 normal · 0.93 intensive).
    public var retention: Double = 0.9
    public var maximumInterval: Double = 36500

    static let decay = -0.5
    static let factor = 19.0 / 81.0   // so that R(S, S) = 0.9

    public init(retention: Double = 0.9) { self.retention = retention }

    /// Probability of recall after `days` with stability `s`.
    public func retrievability(days: Double, stability s: Double) -> Double {
        guard s > 0 else { return 0 }
        return pow(1 + Self.factor * max(0, days) / s, Self.decay)
    }

    /// Interval in days for the desired retention.
    public func interval(stability s: Double) -> Double {
        let i = s / Self.factor * (pow(retention, 1 / Self.decay) - 1)
        return min(max(1, i.rounded()), maximumInterval)
    }

    func initialDifficulty(_ g: Int) -> Double {
        clampD(w[4] - exp(w[5] * Double(g - 1)) + 1)
    }

    func nextDifficulty(_ d: Double, _ g: Int) -> Double {
        let delta = -w[6] * Double(g - 3)
        let damped = d + delta * (10 - d) / 9
        return clampD(w[7] * initialDifficulty(4) + (1 - w[7]) * damped)
    }

    func clampD(_ d: Double) -> Double { min(max(d, 1), 10) }

    func recallStability(d: Double, s: Double, r: Double, g: Int) -> Double {
        let hard = g == 2 ? w[15] : 1
        let easy = g == 4 ? w[16] : 1
        return s * (1 + exp(w[8]) * (11 - d) * pow(s, -w[9]) * (exp(w[10] * (1 - r)) - 1) * hard * easy)
    }

    func forgetStability(d: Double, s: Double, r: Double) -> Double {
        let f = w[11] * pow(d, -w[12]) * (pow(s + 1, w[13]) - 1) * exp(w[14] * (1 - r))
        return min(f, s)
    }

    func shortTermStability(s: Double, g: Int) -> Double {
        s * exp(w[17] * (Double(g - 3) + w[18]))
    }

    /// New state after answering `g` at `now`.
    public func next(_ p: CardProgress, rating g: Int, now: Date = Date()) -> CardProgress {
        var n = p
        n.reps += 1
        n.lastReview = now
        let minute: TimeInterval = 60, day: TimeInterval = 86_400

        switch p.state {
        case .new:
            n.difficulty = initialDifficulty(g)
            n.stability = max(0.1, w[g - 1])
            switch g {
            case 1: n.state = .learning; n.due = now + 1 * minute
            case 2: n.state = .learning; n.due = now + 5 * minute
            case 3: n.state = .learning; n.due = now + 10 * minute
            default: n.state = .review; n.due = now + interval(stability: n.stability) * day
            }

        case .learning, .relearning:
            n.stability = max(0.1, shortTermStability(s: p.stability, g: g))
            n.difficulty = nextDifficulty(p.difficulty, g)
            switch g {
            case 1: n.due = now + 1 * minute
            case 2: n.due = now + 5 * minute
            default:
                n.state = .review
                let days = interval(stability: n.stability)
                n.due = now + (g == 4 ? max(days, 2) : days) * day
            }

        case .review:
            let elapsed = (p.lastReview.map { now.timeIntervalSince($0) } ?? 0) / day
            if elapsed < 1 {
                // second look on the same day: only a small short-term adjustment
                n.stability = max(0.1, shortTermStability(s: p.stability, g: g))
            } else {
                let r = retrievability(days: elapsed, stability: p.stability)
                n.stability = g == 1
                    ? max(0.1, forgetStability(d: p.difficulty, s: p.stability, r: r))
                    : recallStability(d: p.difficulty, s: p.stability, r: r, g: g)
            }
            n.difficulty = nextDifficulty(p.difficulty, g)
            if g == 1 {
                n.state = .relearning
                n.lapses += 1
                n.due = now + 5 * minute
            } else {
                var days = interval(stability: n.stability)
                // keep Hard ≤ Good ≤ Easy in days
                if g == 2 { days = min(days, interval(stability: recallStability(d: p.difficulty, s: p.stability,
                    r: retrievability(days: max(elapsed, 0), stability: p.stability), g: 3))) }
                if g == 4 { days = max(days, interval(stability: n.stability) + 1) }
                n.due = now + days * day
            }
        }
        return n
    }

    /// Short label of the next interval for a rating ("<1 мин", "10 мин", "3 дн", "2 мес").
    public func preview(_ p: CardProgress, rating g: Int, now: Date = Date()) -> String {
        let seconds = next(p, rating: g, now: now).due.timeIntervalSince(now)
        return Self.label(seconds)
    }

    public static func label(_ seconds: TimeInterval) -> String {
        let m = seconds / 60
        if m < 1.5 { return L("cards.1_min") }
        if m < 60 { return L("cards.min", Int(m.rounded())) }
        let h = m / 60
        if h < 24 { return L("cards.h", Int(h.rounded())) }
        let d = h / 24
        if d < 31 { return L("cards.d", Int(d.rounded())) }
        if d < 365 { return String(format: L("cards.mo"), d / 30).replacingOccurrences(of: ".0 ", with: " ") }
        return String(format: L("cards.y"), d / 365)
    }
}
