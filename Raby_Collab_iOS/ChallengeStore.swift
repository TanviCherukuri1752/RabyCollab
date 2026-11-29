import Foundation
import Combine
import FirebaseAuth
import FirebaseFirestore

/// Lists RABYCollab challenges, lets the signed-in user enroll / withdraw,
/// keeps each enrolled user's score up to date, and builds leaderboards.
///
/// Scores are stored on each enrollment doc so every enrolled member can read
/// the standings without seeing anyone's private walk data.
@MainActor
final class ChallengeStore: ObservableObject {
    @Published var challenges: [Challenge] = []
    @Published var enrolledIDs: Set<String> = []
    @Published var leaderboards: [String: [LeaderboardEntry]] = [:]   // challengeID -> ranked entries
    @Published var walkingLeaderboard: [LeaderboardEntry] = []        // all-time walking (miles), everyone
    @Published var busyID: String?
    @Published var errorMessage: String?

    private let db = Firestore.firestore()

    func load() async {
        guard let uid = Auth.auth().currentUser?.uid else { return }
        do {
            let snap = try await db.collection("challenges").getDocuments()
            challenges = snap.documents.compactMap(Self.challenge(from:))
                .sorted { $0.endDate > $1.endDate }

            var ids = Set<String>()
            for challenge in challenges {
                let enrollment = try await db.collection("challenges").document(challenge.id)
                    .collection("enrollments").document(uid).getDocument()
                if enrollment.exists { ids.insert(challenge.id) }
            }
            enrolledIDs = ids

            for challenge in challenges where challenge.hasLeaderboard {
                await loadLeaderboard(for: challenge)
            }
            await loadWalkingLeaderboard()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: All-time walking leaderboard (miles)

    func loadWalkingLeaderboard() async {
        do {
            let snap = try await db.collection("walkerStats").getDocuments()
            walkingLeaderboard = snap.documents.compactMap { doc -> LeaderboardEntry? in
                let d = doc.data()
                // Only show people who opted in. Default true for older docs.
                guard d["onWalkingBoard"] as? Bool ?? true else { return nil }
                let meters = d["totalMeters"] as? Double ?? 0
                return LeaderboardEntry(
                    uid: doc.documentID,
                    name: d["name"] as? String ?? "Walker",
                    score: meters / Metric.metersPerMile   // store miles in the entry
                )
            }
            .sorted { $0.score > $1.score }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    var myWalkingRank: Int? {
        guard let uid = Auth.auth().currentUser?.uid,
              let idx = walkingLeaderboard.firstIndex(where: { $0.uid == uid }) else { return nil }
        return idx + 1
    }

    /// Whether the current user has opted into the all-time walking board.
    @Published var onWalkingBoard = true

    func loadWalkingOptIn() async {
        guard let uid = Auth.auth().currentUser?.uid else { return }
        let doc = try? await db.collection("users").document(uid).getDocument()
        onWalkingBoard = doc?.data()?["onWalkingBoard"] as? Bool ?? true
    }

    /// Set the all-time walking opt-in. Writes the profile (source of truth) and
    /// the public stats doc so the board updates right away.
    func setWalkingOptIn(_ on: Bool) async {
        guard let uid = Auth.auth().currentUser?.uid else { return }
        onWalkingBoard = on
        do {
            try await db.collection("users").document(uid)
                .setData(["onWalkingBoard": on], merge: true)
            // Only touch the stats doc if it already exists (don't create an empty one).
            let stats = try await db.collection("walkerStats").document(uid).getDocument()
            if stats.exists {
                try await db.collection("walkerStats").document(uid)
                    .setData(["onWalkingBoard": on], merge: true)
            }
            await loadWalkingLeaderboard()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Parsing

    private static func challenge(from doc: QueryDocumentSnapshot) -> Challenge? {
        let d = doc.data()
        guard let title = d["title"] as? String,
              let start = (d["startDate"] as? Timestamp)?.dateValue(),
              let end = (d["endDate"] as? Timestamp)?.dateValue() else { return nil }

        // metrics: array of strings. Fall back to the old single "kind" field for
        // challenges created before this field existed.
        var metrics: [Metric] = (d["metrics"] as? [String] ?? []).compactMap(Metric.init(rawValue:))
        if metrics.isEmpty {
            switch d["kind"] as? String {
            case "miles":  metrics = [.miles]
            case "photos": metrics = [.photos]
            default:       metrics = [.walks]
            }
        }
        let rankMetric = (d["rankMetric"] as? String).flatMap(Metric.init(rawValue:))
        let linkURL = (d["linkURL"] as? String).flatMap { URL(string: $0) }
        return Challenge(
            id: doc.documentID,
            title: title,
            summary: d["summary"] as? String ?? "",
            startDate: start,
            endDate: end,
            metrics: metrics,
            hasLeaderboard: d["hasLeaderboard"] as? Bool ?? true,
            rankMetric: rankMetric,
            prize: d["prize"] as? String ?? "",
            linkURL: linkURL,
            linkTitle: d["linkTitle"] as? String ?? "Learn more"
        )
    }

    func isEnrolled(_ challenge: Challenge) -> Bool { enrolledIDs.contains(challenge.id) }

    /// The challenge running right now (window includes today). If several are
    /// open, the one ending soonest — i.e. the current "challenge of the month".
    var currentChallenge: Challenge? {
        challenges.filter(\.isOpen).min { $0.endDate < $1.endDate }
    }

    // MARK: Per-challenge leaderboard

    func loadLeaderboard(for challenge: Challenge) async {
        do {
            let snap = try await db.collection("challenges").document(challenge.id)
                .collection("enrollments").getDocuments()
            let entries = snap.documents.compactMap { doc -> LeaderboardEntry? in
                let d = doc.data()
                // Only show people who opted in. Default true for older enrollments.
                guard d["onLeaderboard"] as? Bool ?? true else { return nil }
                return LeaderboardEntry(
                    uid: doc.documentID,
                    name: d["name"] as? String ?? "Walker",
                    score: d["score"] as? Double ?? 0
                )
            }
            .sorted { $0.score > $1.score }
            leaderboards[challenge.id] = entries
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func myRank(in challenge: Challenge) -> Int? {
        guard let uid = Auth.auth().currentUser?.uid,
              let board = leaderboards[challenge.id],
              let idx = board.firstIndex(where: { $0.uid == uid }) else { return nil }
        return idx + 1
    }

    // MARK: Enroll / withdraw

    /// Enroll, counting the user's existing walks inside the challenge window so
    /// joining mid-month keeps progress already made (scored by the rank metric).
    /// `onLeaderboard` records whether the user agreed to be shown on this
    /// challenge's public leaderboard.
    func enroll(in challenge: Challenge, existingWalks: [Walk], onLeaderboard: Bool) async {
        guard let user = Auth.auth().currentUser else { return }
        busyID = challenge.id
        defer { busyID = nil }
        let startScore = Self.backfillScore(for: challenge, from: existingWalks)
        do {
            let profile = try await db.collection("users").document(user.uid).getDocument()
            let data: [String: Any] = [
                "uid": user.uid,
                "name": profile.data()?["name"] as? String ?? "",
                "email": profile.data()?["email"] as? String ?? "",
                "score": startScore,
                "onLeaderboard": onLeaderboard,
                "enrolledAt": FieldValue.serverTimestamp(),
                "updatedAt": FieldValue.serverTimestamp()
            ]
            try await db.collection("challenges").document(challenge.id)
                .collection("enrollments").document(user.uid).setData(data, merge: true)
            enrolledIDs.insert(challenge.id)
            if challenge.hasLeaderboard { await loadLeaderboard(for: challenge) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Sum of the user's in-window walks, scored by the challenge's rank metric.
    /// A walk counts toward a challenge only when its start is inside the window.
    static func backfillScore(for challenge: Challenge, from walks: [Walk]) -> Double {
        guard let metric = challenge.effectiveRankMetric else { return 0 }
        let inWindow = walks.filter { $0.start >= challenge.startDate && $0.start <= challenge.endDate }
        return inWindow.reduce(0) { total, walk in
            total + metric.value(distanceMeters: walk.distanceMeters, photoCount: walk.photoURLs.count)
        }
    }

    func withdraw(from challenge: Challenge) async {
        guard let uid = Auth.auth().currentUser?.uid else { return }
        busyID = challenge.id
        defer { busyID = nil }
        do {
            try await db.collection("challenges").document(challenge.id)
                .collection("enrollments").document(uid).delete()
            enrolledIDs.remove(challenge.id)
            if challenge.hasLeaderboard { await loadLeaderboard(for: challenge) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Auto-scoring

    /// After a walk is saved, add it to the score of every open challenge the user
    /// is enrolled in that has a leaderboard, counted by that challenge's rank metric.
    /// Walks only count when their date falls inside the challenge window.
    func recordWalk(distanceMeters: Double?, photoCount: Int, on date: Date) async {
        guard let uid = Auth.auth().currentUser?.uid else { return }
        for challenge in challenges where enrolledIDs.contains(challenge.id) {
            guard challenge.hasLeaderboard, let metric = challenge.effectiveRankMetric else { continue }
            guard date >= challenge.startDate && date <= challenge.endDate else { continue }
            let increment = metric.value(distanceMeters: distanceMeters, photoCount: photoCount)
            guard increment > 0 else { continue }
            do {
                // Add this walk's contribution to the stored score, then refresh the
                // board so the UI updates immediately — no leave/rejoin needed.
                try await db.collection("challenges").document(challenge.id)
                    .collection("enrollments").document(uid).setData([
                        "score": FieldValue.increment(increment),
                        "updatedAt": FieldValue.serverTimestamp()
                    ], merge: true)
                await loadLeaderboard(for: challenge)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        await loadWalkingLeaderboard()
    }

    /// Reconcile challenge scores after a walk is EDITED or DELETED. For each
    /// enrolled challenge whose window contains the walk's date, adjust the score
    /// by (new contribution − old contribution) under that challenge's rank metric.
    ///
    /// For an edit, pass the walk's old values and its new values.
    /// For a delete, pass the old values and set `deleted: true` (new = 0, and the
    /// "walks logged" metric also drops by 1).
    func reconcileWalkChange(date: Date,
                             oldDistanceMeters: Double?, oldPhotoCount: Int,
                             newDistanceMeters: Double?, newPhotoCount: Int,
                             deleted: Bool) async {
        guard let uid = Auth.auth().currentUser?.uid else { return }
        for challenge in challenges where enrolledIDs.contains(challenge.id) {
            guard challenge.hasLeaderboard, let metric = challenge.effectiveRankMetric else { continue }
            guard date >= challenge.startDate && date <= challenge.endDate else { continue }

            let oldValue = metric.value(distanceMeters: oldDistanceMeters, photoCount: oldPhotoCount)
            let newValue = deleted ? 0
                : metric.value(distanceMeters: newDistanceMeters, photoCount: newPhotoCount)
            let delta = newValue - oldValue
            guard delta != 0 else { continue }

            do {
                // Clamp at zero so a score can't go negative from rounding.
                let snap = try await db.collection("challenges").document(challenge.id)
                    .collection("enrollments").document(uid).getDocument()
                let current = snap.data()?["score"] as? Double ?? 0
                let updated = max(0, current + delta)
                try await db.collection("challenges").document(challenge.id)
                    .collection("enrollments").document(uid).setData([
                        "score": updated,
                        "updatedAt": FieldValue.serverTimestamp()
                    ], merge: true)
                await loadLeaderboard(for: challenge)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        await loadWalkingLeaderboard()
    }

    // MARK: Admin: create / edit a challenge (no code / repo push needed)

    private func fields(title: String, summary: String, start: Date, end: Date,
                        metrics: Set<Metric>, hasLeaderboard: Bool, rankMetric: Metric?,
                        prize: String, linkURLString: String, linkTitle: String) -> [String: Any] {
        var data: [String: Any] = [
            "title": title.trimmingCharacters(in: .whitespacesAndNewlines),
            "summary": summary.trimmingCharacters(in: .whitespacesAndNewlines),
            "startDate": Timestamp(date: start),
            "endDate": Timestamp(date: end),
            "metrics": metrics.map(\.rawValue),
            "hasLeaderboard": hasLeaderboard,
            "prize": prize.trimmingCharacters(in: .whitespacesAndNewlines)
        ]
        if hasLeaderboard, let rankMetric, metrics.contains(rankMetric) {
            data["rankMetric"] = rankMetric.rawValue
        }
        let trimmedLink = linkURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedLink.isEmpty {
            // Accept "example.com" by prepending https:// when no scheme is given.
            let normalized = trimmedLink.contains("://") ? trimmedLink : "https://\(trimmedLink)"
            data["linkURL"] = normalized
            data["linkTitle"] = linkTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Learn more" : linkTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            data["linkURL"] = FieldValue.delete()
            data["linkTitle"] = FieldValue.delete()
        }
        return data
    }

    private func validate(title: String, start: Date, end: Date, metrics: Set<Metric>) -> Bool {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Please enter a title."; return false
        }
        guard end > start else {
            errorMessage = "End date must be after the start date."; return false
        }
        guard !metrics.isEmpty else {
            errorMessage = "Pick at least one thing to track."; return false
        }
        return true
    }

    func createChallenge(title: String, summary: String, start: Date, end: Date,
                         metrics: Set<Metric>, hasLeaderboard: Bool, rankMetric: Metric?,
                         prize: String, linkURLString: String = "", linkTitle: String = "") async -> Bool {
        guard validate(title: title, start: start, end: end, metrics: metrics) else { return false }
        var data = fields(title: title, summary: summary, start: start, end: end,
                          metrics: metrics, hasLeaderboard: hasLeaderboard, rankMetric: rankMetric,
                          prize: prize, linkURLString: linkURLString, linkTitle: linkTitle)
        data["createdAt"] = FieldValue.serverTimestamp()
        do {
            try await db.collection("challenges").addDocument(data: data)
            await load()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func updateChallenge(id: String, title: String, summary: String, start: Date, end: Date,
                         metrics: Set<Metric>, hasLeaderboard: Bool, rankMetric: Metric?,
                         prize: String, linkURLString: String = "", linkTitle: String = "") async -> Bool {
        guard validate(title: title, start: start, end: end, metrics: metrics) else { return false }
        var data = fields(title: title, summary: summary, start: start, end: end,
                          metrics: metrics, hasLeaderboard: hasLeaderboard, rankMetric: rankMetric,
                          prize: prize, linkURLString: linkURLString, linkTitle: linkTitle)
        // When a leaderboard is turned off, drop any stale rank metric.
        if !hasLeaderboard { data["rankMetric"] = FieldValue.delete() }
        data["updatedAt"] = FieldValue.serverTimestamp()
        do {
            try await db.collection("challenges").document(id).setData(data, merge: true)
            await load()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}
