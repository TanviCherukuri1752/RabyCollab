import CoreLocation
import Combine

/// Adds up walking distance while a walk is active.
final class LocationTracker: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var distanceMeters: Double = 0
    @Published var denied = false

    private let manager = CLLocationManager()
    private var last: CLLocation?

    // Idle detection: nudge the walker if they stop moving for a while.
    private var lastMovement = Date()
    private var idleTimer: Timer?
    private var idlePromptSent = false
    /// Seconds of no meaningful movement before we ask "still walking?".
    private let idleThreshold: TimeInterval = 180

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 5
        manager.activityType = .fitness
    }

    func start() {
        distanceMeters = 0
        last = nil
        denied = false
        lastMovement = Date()
        idlePromptSent = false
        manager.requestWhenInUseAuthorization()
        // Only keep tracking in the background if the app actually has the
        // "Location updates" background mode. Setting this to true without that
        // capability crashes (NSException: !stayUp || CLClientIsBackgroundable).
        if Self.hasBackgroundLocationMode {
            manager.allowsBackgroundLocationUpdates = true
            manager.pausesLocationUpdatesAutomatically = false
        }
        manager.startUpdatingLocation()

        // Check for a stall every 30s. Only matters when location is actually on
        // and giving us fixes; if it's denied we never set lastMovement meaningfully.
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.checkIdle()
        }
    }

    /// If location is enabled and we've seen no movement past the threshold, nudge
    /// the user once. Resets after they move again.
    private func checkIdle() {
        guard !denied else { return }               // need location services on
        guard last != nil else { return }            // need at least one real fix
        guard !idlePromptSent else { return }        // only once per idle stretch
        if Date().timeIntervalSince(lastMovement) >= idleThreshold {
            idlePromptSent = true
            Notifier.stillWalkingPrompt()
        }
    }

    /// True only when Info.plist declares the "location" UIBackgroundMode.
    private static let hasBackgroundLocationMode: Bool = {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        return modes?.contains("location") ?? false
    }()

    func stop() {
        manager.stopUpdatingLocation()
        idleTimer?.invalidate()
        idleTimer = nil
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for loc in locations {
            // Reject low-quality or stale fixes that cause phantom distance.
            guard loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 20 else { continue }
            guard abs(loc.timestamp.timeIntervalSinceNow) < 5 else { continue }

            guard let previous = last else {
                // First good fix: use it as the reference, don't count it as distance.
                last = loc
                continue
            }
            let step = loc.distance(from: previous)
            // Ignore jitter (< 3 m) and impossible teleports (> 50 m between updates).
            if step >= 3, step < 50 {
                distanceMeters += step
                last = loc
                lastMovement = Date()     // they're moving; reset the idle clock
                idlePromptSent = false
            } else if step >= 50 {
                // Likely a GPS jump; reset the reference without adding the jump.
                last = loc
            }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        denied = manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted
    }
}
