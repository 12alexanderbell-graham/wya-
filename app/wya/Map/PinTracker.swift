import Foundation
import CoreLocation

/// PINS' TRACKING: with your location shared, where you go is drawn as pins on its own map,, at the precision you
/// pick in Map settings: Exact (a new pin past 300 m), City (past 15 km) or About 100 km. Apple's significant-change
/// and visit services do the watching, so it goes on with the app closed when the location is shared Always, and
/// costs almost no battery. Exact also follows a walk through a city: those services wake only every few hundred
/// metres to kilometres and at stops, so Exact adds the phone's own location stream (to 100 m, asked every 100 m,
/// paused by iOS while you stand still, taken up again at the next change or visit). Off stops it at once.
@MainActor
final class PinTracker: NSObject, CLLocationManagerDelegate {
    static let shared = PinTracker()
    private let manager = CLLocationManager()
    private var mode = "off"
    /// iOS paused Exact's stream (you stood still)
    private var paused = false
    static let mapName = "Tracked"
    /// the tracked map is known by its id, so renaming it never makes a second one (it was found by its name; "been"
    /// is never a word in the app, so the old name is renamed once)
    private static let idKey = "wya.pins.trackedMap"

    private override init() {
        super.init()
        manager.delegate = self
        manager.pausesLocationUpdatesAutomatically = true
    }

    /// how far from the last tracked pin a new place must be
    private var step: CLLocationDistance {
        switch mode { case "exact": 300; case "city": 15_000; default: 100_000 }
    }

    /// the setting followed (at launch and whenever it changes)
    func follow(_ m: String) {
        mode = m
        if m != "exact" { walkStop() }
        guard m != "off" else {
            manager.stopMonitoringSignificantLocationChanges()
            manager.stopMonitoringVisits()
            return
        }
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestAlwaysAuthorization()
        case .authorizedWhenInUse: manager.requestAlwaysAuthorization(); start()
        case .authorizedAlways: start()
        default: break
        }
    }

    private func start() {
        guard mode != "off", CLLocationManager.significantLocationChangeMonitoringAvailable() else { return }
        manager.startMonitoringSignificantLocationChanges()
        manager.startMonitoringVisits()
        walk()
    }

    /// EXACT: the location stream that follows a walk, with the app closed too when the location is shared Always
    private func walk() {
        guard mode == "exact" else { return }
        let s = manager.authorizationStatus
        guard s == .authorizedAlways || s == .authorizedWhenInUse else { return }
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 100
        manager.activityType = .other
        manager.allowsBackgroundLocationUpdates = s == .authorizedAlways
        manager.startUpdatingLocation()
    }
    private func walkStop() {
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
    }

    /// the tracked map, made the first time something is tracked
    private func trackedMap() -> UUID {
        let d = UserDefaults.standard
        if let s = d.string(forKey: Self.idKey), let id = UUID(uuidString: s), PinMaps.shared.map(id) != nil { return id }
        if let m = PinMaps.shared.all.first(where: { $0.name == "Where I've been" || $0.name == Self.mapName }) {
            if m.name != Self.mapName { PinMaps.shared.rename(m.id, to: Self.mapName) }
            d.set(m.id.uuidString, forKey: Self.idKey)
            return m.id
        }
        let id = PinMaps.shared.quietly(Self.mapName).id
        d.set(id.uuidString, forKey: Self.idKey)
        return id
    }

    private func took(_ l: CLLocation, when: Date) {
        guard mode != "off", l.horizontalAccuracy >= 0, l.horizontalAccuracy < max(1000, step / 2) else { return }
        let map = trackedMap()
        if let last = PinStore.shared.pins.last(where: { $0.map == map }),
           CLLocation(latitude: last.lat, longitude: last.lon).distance(from: l) < step { return }
        PinStore.shared.track(at: l.coordinate, map: map, when: when)
    }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        Task { @MainActor in
            let s = m.authorizationStatus
            if s == .authorizedAlways || s == .authorizedWhenInUse { self.start() }
        }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations ls: [CLLocation]) {
        let got = ls.map { ($0, $0.timestamp) }
        Task { @MainActor in
            for (l, t) in got { self.took(l, when: t) }
            // (the stream paused while you stood still: a significant change takes it up again)
            if self.paused { self.paused = false; self.walk() }
        }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didVisit v: CLVisit) {
        let l = CLLocation(coordinate: v.coordinate, altitude: 0, horizontalAccuracy: v.horizontalAccuracy, verticalAccuracy: -1, timestamp: v.arrivalDate)
        let when = v.arrivalDate == .distantPast ? Date() : v.arrivalDate
        Task { @MainActor in
            self.took(l, when: when)
            if self.paused { self.paused = false; self.walk() }
        }
    }
    nonisolated func locationManagerDidPauseLocationUpdates(_ m: CLLocationManager) {
        Task { @MainActor in self.paused = true }
    }
    nonisolated func locationManagerDidResumeLocationUpdates(_ m: CLLocationManager) {
        Task { @MainActor in self.paused = false }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}
}
