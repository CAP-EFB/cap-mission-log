import Foundation
import CoreLocation

/// Live GPS while the app is open: whether there is a fix and how good it is,
/// for the header, the stamp in Notes and new entries. (The flight track in the
/// background is TrackRecorder's.)
final class LocationService: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = LocationService()
    enum State: String { case off, searching, on, denied, unavailable }
    struct Fix { let lat, lon, accuracy: Double; let at: Date; var seen: Date }

    @Published private(set) var state: State = .off
    @Published private(set) var last: Fix?
    /// Called on every new fix (the Live Activity follows the grid).
    var onFix: ((Fix) -> Void)?
    private let manager = CLLocationManager()
    private static let freshFor: TimeInterval = 20

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
    }

    /// The position, if one arrived recently enough to call current.
    var fresh: Fix? {
        guard let f = last, Date().timeIntervalSince(f.seen) < Self.freshFor else { return nil }
        return f
    }

    func start() {
        guard state == .off || state == .denied else { return }
        state = .searching
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.startUpdatingLocation()
    }

    func stop() {
        manager.stopUpdatingLocation()
        state = .off
    }

    /// One position now (fresh or the next to arrive), or nil after the timeout.
    func request(timeout: TimeInterval = 15, _ done: @escaping (Fix?) -> Void) {
        if let f = fresh { done(f); return }
        let wasOff = state == .off
        if wasOff { start() }
        var answered = false
        var observer: NSObjectProtocol?
        observer = NotificationCenter.default.addObserver(forName: .missionLogFix, object: nil, queue: .main) { _ in
            guard !answered, let f = self.fresh else { return }
            answered = true
            if let observer { NotificationCenter.default.removeObserver(observer) }
            done(f)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
            guard !answered else { return }
            answered = true
            if let observer { NotificationCenter.default.removeObserver(observer) }
            done(nil)
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last, l.horizontalAccuracy >= 0 else { return }
        let fix = Fix(lat: l.coordinate.latitude, lon: l.coordinate.longitude, accuracy: l.horizontalAccuracy, at: l.timestamp, seen: Date())
        last = fix
        state = .on
        onFix?(fix)
        NotificationCenter.default.post(name: .missionLogFix, object: nil)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as? CLError)?.code == .denied { stop(); state = .denied }
        else if state != .on { state = .searching }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .denied, .restricted: manager.stopUpdatingLocation(); state = .denied
        case .authorizedWhenInUse, .authorizedAlways: if state == .denied { state = .searching; manager.startUpdatingLocation() }
        default: break
        }
    }

    /// The header's word for the GPS, and how good it is (ok, warn, bad, off).
    var status: (text: String, level: String) {
        switch state {
        case .denied: return ("GPS denied", "bad")
        case .unavailable: return ("No GPS", "off")
        case .off: return ("GPS off", "off")
        default:
            if let f = fresh {
                let m = Int(f.accuracy.rounded())
                return ("±" + (m >= 1000 ? String(format: "%.1f km", Double(m) / 1000) : "\(m) m"), m <= 50 ? "ok" : "warn")
            }
            return (state == .on ? "GPS lost" : "GPS searching", "warn")
        }
    }
}

extension Notification.Name {
    static let missionLogFix = Notification.Name("MissionLogFix")
}

/// CAP grids (CAP Mission Aircrew Reference Text, Volume I, June 2024).
enum CapGrid {
    /// Sectional grid limits, Table 8-1: id, north, south, west, east (west longitudes positive).
    static let sectionals: [(String, Double, Double, Double, Double)] = [
        ("SEA", 49, 44.5, 125, 117), ("GTF", 49, 44.5, 117, 109), ("BIL", 49, 44.5, 109, 101),
        ("MSP", 49, 44.5, 101, 93), ("GRB", 48.25, 44, 93, 85), ("LHN", 48, 44, 85, 77),
        ("MON", 48, 44, 77, 69), ("HFX", 48, 44, 69, 61), ("LMT", 44.5, 40, 125, 117),
        ("SLC", 44.5, 40, 117, 109), ("CYS", 44.5, 40, 109, 101), ("OMA", 44.5, 40, 101, 93),
        ("ORD", 44, 40, 93, 85), ("DET", 44, 40, 85, 77), ("NYC", 44, 40, 77, 69),
        ("SFO", 40, 36, 125, 118), ("LAS", 40, 35.75, 118, 111), ("DEN", 40, 35.75, 111, 104),
        ("ICT", 40, 36, 104, 97), ("MKC", 40, 36, 97, 90), ("STL", 40, 36, 91, 84),
        ("CVG", 40, 36, 85, 78), ("DCA", 40, 36, 79, 72), ("LAX", 36, 32, 121.5, 115),
        ("PHX", 35.75, 31.25, 116, 109), ("ABQ", 36, 32, 109, 102), ("DFW", 36, 32, 102, 95),
        ("MEM", 36, 32, 95, 88), ("ATL", 36, 32, 88, 81), ("CLT", 36, 32, 81, 75),
        ("ELP", 32, 28, 109, 103), ("SAT", 32, 28, 103, 97), ("HOU", 32, 28, 97, 91),
        ("MSY", 32, 28, 91, 85), ("JAX", 32, 28, 85, 79), ("BRO", 28, 24, 103, 97),
        ("MIA", 28, 24, 83, 77)]

    /// "SEA 171 B": sectional, grid number, quarter (A NW, B NE, C SW, D SE); "" outside the charts.
    static func name(_ lat: Double, _ lon: Double) -> String {
        guard lat.isFinite, lon.isFinite else { return "" }
        let lonW = -lon
        var chart: (String, Double, Double, Double, Double)?
        for c in sectionals where lat <= c.1 && lat >= c.2 && lonW <= c.3 && lonW >= c.4 {
            if chart == nil || c.3 > chart!.3 { chart = c }
        }
        guard let (id, north, _, west, east) = chart else { return "" }
        let down = step(north - lat), across = step(west - lonW)
        let cols = Int(((west - east) * 4).rounded())
        let number = (down / 2) * cols + across / 2 + 1
        let quarter = Array("ABCD")[(down % 2) * 2 + (across % 2)]
        return "\(id) \(number) \(quarter)"
    }

    /// "36102ADB": the one-degree block by its south-east corner, then 30, 15 and
    /// 7.5-minute halves (A NW, B NE, C SW, D SE). North latitude, west longitude only.
    static func cell(_ lat: Double, _ lon: Double) -> String {
        guard lat.isFinite, lon.isFinite, lat >= 0, lon <= 0 else { return "" }
        let lonW = -lon
        let bLat = Int(lat.rounded(.down)), bLon = Int(lonW.rounded(.down))
        let down = Swift.min(7, step(Double(bLat + 1) - lat)), across = Swift.min(7, step(Double(bLon + 1) - lonW))
        var letters = ""
        for shift in [2, 1, 0] { letters.append(Array("ABCD")[((down >> shift) & 1) * 2 + ((across >> shift) & 1)]) }
        return Util.pad2(bLat) + String(format: "%03d", bLon) + letters
    }

    /// ceil(round(v × 8 × 1e6) / 1e6) − 1, at least 0: as the page counts steps.
    private static func step(_ v: Double) -> Int {
        Swift.max(0, Int(((v * 8 * 1e6).rounded() / 1e6).rounded(.up)) - 1)
    }
}
