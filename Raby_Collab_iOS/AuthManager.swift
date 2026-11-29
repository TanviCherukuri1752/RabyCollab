import SwiftUI
import Combine
import FirebaseAuth
import FirebaseCore
import FirebaseFirestore
import GoogleSignIn
import FBSDKLoginKit

@MainActor
final class AuthManager: ObservableObject {
    enum State { case loading, signedOut, needsProfile, ready }

    @Published var state: State = .loading
    @Published var isAdmin = false
    @Published var errorMessage: String?

    private var handle: AuthStateDidChangeListenerHandle?
    private let db = Firestore.firestore()

    var uid: String? { Auth.auth().currentUser?.uid }
    var providerName: String { Auth.auth().currentUser?.displayName ?? "" }
    var providerEmail: String { Auth.auth().currentUser?.email ?? "" }

    init() {
        handle = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            Task { @MainActor in await self?.refresh(user: user) }
        }
    }

    private func refresh(user: User?) async {
        guard let user else { state = .signedOut; isAdmin = false; return }
        do {
            let doc = try await db.collection("users").document(user.uid).getDocument()
            let data = doc.data()
            let name = data?["name"] as? String ?? ""
            let email = data?["email"] as? String ?? ""
            let ageConfirmed = data?["ageConfirmed"] as? Bool ?? false
            // Profile is complete only with a name, an email, and a confirmed 13+ age.
            let complete = !name.isEmpty && !email.isEmpty && ageConfirmed
            state = complete ? .ready : .needsProfile

            // Admins have a doc at admins/{uid}; drives the in-app "New Challenge" screen.
            let adminDoc = try await db.collection("admins").document(user.uid).getDocument()
            isAdmin = adminDoc.exists
        } catch {
            errorMessage = error.localizedDescription
            state = .needsProfile
        }
    }

    // MARK: Sign in

    func signInWithGoogle() async {
        guard let clientID = FirebaseApp.app()?.options.clientID,
              let root = Self.rootViewController() else { return }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
        do {
            let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: root)
            guard let idToken = result.user.idToken?.tokenString else { return }
            let credential = GoogleAuthProvider.credential(withIDToken: idToken,
                                                           accessToken: result.user.accessToken.tokenString)
            try await Auth.auth().signIn(with: credential)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signInWithFacebook() {
        LoginManager().logIn(permissions: ["public_profile", "email"], from: nil) { [weak self] result, error in
            Task { @MainActor in
                guard let self else { return }
                if let error { self.errorMessage = error.localizedDescription; return }
                guard let token = AccessToken.current?.tokenString else { return } // user cancelled
                do {
                    let credential = FacebookAuthProvider.credential(withAccessToken: token)
                    try await Auth.auth().signIn(with: credential)
                } catch {
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func signOut() {
        try? Auth.auth().signOut()
        GIDSignIn.sharedInstance.signOut()
        LoginManager().logOut()
        isAdmin = false
    }

    // MARK: Profile (name, email, and age 13+ all required)

    /// Minimum age to create an account (COPPA).
    static let minimumAge = 13

    /// Age in whole years for a given birth date, as of now.
    static func age(from birthDate: Date) -> Int {
        Calendar.current.dateComponents([.year], from: birthDate, to: Date()).year ?? 0
    }

    static func isOldEnough(_ birthDate: Date) -> Bool {
        age(from: birthDate) >= minimumAge
    }

    func saveProfile(name: String, email: String, birthDate: Date) async {
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        let trimmedEmail = email.trimmingCharacters(in: .whitespaces)
        guard let uid, !trimmedName.isEmpty else { return }
        guard trimmedEmail.contains("@"), trimmedEmail.contains(".") else {
            errorMessage = "Please enter a valid email address."
            return
        }
        guard Self.isOldEnough(birthDate) else {
            errorMessage = "You must be at least \(Self.minimumAge) years old to use this app."
            return
        }
        let data: [String: Any] = [
            "name": trimmedName,
            "email": trimmedEmail,
            "birthDate": Timestamp(date: birthDate),
            "ageConfirmed": true,
            "createdAt": FieldValue.serverTimestamp()
        ]
        do {
            try await db.collection("users").document(uid).setData(data)
            state = .ready
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Delete account (App Store requires this)

    func deleteAccount() async {
        guard let user = Auth.auth().currentUser else { return }
        do {
            let walks = try await db.collection("walks").whereField("uid", isEqualTo: user.uid).getDocuments()
            for w in walks.documents { try await w.reference.delete() }
            let enrollments = try await db.collectionGroup("enrollments")
                .whereField("uid", isEqualTo: user.uid).getDocuments()
            for e in enrollments.documents { try await e.reference.delete() }
            try? await db.collection("walkerStats").document(user.uid).delete()
            try await db.collection("users").document(user.uid).delete()
            try await user.delete()
        } catch {
            errorMessage = "Please sign out, sign in again, then retry. \(error.localizedDescription)"
        }
    }

    private static func rootViewController() -> UIViewController? {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first?.rootViewController
    }
}
