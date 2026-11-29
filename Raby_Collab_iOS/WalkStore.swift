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
