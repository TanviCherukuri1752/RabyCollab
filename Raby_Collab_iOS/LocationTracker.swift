import CoreLocation
import Combine

/// Adds up walking distance while a walk is active.
final class LocationTracker: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var distanceMeters: Double = 0
    @Published var denied = false

    private let manager = CLLocationManager()
    private var last: CLLocation?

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
        manager.requestWhenInUseAuthorization()
        // Only keep tracking in the background if the app actually has the
        // "Location updates" background mode. Setting this to true without that
        // capability crashes (NSException: !stayUp || CLClientIsBackgroundable).
        if Self.hasBackgroundLocationMode {
            manager.allowsBackgroundLocationUpdates = true
            manager.pausesLocationUpdatesAutomatically = false
        }
        manager.startUpdatingLocation()
    }

    /// True only when Info.plist declares the "location" UIBackgroundMode.
    private static let hasBackgroundLocationMode: Bool = {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        return modes?.contains("location") ?? false
    }()

    func stop() {
        manager.stopUpdatingLocation()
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
