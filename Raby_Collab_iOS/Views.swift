import SwiftUI

// MARK: - Root

struct RootView: View {
    @EnvironmentObject var auth: AuthManager
    @AppStorage("appearanceMode") private var appearanceRaw = AppearanceMode.system.rawValue

    var body: some View {
        Group {
            switch auth.state {
            case .loading: ProgressView()
            case .signedOut: LoginView()
            case .needsProfile: ProfileSetupView()
            case .ready: MainTabs()
            }
        }
        .fontDesign(.rounded)   // rounded sans-serif throughout the app
        .preferredColorScheme((AppearanceMode(rawValue: appearanceRaw) ?? .system).colorScheme)
        .alert("Oops", isPresented: Binding(get: { auth.errorMessage != nil },
                                            set: { if !$0 { auth.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(auth.errorMessage ?? "") }
    }
}

// MARK: - Logo

/// Shows the RABY logo. Uses a dark-specific asset ("RabyLogoDark") in dark mode
/// if you add one; otherwise shows the normal logo on a rounded tile so its white
/// background blends instead of glaring on a black screen. Falls back to an SF
/// Symbol if no image asset exists, so the app still builds without one.
struct RabyLogo: View {
    var size: CGFloat = 120
    @Environment(\.colorScheme) private var scheme

    private var assetName: String? {
        if scheme == .dark, UIImage(named: "RabyLogoDark") != nil { return "RabyLogoDark" }
        if UIImage(named: "RabyLogo") != nil { return "RabyLogo" }
        return nil
    }

    var body: some View {
        Group {
            if let assetName {
                let hasDarkVariant = (assetName == "RabyLogoDark")
                Image(assetName).resizable().scaledToFit()
                    .padding(size * 0.08)
                    // In dark mode, if we only have the white-background logo, sit it
                    // on a rounded light tile so it reads as intentional, not a glare.
                    .background(
                        RoundedRectangle(cornerRadius: size * 0.18)
                            .fill((scheme == .dark && !hasDarkVariant) ? Color(white: 0.96) : Color.clear)
                    )
                    .frame(width: size, height: size)
            } else {
                Image(systemName: "pawprint.circle.fill")
                    .font(.system(size: size * 0.8)).foregroundStyle(Color.rabyOrange)
            }
        }
    }
}

// MARK: - Login

struct LoginView: View {
    @EnvironmentObject var auth: AuthManager

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            RabyLogo(size: 120)
            Text("The RABY Collab").font(.largeTitle.bold())
            Text("Log your walks. Snap your pup.").foregroundStyle(.secondary)
            Spacer()
            Button { Task { await auth.signInWithGoogle() } } label: {
                Label("Continue with Google", systemImage: "g.circle.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).tint(Color.rabyOrange).controlSize(.large)

            Button { auth.signInWithFacebook() } label: {
                Label("Continue with Facebook", systemImage: "f.circle.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).tint(Color.rabyOrange).controlSize(.large)

            Text("You must be at least 13. We ask for your name and email to set up your account. Your walks are private.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding()
    }
}

// MARK: - First-time profile

struct ProfileSetupView: View {
    @EnvironmentObject var auth: AuthManager
    @State private var name = ""
    @State private var email = ""
    // Default the picker to 13 years ago so the wheel starts near the boundary.
    @State private var birthDate = Calendar.current.date(byAdding: .year, value: -13, to: Date()) ?? Date()

    private var emailValid: Bool {
        let e = email.trimmingCharacters(in: .whitespaces)
        return e.contains("@") && e.contains(".")
    }
    private var oldEnough: Bool { AuthManager.isOldEnough(birthDate) }
    private var canContinue: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && emailValid && oldEnough
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Your name (required)") {
                    TextField("Name", text: $name).textContentType(.name)
                }
                Section {
                    TextField("Email", text: $email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Email (required)")
                } footer: {
                    Text("Used to set up your account and contact challenge winners. Only the app admin can see it.")
                }
                Section {
                    DatePicker("Date of birth", selection: $birthDate,
                               in: ...Date(), displayedComponents: .date)
                    if !oldEnough {
                        Text("You must be at least \(AuthManager.minimumAge) years old to use this app.")
                            .font(.footnote).foregroundStyle(.red)
                    }
                } header: {
                    Text("Confirm your age")
                } footer: {
                    Text("You must be at least \(AuthManager.minimumAge).")
                }
                Section {
                    Button("Continue") {
                        Task { await auth.saveProfile(name: name, email: email, birthDate: birthDate) }
                    }
                    .disabled(!canContinue)
                }
            }
            .navigationTitle("Welcome")
            .onAppear {
                if name.isEmpty { name = auth.providerName }
                if email.isEmpty { email = auth.providerEmail }
            }
        }
    }
}

// MARK: - Tabs

/// Tabs, with a shared selection so Home can jump to the Challenges tab.
enum AppTab: Hashable { case home, walk, history, challenges, settings }

struct MainTabs: View {
    @StateObject private var store = WalkStore()
    @StateObject private var challenges = ChallengeStore()
    @State private var selection: AppTab = .home

    var body: some View {
        TabView(selection: $selection) {
            HomeView(selection: $selection).tabItem { Label("Home", systemImage: "house") }.tag(AppTab.home)
            WalkView().tabItem { Label("Walk", systemImage: "figure.walk") }.tag(AppTab.walk)
            HistoryView().tabItem { Label("History", systemImage: "list.bullet") }.tag(AppTab.history)
            ChallengesView().tabItem { Label("Challenges", systemImage: "trophy") }.tag(AppTab.challenges)
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape") }.tag(AppTab.settings)
        }
        .tint(Color.rabyOrange)
        .environmentObject(store)
        .environmentObject(challenges)
    }
}

// MARK: - Home

struct HomeView: View {
    @Binding var selection: AppTab
    @EnvironmentObject var challenges: ChallengeStore
    private let website = URL(string: "https://sites.google.com/view/the-raby-collab/home")!
    private let instagram = URL(string: "https://www.instagram.com/therabycollab/")!

    var body: some View {
        VStack {
            Spacer()
            RabyLogo(size: 160)
            Text("Welcome").font(.system(size: 44, weight: .bold))
            Text("The RABY Collab").font(.title3).foregroundStyle(.secondary)
            Spacer()

            challengesRow

            VStack(spacing: 14) {
                Link(destination: website) {
                    Label("Visit our website", systemImage: "globe").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).controlSize(.large).tint(Color.rabyOrange)

                Link(destination: instagram) {
                    Label("Follow us on Instagram", systemImage: "camera").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).controlSize(.large).tint(Color.rabyOrange)
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .padding()
        .task { await challenges.load() }
    }

    /// Small round button + description to the right, naming the current
    /// challenge of the month when one is running.
    private var challengesRow: some View {
        Button { selection = .challenges } label: {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(Color.rabyOrange)
                    Image(systemName: "trophy.fill")
                        .font(.system(size: 22)).foregroundStyle(.white)
                }
                .frame(width: 52, height: 52)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Check out our challenges")
                        .font(.subheadline.bold()).foregroundStyle(.primary)
                    if let c = challenges.currentChallenge {
                        Text("This month: \(c.title)")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    } else {
                        Text("See what's running now")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color(.secondarySystemBackground)))
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
        .padding(.bottom, 8)
    }
}

// MARK: - Walk

struct WalkView: View {
    @EnvironmentObject var store: WalkStore
    @EnvironmentObject var challenges: ChallengeStore
    @StateObject private var tracker = LocationTracker()

    @State private var startDate: Date?
    @State private var trackDistance = true
    @State private var manualEntry = false
    @State private var manualMilesText = ""
    @State private var photos: [UIImage] = []
    @State private var note = ""
    @State private var showCamera = false
    @State private var savedMessage: String?
    @State private var paceWarning: String?

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            if let startDate {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(ctx.date.timeIntervalSince(startDate).clock)
                        .font(.system(size: 56, weight: .bold, design: .rounded)).monospacedDigit()
                }
                if manualEntry {
                    HStack {
                        TextField("Miles walked", text: $manualMilesText)
                            .keyboardType(.decimalPad)
                            .textFieldStyle(.roundedBorder)
                        Text("mi").foregroundStyle(.secondary)
                    }
                    .padding(.horizontal)
                } else if trackDistance {
                    Text(tracker.distanceMeters.milesText).font(.title2)
                    if tracker.denied {
                        Text("Location is off. Turn on manual entry below or allow location.")
                            .font(.footnote).foregroundStyle(.red)
                    }
                }
                photoStrip
                Button { showCamera = true } label: {
                    Label("Take Photo", systemImage: "camera.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).controlSize(.large)

                TextField("How was the walk? (optional)", text: $note, axis: .vertical)
                    .lineLimit(2...4)
                    .textFieldStyle(.roundedBorder)

                Button { Task { await finish() } } label: {
                    Text(store.saving ? "Saving…" : "Finish Walk").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(.red).controlSize(.large).disabled(store.saving)
            } else {
                Image(systemName: "pawprint.fill").font(.system(size: 70)).foregroundStyle(.orange)
                if let savedMessage { Text(savedMessage).foregroundStyle(.green) }
                Toggle("Track distance with GPS", isOn: $trackDistance)
                    .padding(.horizontal)
                    .disabled(manualEntry)
                Toggle("Enter distance manually", isOn: $manualEntry)
                    .padding(.horizontal)
                Button { begin() } label: {
                    Text("Start Walk").font(.title2.bold()).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(.green).controlSize(.large)
            }
            Spacer()
        }
        .padding()
        .sheet(isPresented: $showCamera) { CameraPicker { photos.append($0) } }
        .alert("Check your distance", isPresented: Binding(get: { paceWarning != nil },
                                                           set: { if !$0 { paceWarning = nil } })) {
            Button("Re-enter", role: .cancel) {}
        } message: { Text(paceWarning ?? "") }
        .alert("Couldn't save", isPresented: Binding(get: { store.errorMessage != nil },
                                                     set: { if !$0 { store.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(store.errorMessage ?? "") }
    }

    private var photoStrip: some View {
        ScrollView(.horizontal) {
            HStack {
                ForEach(photos.indices, id: \.self) { i in
                    Image(uiImage: photos[i]).resizable().scaledToFill()
                        .frame(width: 70, height: 70).clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    private func begin() {
        savedMessage = nil
        photos = []
        note = ""
        manualMilesText = ""
        startDate = .now
        if trackDistance && !manualEntry {
            tracker.start()
            // So we can nudge them if they stop moving mid-walk.
            Notifier.requestAuthorization()
        }
        UIApplication.shared.isIdleTimerDisabled = true
    }

    private func finish() async {
        guard let start = startDate else { return }
        let elapsed = Date().timeIntervalSince(start)
        // Manual entry wins if chosen; otherwise use GPS distance when available.
        let distance: Double?
        if manualEntry {
            let miles = Double(manualMilesText.trimmingCharacters(in: .whitespaces)) ?? 0
            // Sanity check: flag a pace faster than any human (even a fast runner).
            // 3 min/mile ≈ 20 mph is beyond elite running, so anything faster is
            // almost certainly a typo. Walking slowly has no lower bound.
            if miles > 0, elapsed > 0 {
                let minutesPerMile = (elapsed / 60) / miles
                if minutesPerMile < 3 {
                    paceWarning = String(format:
                        "That's %.1f miles in %@ — faster than humanly possible. Please re-enter your distance.",
                        miles, elapsed.clock)
                    return   // don't stop the timer or save; let them fix it
                }
            }
            distance = miles > 0 ? miles * Metric.metersPerMile : nil
        } else if trackDistance && !tracker.denied {
            distance = tracker.distanceMeters
        } else {
            distance = nil
        }
        tracker.stop()
        let photoCount = photos.count
        if await store.save(start: start, end: .now, distanceMeters: distance, note: note, photos: photos) {
            // Auto-count this walk toward every open challenge the user is enrolled in.
            await challenges.recordWalk(distanceMeters: distance, photoCount: photoCount, on: start)
            startDate = nil
            photos = []
            note = ""
            savedMessage = "Walk saved!"
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }
}

// MARK: - History (own walks only)

struct HistoryView: View {
    @EnvironmentObject var store: WalkStore
    @State private var viewerURL: String?

    var body: some View {
        NavigationStack {
            List(store.walks) { walk in
                WalkRow(walk: walk) { viewerURL = $0 }
            }
            .overlay { if store.walks.isEmpty { Text("No walks yet").foregroundStyle(.secondary) } }
            .navigationTitle("My Walks")
            .task { await store.load() }
            .refreshable { await store.load() }
            .sheet(item: Binding(get: { viewerURL.map { IdentifiedURL(url: $0) } },
                                 set: { viewerURL = $0?.url })) { item in
                PhotoViewer(urlString: item.url)
            }
        }
    }
}

/// One walk in the history list. Extracted from HistoryView so the Swift
/// type-checker has a small, fast expression to compile.
private struct WalkRow: View {
    let walk: Walk
    let onTapPhoto: (String) -> Void

    private var subtitle: String {
        var s = walk.duration.clock
        if let miles = walk.distanceMeters?.milesText { s += " • \(miles)" }
        return s
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(walk.start.formatted(date: .abbreviated, time: .shortened)).font(.headline)
                Spacer()
                NavigationLink("Edit") { WalkEditView(walk: walk) }
                    .font(.subheadline).foregroundStyle(Color.rabyOrange)
            }
            Text(subtitle).foregroundStyle(.secondary)
            if !walk.note.isEmpty {
                Text(walk.note).font(.subheadline)
            }
            if !walk.photoURLs.isEmpty {
                photos
            }
        }
    }

    private var photos: some View {
        ScrollView(.horizontal) {
            HStack {
                ForEach(walk.photoURLs, id: \.self) { url in
                    Button { onTapPhoto(url) } label: {
                        AsyncImage(url: URL(string: url)) { $0.resizable().scaledToFill() }
                            placeholder: { Color.gray.opacity(0.2) }
                            .frame(width: 80, height: 80).clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Edit a walk

struct WalkEditView: View {
    @EnvironmentObject var store: WalkStore
    @EnvironmentObject var challenges: ChallengeStore
    @Environment(\.dismiss) private var dismiss
    let walk: Walk

    @State private var note: String
    @State private var milesText: String
    @State private var hadDistance: Bool
    @State private var removed: Set<String> = []
    @State private var confirmDelete = false

    init(walk: Walk) {
        self.walk = walk
        _note = State(initialValue: walk.note)
        _hadDistance = State(initialValue: walk.distanceMeters != nil)
        _milesText = State(initialValue: walk.miles.map { String(format: "%.2f", $0) } ?? "")
    }

    var body: some View {
        Form {
            Section("Note") {
                TextField("How was the walk?", text: $note, axis: .vertical).lineLimit(2...5)
            }

            Section {
                HStack {
                    TextField("Miles", text: $milesText).keyboardType(.decimalPad)
                    Text("mi").foregroundStyle(.secondary)
                }
            } header: {
                Text("Distance")
            } footer: {
                Text(hadDistance
                     ? "Edit the miles for this walk. Clearing it removes the distance."
                     : "This walk had no distance. You can add one here.")
            }

            if !walk.photoURLs.isEmpty {
                Section("Photos") {
                    ForEach(walk.photoURLs, id: \.self) { url in
                        HStack {
                            AsyncImage(url: URL(string: url)) { $0.resizable().scaledToFill() }
                                placeholder: { Color.gray.opacity(0.2) }
                                .frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 8))
                                .opacity(removed.contains(url) ? 0.3 : 1)
                            Spacer()
                            if removed.contains(url) {
                                Button("Undo") { removed.remove(url) }
                            } else {
                                Button(role: .destructive) { removed.insert(url) } label: {
                                    Label("Remove", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }

            Section {
                Button(store.saving ? "Saving…" : "Save changes") { Task { await save() } }
                    .disabled(store.saving)
                Button("Delete this walk", role: .destructive) { confirmDelete = true }
            }
        }
        .navigationTitle("Edit Walk")
        .navigationBarTitleDisplayMode(.inline)
        .fontDesign(.rounded)
        .confirmationDialog("Delete this walk and its photos?", isPresented: $confirmDelete,
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task {
                    if await store.deleteWalk(walk) {
                        // Pull this walk's contribution back out of any challenge standings.
                        await challenges.reconcileWalkChange(
                            date: walk.start,
                            oldDistanceMeters: walk.distanceMeters, oldPhotoCount: walk.photoURLs.count,
                            newDistanceMeters: nil, newPhotoCount: 0, deleted: true)
                        dismiss()
                    }
                }
            }
        }
    }

    private func save() async {
        let trimmed = milesText.trimmingCharacters(in: .whitespaces)
        let newMeters: Double? = trimmed.isEmpty ? nil : (Double(trimmed).map { $0 * Metric.metersPerMile })
        let newPhotoCount = walk.photoURLs.filter { !removed.contains($0) }.count
        let ok = await store.updateWalk(walk, newDistanceMeters: newMeters, newNote: note,
                                        removedPhotoURLs: Array(removed))
        if ok {
            // Adjust challenge standings by the change in this walk's contribution.
            await challenges.reconcileWalkChange(
                date: walk.start,
                oldDistanceMeters: walk.distanceMeters, oldPhotoCount: walk.photoURLs.count,
                newDistanceMeters: newMeters, newPhotoCount: newPhotoCount, deleted: false)
            dismiss()
        }
    }
}

/// Wrapper so a String URL can drive a .sheet(item:).
private struct IdentifiedURL: Identifiable { let url: String; var id: String { url } }

/// Full-screen photo with a button to save it to the user's Photos library.
struct PhotoViewer: View {
    @Environment(\.dismiss) private var dismiss
    let urlString: String
    @State private var image: UIImage?
    @State private var status: String?

    var body: some View {
        NavigationStack {
            VStack {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    ProgressView()
                }
                if let status { Text(status).font(.footnote).foregroundStyle(.secondary).padding(.top, 4) }
            }
            .padding()
            .navigationTitle("Photo")
            .navigationBarTitleDisplayMode(.inline)
            .fontDesign(.rounded)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        guard let image else { return }
                        ImageSaver { ok in status = ok ? "Saved to Photos" : "Couldn't save (check Photos permission)" }
                            .save(image)
                    } label: { Label("Save", systemImage: "square.and.arrow.down") }
                        .disabled(image == nil)
                }
            }
            .task { await loadFull() }
        }
    }

    private func loadFull() async {
        guard let url = URL(string: urlString) else { return }
        if let (data, _) = try? await URLSession.shared.data(from: url) {
            image = UIImage(data: data)
        }
    }
}

/// Saves a UIImage to the Photos library and reports success via a callback.
final class ImageSaver: NSObject {
    private let completion: (Bool) -> Void
    init(_ completion: @escaping (Bool) -> Void) { self.completion = completion }

    func save(_ image: UIImage) {
        UIImageWriteToSavedPhotosAlbum(image, self,
            #selector(didFinish(_:error:contextInfo:)), nil)
    }

    @objc private func didFinish(_ image: UIImage, error: Error?, contextInfo: UnsafeRawPointer) {
        completion(error == nil)
    }
}

// MARK: - Challenges

struct ChallengesView: View {
    @EnvironmentObject var challenges: ChallengeStore
    @EnvironmentObject var store: WalkStore
    @EnvironmentObject var auth: AuthManager
    @State private var showCreate = false

    var body: some View {
        NavigationStack {
            List {
                WalkingLeaderboardCard()
                Section("Challenges") {
                    if challenges.challenges.isEmpty {
                        Text("No challenges right now. Check back soon!")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(challenges.challenges) { challenge in
                        NavigationLink(value: challenge.id) {
                            ChallengeRow(challenge: challenge)
                        }
                    }
                }
            }
            .navigationDestination(for: String.self) { id in
                if let challenge = challenges.challenges.first(where: { $0.id == id }) {
                    ChallengeDetailView(challenge: challenge)
                }
            }
            .navigationTitle("Challenges")
            .toolbar {
                if auth.isAdmin {
                    ToolbarItem(placement: .primaryAction) {
                        Button { showCreate = true } label: { Image(systemName: "plus") }
                    }
                }
            }
            .sheet(isPresented: $showCreate) { ChallengeEditorView(editing: nil) }
            .task {
                await store.load()          // need the user's own walks for backfill
                await challenges.load()
            }
            .refreshable {
                await store.load()
                await challenges.load()
            }
            .alert("Oops", isPresented: Binding(get: { challenges.errorMessage != nil },
                                                set: { if !$0 { challenges.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(challenges.errorMessage ?? "") }
        }
    }
}

// MARK: - All-time walking leaderboard (stays on the Challenges screen)

private struct WalkingLeaderboardCard: View {
    @EnvironmentObject var challenges: ChallengeStore
    @EnvironmentObject var auth: AuthManager

    var body: some View {
        let board = challenges.walkingLeaderboard
        Section {
            if board.isEmpty {
                Text("Log a walk to get on the board!")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(Array(board.prefix(5).enumerated()), id: \.element.id) { i, entry in
                    row(rank: i + 1, entry: entry, isMe: entry.uid == auth.uid)
                }
                if let rank = challenges.myWalkingRank, rank > 5,
                   let me = board.first(where: { $0.uid == auth.uid }) {
                    Text("⋯").font(.caption).foregroundStyle(.secondary)
                    row(rank: rank, entry: me, isMe: true)
                }
            }
        } header: {
            HStack {
                Label("All-Time Walking", systemImage: "figure.walk.motion")
                Spacer()
                if let rank = challenges.myWalkingRank {
                    Text("You're #\(rank)").foregroundStyle(.orange)
                }
            }
        } footer: {
            Text("Total miles across all your walks, whether or not there's a walking challenge.")
        }
    }

    private func row(rank: Int, entry: LeaderboardEntry, isMe: Bool) -> some View {
        HStack {
            Text("\(rank).").foregroundStyle(.secondary).frame(width: 24, alignment: .trailing)
            Text(entry.name + (isMe ? " (you)" : ""))
            Spacer()
            Text(String(format: "%.2f mi", entry.score)).monospacedDigit()
        }
        .font(.subheadline)
        .fontWeight(isMe ? .bold : .regular)
    }
}

// MARK: - Challenge list row (summary only; tap to open detail)

private struct ChallengeRow: View {
    @EnvironmentObject var challenges: ChallengeStore
    let challenge: Challenge

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(challenge.title).font(.headline)
                if challenges.isEnrolled(challenge) {
                    Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(.green)
                }
            }
            Text(dateRange(challenge)).font(.caption).foregroundStyle(.secondary)
            if challenge.hasLeaderboard {
                Label("Leaderboard", systemImage: "list.number").font(.caption2).foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 2)
    }
}

private func dateRange(_ challenge: Challenge) -> String {
    let s = challenge.startDate.formatted(date: .abbreviated, time: .omitted)
    let e = challenge.endDate.formatted(date: .abbreviated, time: .omitted)
    return "\(s) – \(e)"
}

// MARK: - Challenge detail (join/leave, info, link to leaderboard subpage)

struct ChallengeDetailView: View {
    @EnvironmentObject var challenges: ChallengeStore
    @EnvironmentObject var store: WalkStore
    @EnvironmentObject var auth: AuthManager
    let challenge: Challenge

    @State private var showEdit = false
    @State private var askLeaderboard = false

    private var enrolled: Bool { challenges.isEnrolled(challenge) }
    private var busy: Bool { challenges.busyID == challenge.id }

    var body: some View {
        List {
            Section {
                if !challenge.summary.isEmpty { Text(challenge.summary) }
                if let url = challenge.linkURL {
                    Link(destination: url) {
                        Label(challenge.linkTitle, systemImage: "link").foregroundStyle(Color.rabyOrange)
                    }
                }
                LabeledContent("Dates", value: dateRange(challenge))
                LabeledContent("Tracks", value: challenge.metrics.map(\.label).joined(separator: ", "))
                if !challenge.prize.isEmpty {
                    Label(challenge.prize, systemImage: "gift.fill").foregroundStyle(Color.rabyOrange)
                }
            }

            Section {
                if challenge.isOpen {
                    Button {
                        if enrolled {
                            Task { await challenges.withdraw(from: challenge) }
                        } else if challenge.hasLeaderboard {
                            // Ask about the leaderboard before enrolling.
                            askLeaderboard = true
                        } else {
                            // No leaderboard on this challenge; just join.
                            Task { await challenges.enroll(in: challenge, existingWalks: store.walks, onLeaderboard: false) }
                        }
                    } label: {
                        Text(busy ? "…" : (enrolled ? "Leave challenge" : "Join challenge"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(enrolled ? .gray : .orange).disabled(busy)
                } else {
                    Text(challenge.endDate < Date() ? "This challenge has ended." : "Opens soon.")
                        .foregroundStyle(.secondary)
                }
            }

            if challenge.hasLeaderboard {
                Section {
                    NavigationLink {
                        LeaderboardView(challenge: challenge)
                    } label: {
                        Label("View leaderboard", systemImage: "list.number")
                    }
                } footer: {
                    if let m = challenge.effectiveRankMetric {
                        Text("Ranked by \(m.label.lowercased()).")
                    }
                }
            } else {
                Section {
                    Text("This challenge has no leaderboard — it's about taking part.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(challenge.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if auth.isAdmin {
                ToolbarItem(placement: .primaryAction) {
                    Button("Edit") { showEdit = true }
                }
            }
        }
        .sheet(isPresented: $showEdit) { ChallengeEditorView(editing: challenge) }
        .confirmationDialog("Show your name and score on this challenge's leaderboard?",
                            isPresented: $askLeaderboard, titleVisibility: .visible) {
            Button("Yes, put me on the leaderboard") {
                Task { await challenges.enroll(in: challenge, existingWalks: store.walks, onLeaderboard: true) }
            }
            Button("Join privately (not on leaderboard)") {
                Task { await challenges.enroll(in: challenge, existingWalks: store.walks, onLeaderboard: false) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You'll still take part either way. This only controls whether others see you ranked.")
        }
    }
}

// MARK: - Leaderboard subpage

struct LeaderboardView: View {
    @EnvironmentObject var challenges: ChallengeStore
    @EnvironmentObject var auth: AuthManager
    let challenge: Challenge

    var body: some View {
        let board = challenges.leaderboards[challenge.id] ?? []
        let unit = challenge.effectiveRankMetric

        List {
            if let rank = challenges.myRank(in: challenge) {
                Section {
                    HStack {
                        Text("Your rank")
                        Spacer()
                        Text("#\(rank) of \(board.count)").bold().foregroundStyle(.orange)
                    }
                }
            }
            Section {
                if board.isEmpty {
                    Text("No scores yet. Log a walk to get on the board!")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(board.enumerated()), id: \.element.id) { i, entry in
                        HStack {
                            Text("\(i + 1).").foregroundStyle(.secondary).frame(width: 30, alignment: .trailing)
                            Text(entry.name + (entry.uid == auth.uid ? " (you)" : ""))
                            Spacer()
                            Text(unit?.scoreText(entry.score) ?? String(format: "%.0f", entry.score))
                                .monospacedDigit()
                        }
                        .fontWeight(entry.uid == auth.uid ? .bold : .regular)
                    }
                }
            } header: {
                Text(unit.map { "Ranked by \($0.label.lowercased())" } ?? "Leaderboard")
            }
        }
        .navigationTitle("Leaderboard")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await challenges.loadLeaderboard(for: challenge) }
    }
}

// MARK: - Create / edit challenge (admin only)

struct ChallengeEditorView: View {
    @EnvironmentObject var challenges: ChallengeStore
    @Environment(\.dismiss) private var dismiss

    let editing: Challenge?   // nil = create, non-nil = edit

    @State private var title = ""
    @State private var summary = ""
    @State private var prize = ""
    @State private var linkURLString = ""
    @State private var linkTitle = ""
    @State private var metrics: Set<Metric> = [.miles]
    @State private var hasLeaderboard = true
    @State private var rankMetric: Metric = .miles
    @State private var start = Date()
    @State private var end = Calendar.current.date(byAdding: .month, value: 1, to: Date()) ?? Date()
    @State private var saving = false

    private var trackedList: [Metric] { Metric.allCases.filter { metrics.contains($0) } }

    var body: some View {
        NavigationStack {
            Form {
                Section("Challenge") {
                    TextField("Title (e.g. November: Walk the Most Miles)", text: $title)
                    TextField("Short description", text: $summary, axis: .vertical).lineLimit(2...4)
                    TextField("Prize", text: $prize)
                }

                Section {
                    TextField("Link URL (e.g. the sign-up form)", text: $linkURLString)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Link label (e.g. Fill out the form)", text: $linkTitle)
                } header: {
                    Text("Link (optional)")
                } footer: {
                    Text("Attach a URL — a sign-up form, guidelines, or a page with more detail. It shows as a tappable link on the challenge.")
                }

                Section {
                    ForEach(Metric.allCases) { metric in
                        Toggle(metric.label, isOn: Binding(
                            get: { metrics.contains(metric) },
                            set: { on in
                                if on { metrics.insert(metric) } else { metrics.remove(metric) }
                                // Keep the rank metric valid.
                                if !metrics.contains(rankMetric), let first = trackedList.first {
                                    rankMetric = first
                                }
                            }))
                    }
                } header: {
                    Text("What to track")
                } footer: {
                    Text("Pick one or more. For example, track both miles walked and walks logged.")
                }

                Section("Leaderboard") {
                    Toggle("Show a leaderboard", isOn: $hasLeaderboard)
                    if hasLeaderboard {
                        Picker("Rank by", selection: $rankMetric) {
                            ForEach(trackedList) { Text($0.label).tag($0) }
                        }
                        .disabled(trackedList.isEmpty)
                    }
                }

                Section {
                    DatePicker("Starts", selection: $start, displayedComponents: .date)
                    DatePicker("Ends", selection: $end, in: start..., displayedComponents: .date)
                } header: {
                    Text("Date range")
                } footer: {
                    Text("Only walks and uploads inside this range count toward the challenge.")
                }

                Section {
                    Button(saving ? "Saving…" : (editing == nil ? "Create challenge" : "Save changes")) {
                        Task { await save() }
                    }
                    .disabled(saving || title.trimmingCharacters(in: .whitespaces).isEmpty || metrics.isEmpty)
                }
            }
            .navigationTitle(editing == nil ? "New Challenge" : "Edit Challenge")
            .fontDesign(.rounded)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .onAppear(perform: prefill)
        }
    }

    private func prefill() {
        guard let c = editing else { return }
        title = c.title
        summary = c.summary
        prize = c.prize
        linkURLString = c.linkURL?.absoluteString ?? ""
        linkTitle = c.linkTitle == "Learn more" ? "" : c.linkTitle
        metrics = Set(c.metrics)
        hasLeaderboard = c.hasLeaderboard
        rankMetric = c.effectiveRankMetric ?? c.metrics.first ?? .miles
        start = c.startDate
        end = c.endDate
    }

    private func save() async {
        saving = true
        defer { saving = false }
        let rank = hasLeaderboard ? rankMetric : nil
        let ok: Bool
        if let c = editing {
            ok = await challenges.updateChallenge(
                id: c.id, title: title, summary: summary, start: start, end: end,
                metrics: metrics, hasLeaderboard: hasLeaderboard, rankMetric: rank, prize: prize,
                linkURLString: linkURLString, linkTitle: linkTitle)
        } else {
            ok = await challenges.createChallenge(
                title: title, summary: summary, start: start, end: end,
                metrics: metrics, hasLeaderboard: hasLeaderboard, rankMetric: rank, prize: prize,
                linkURLString: linkURLString, linkTitle: linkTitle)
        }
        if ok { dismiss() }
    }
}

// MARK: - Settings

/// App-wide appearance choice, persisted across launches.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: return "System"
        case .light:  return "Light"
        case .dark:   return "Dark"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light:  return .light
        case .dark:   return .dark
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var auth: AuthManager
    @EnvironmentObject var challenges: ChallengeStore
    @AppStorage("appearanceMode") private var appearanceRaw = AppearanceMode.system.rawValue
    @State private var confirmDelete = false

    private var appearance: Binding<AppearanceMode> {
        Binding(get: { AppearanceMode(rawValue: appearanceRaw) ?? .system },
                set: { appearanceRaw = $0.rawValue })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Appearance") {
                    Picker("Theme", selection: appearance) {
                        ForEach(AppearanceMode.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }

                Section {
                    Toggle("Show me on the all-time walking leaderboard",
                           isOn: Binding(get: { challenges.onWalkingBoard },
                                         set: { on in Task { await challenges.setWalkingOptIn(on) } }))
                } header: {
                    Text("Leaderboard")
                } footer: {
                    Text("Your walking miles still count whether or not you're shown here.")
                }

                Section("Privacy") {
                    Text("Only you can see your walks and photos. The app admin can see walk stats and photos to run the service.")
                        .font(.footnote)
                }
                Section("Contact") {
                    Text("Email: therabycollab@gmail.com")
                }
                Section {
                    Button("Sign Out") { auth.signOut() }
                    Button("Delete My Account", role: .destructive) { confirmDelete = true }
                }
            }
            .navigationTitle("Settings")
            .task { await challenges.loadWalkingOptIn() }
            .confirmationDialog("Delete your account and all walks?", isPresented: $confirmDelete,
                                titleVisibility: .visible) {
                Button("Delete", role: .destructive) { Task { await auth.deleteAccount() } }
            }
        }
    }
}
