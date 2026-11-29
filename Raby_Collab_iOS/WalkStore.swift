import UIKit
import Combine
import FirebaseAuth
import FirebaseFirestore
import FirebaseStorage

/// Reads and writes ONLY the signed-in walker's own walks.
@MainActor
final class WalkStore: ObservableObject {
    @Published var walks: [Walk] = []
    @Published var saving = false
    @Published var errorMessage: String?

    private let db = Firestore.firestore()
    private let storage = Storage.storage()

    func load() async {
        guard let uid = Auth.auth().currentUser?.uid else { return }
        do {
            let snap = try await db.collection("walks").whereField("uid", isEqualTo: uid).getDocuments()
            walks = snap.documents.compactMap { doc in
                let d = doc.data()
                guard let s = (d["start"] as? Timestamp)?.dateValue(),
                      let e = (d["end"] as? Timestamp)?.dateValue() else { return nil }
                return Walk(id: doc.documentID, start: s, end: e,
                            distanceMeters: d["distanceMeters"] as? Double,
                            note: d["note"] as? String ?? "",
                            photoURLs: d["photoURLs"] as? [String] ?? [])
            }.sorted { $0.start > $1.start }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func save(start: Date, end: Date, distanceMeters: Double?, note: String, photos: [UIImage]) async -> Bool {
        guard let user = Auth.auth().currentUser else { return false }
        saving = true
        defer { saving = false }
        do {
            let ref = db.collection("walks").document()
            var urls: [String] = []
            for (i, image) in photos.enumerated() {
                guard let data = image.jpegData(compressionQuality: 0.7) else { continue }
                let file = storage.reference().child("walks/\(user.uid)/\(ref.documentID)/\(i).jpg")
                let meta = StorageMetadata()
                meta.contentType = "image/jpeg"
                _ = try await file.putDataAsync(data, metadata: meta)
                urls.append(try await file.downloadURL().absoluteString)
            }
            var data: [String: Any] = [
                "uid": user.uid,
                "start": Timestamp(date: start),
                "end": Timestamp(date: end),
                "note": note.trimmingCharacters(in: .whitespacesAndNewlines),
                "photoURLs": urls
            ]
            if let distanceMeters { data["distanceMeters"] = distanceMeters }
            try await ref.setData(data)
            await updateWalkStats(uid: user.uid, addedMeters: distanceMeters ?? 0)
            await load()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Edit an existing walk: change the (manually entered) distance, the note,
    /// and/or remove photos. Adjusts the all-time walking total by the distance
    /// delta so the leaderboard stays correct.
    ///
    /// Note: this does NOT retro-adjust challenge leaderboard scores, which were
    /// counted when the walk was first saved. Challenge standings reflect activity
    /// as it was logged.
    func updateWalk(_ walk: Walk, newDistanceMeters: Double?, newNote: String,
                    removedPhotoURLs: [String]) async -> Bool {
        guard let user = Auth.auth().currentUser else { return false }
        saving = true
        defer { saving = false }
        do {
            let remaining = walk.photoURLs.filter { !removedPhotoURLs.contains($0) }
            var data: [String: Any] = [
                "note": newNote.trimmingCharacters(in: .whitespacesAndNewlines),
                "photoURLs": remaining
            ]
            if let newDistanceMeters {
                data["distanceMeters"] = newDistanceMeters
            } else {
                data["distanceMeters"] = FieldValue.delete()
            }
            try await db.collection("walks").document(walk.id).setData(data, merge: true)

            // Best-effort: delete the removed images from Storage.
            for url in removedPhotoURLs {
                if let ref = try? storage.reference(forURL: url) {
                    try? await ref.delete()
                }
            }

            // Keep the all-time total in sync with the distance change.
            let delta = (newDistanceMeters ?? 0) - (walk.distanceMeters ?? 0)
            if delta != 0 { await adjustWalkStats(uid: user.uid, deltaMeters: delta) }

            await load()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Delete a walk entirely, along with its photos, and decrement the totals.
    func deleteWalk(_ walk: Walk) async -> Bool {
        guard let user = Auth.auth().currentUser else { return false }
        saving = true
        defer { saving = false }
        do {
            try await db.collection("walks").document(walk.id).delete()
            for url in walk.photoURLs {
                if let ref = try? storage.reference(forURL: url) { try? await ref.delete() }
            }
            await adjustWalkStats(uid: user.uid, deltaMeters: -(walk.distanceMeters ?? 0), walkDelta: -1)
            await load()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Apply a signed change to the public walking totals (used by edit/delete).
    private func adjustWalkStats(uid: String, deltaMeters: Double, walkDelta: Int = 0) async {
        var fields: [String: Any] = ["updatedAt": FieldValue.serverTimestamp()]
        if deltaMeters != 0 { fields["totalMeters"] = FieldValue.increment(deltaMeters) }
        if walkDelta != 0 { fields["totalWalks"] = FieldValue.increment(Int64(walkDelta)) }
        guard fields.count > 1 else { return }
        do {
            try await db.collection("walkerStats").document(uid).setData(fields, merge: true)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Keeps a public per-user total for the all-time walking leaderboard.
    /// This holds only the walker's name and running totals, never the raw walks,
    /// so the leaderboard can be public while individual walks stay private.
    /// `onWalkingBoard` (stored on the user profile) decides whether this person
    /// appears on the public board; totals are kept regardless.
    private func updateWalkStats(uid: String, addedMeters: Double) async {
        do {
            let profile = try await db.collection("users").document(uid).getDocument()
            let name = profile.data()?["name"] as? String ?? "Walker"
            let onBoard = profile.data()?["onWalkingBoard"] as? Bool ?? true
            try await db.collection("walkerStats").document(uid).setData([
                "uid": uid,
                "name": name,
                "onWalkingBoard": onBoard,
                "totalMeters": FieldValue.increment(addedMeters),
                "totalWalks": FieldValue.increment(Int64(1)),
                "updatedAt": FieldValue.serverTimestamp()
            ], merge: true)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
