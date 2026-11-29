import Foundation

struct Walk: Identifiable {
    let id: String
    let start: Date
    let end: Date
    let distanceMeters: Double?   // nil when distance wasn't tracked
    let note: String
    let photoURLs: [String]

    var duration: TimeInterval { end.timeIntervalSince(start) }

    var miles: Double? { distanceMeters.map { $0 / Metric.metersPerMile } }
}

/// A thing a challenge can track. A challenge tracks one or more of these.
enum Metric: String, CaseIterable, Identifiable {
    case miles      // distance walked, in miles (US)
    case walks      // number of walks logged
    case photos     // number of photos uploaded

    var id: String { rawValue }

    static let metersPerMile = 1609.344

    var label: String {
        switch self {
        case .miles:  return "Miles walked"
        case .walks:  return "Walks logged"
        case .photos: return "Photos uploaded"
        }
    }

    /// Short unit shown next to a number on a leaderboard.
    var unit: String {
        switch self {
        case .miles:  return "mi"
        case .walks:  return "walks"
        case .photos: return "photos"
        }
    }

    func scoreText(_ value: Double) -> String {
        switch self {
        case .miles:  return String(format: "%.2f mi", value)
        default:      return "\(Int(value)) \(unit)"
        }
    }

    /// A single walk's contribution to this metric.
    func value(distanceMeters: Double?, photoCount: Int) -> Double {
        switch self {
        case .miles:  return (distanceMeters ?? 0) / Metric.metersPerMile
        case .walks:  return 1
        case .photos: return Double(photoCount)
        }
    }
}

/// A RABYCollab challenge users can enroll in. Created and edited by admins,
/// either in the app (admin-only screens) or in the Firestore console.
struct Challenge: Identifiable {
    let id: String
    let title: String
    let summary: String
    let startDate: Date
    let endDate: Date
    let metrics: [Metric]       // what this challenge tracks (one or more)
    let hasLeaderboard: Bool    // admin chooses whether to rank participants
    let rankMetric: Metric?     // which tracked metric the leaderboard ranks by
    let prize: String
    let linkURL: URL?           // optional "learn more" / sign-up link
    let linkTitle: String       // label for the link (defaults to "Learn more")

    var isOpen: Bool {
        let now = Date()
        return now >= startDate && now <= endDate
    }

    /// The metric the leaderboard is scored by: the admin's choice if set and
    /// tracked, otherwise the first tracked metric.
    var effectiveRankMetric: Metric? {
        guard hasLeaderboard else { return nil }
        if let rankMetric, metrics.contains(rankMetric) { return rankMetric }
        return metrics.first
    }
}

/// One person's standing in a challenge, built from enrollment docs.
struct LeaderboardEntry: Identifiable {
    let uid: String
    let name: String
    let score: Double
    var id: String { uid }
}

extension TimeInterval {
    var clock: String {
        let s = Int(self)
        return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }
}

extension Double {
    /// Meters formatted as miles (US metric shown throughout the app).
    var milesText: String { String(format: "%.2f mi", self / Metric.metersPerMile) }
}
