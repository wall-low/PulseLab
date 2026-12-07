#if os(iOS)
import Foundation
import CoreLocation

/// Одноразовый запрос текущей геолокации на iPhone (When In Use) для точного прогноза погоды в Саратове / Марксе / на трассе.
@MainActor
public final class OneShotLocationFetcher: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocationCoordinate2D?, Never>?

    public override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    public func fetchCoordinate() async -> CLLocationCoordinate2D? {
        if let loc = manager.location, Date().timeIntervalSince(loc.timestamp) < 600 {
            return loc.coordinate
        }
        return await withCheckedContinuation { cont in
            self.continuation = cont
            let status = manager.authorizationStatus
            if status == .notDetermined {
                manager.requestWhenInUseAuthorization()
            } else if status == .authorizedWhenInUse || status == .authorizedAlways {
                manager.requestLocation()
            } else {
                self.continuation = nil
                cont.resume(returning: nil)
            }
        }
    }

    nonisolated public func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            if status == .authorizedWhenInUse || status == .authorizedAlways {
                if self.continuation != nil {
                    self.manager.requestLocation()
                }
            } else if status != .notDetermined {
                self.finish(with: nil)
            }
        }
    }

    nonisolated public func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let coord = locations.last?.coordinate
        Task { @MainActor in
            self.finish(with: coord)
        }
    }

    nonisolated public func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.finish(with: nil)
        }
    }

    private func finish(with coord: CLLocationCoordinate2D?) {
        continuation?.resume(returning: coord)
        continuation = nil
    }
}
#endif
