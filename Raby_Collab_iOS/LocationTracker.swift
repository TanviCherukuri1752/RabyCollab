import CoreLocation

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
        // Requires the "Location updates" background mode (see README).
        manager.allowsBackgroundLocationUpdates = true
        manager.pausesLocationUpdatesAutomatically = false
        manager.startUpdatingLocation()
    }

    func stop() {
        manager.stopUpdatingLocation()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for loc in locations where loc.horizontalAccuracy >= 0 && loc.horizontalAccuracy < 30 {
            if let last { distanceMeters += loc.distance(from: last) }
            last = loc
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        denied = manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted
    }
}
