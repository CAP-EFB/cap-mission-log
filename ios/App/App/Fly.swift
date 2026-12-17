import UIKit
import SwiftUI
import MapKit
import PhotosUI

/* Fly: the chart filling the screen, with the sortie's controls over it. The
   next flight action and grouped Flight / Search checkpoints are down the
   right; completed flight phases collapse. Search events repeat and any
   checkpoint can be marked Not used. OPS status is at the top; zoom, centre
   and the chart switch, OPS normal/flag and the flight log are at the bottom.
   The log sheet is one chronological timeline of checkpoints, observations
   and OPS checks. */

// MARK: - What is logged in the air

enum Checkpoints {
    enum Group { case flight, search }
    struct Item {
        let kind, label, icon: String
        let group: Group
        let repeatable: Bool
    }

    static let quick: [Item] = [
        .init(kind: "engine-start", label: "Engine Start", icon: "power", group: .flight, repeatable: false),
        .init(kind: "wheels-up", label: "Wheels Up", icon: "airplane.departure", group: .flight, repeatable: false),
        .init(kind: "in-area", label: "In Area", icon: "arrow.right.to.line", group: .search, repeatable: true),
        .init(kind: "on-target", label: "On Target", icon: "scope", group: .search, repeatable: true),
        .init(kind: "out-of-area", label: "Out of Area", icon: "arrow.right.square", group: .search, repeatable: true),
        .init(kind: "wheels-down", label: "Wheels Down", icon: "airplane.arrival", group: .flight, repeatable: false),
        .init(kind: "shut-down", label: "Shut Down", icon: "stop.circle", group: .flight, repeatable: false)]
    static let flight = quick.filter { $0.group == .flight }
    static let search = quick.filter { $0.group == .search }
    static let timeKey: [String: String] = ["engine-start": "engineStart", "wheels-up": "wheelsUp", "in-area": "inArea",
        "out-of-area": "outOfArea", "wheels-down": "wheelsDown", "shut-down": "shutDown"]
    static let events = ["Engine Start", "Wheels Up", "In Area", "On Target", "Out of Area", "Wheels Down", "Shut Down",
                         "Radio check", "Photo", "Contact", "Divert", "Notes"]

    static func entries(_ log: Sortie, kind: String) -> [JSON] {
        log.entries.filter { Util.str($0["kind"]) == kind && !Util.str($0["time"]).isEmpty }
    }
    static func entry(_ log: Sortie, kind: String) -> JSON? { entries(log, kind: kind).first }
    static func latestEntry(_ log: Sortie, kind: String) -> JSON? { entries(log, kind: kind).last }
    static func count(_ log: Sortie, kind: String) -> Int { entries(log, kind: kind).count }

    static func isSkipped(_ log: Sortie, kind: String) -> Bool {
        ((log.json["skippedCheckpoints"] as? [String]) ?? []).contains(kind)
    }

    /// The next flight phase after the furthest one reached. Search events are
    /// optional and never hold the flight sequence back.
    static func next(_ log: Sortie) -> Item? {
        let phases = flight.filter { !isSkipped(log, kind: $0.kind) }
        let reached = phases.indices.filter { latestEntry(log, kind: phases[$0].kind) != nil }
        guard let last = reached.max() else { return phases.first }
        guard let next = phases.indices.first(where: { $0 > last && latestEntry(log, kind: phases[$0].kind) == nil }) else { return nil }
        return phases[next]
    }
}

extension AppState {
    /// The position for a new entry: the live fix, else the last one logged.
    func startPosition(_ log: Sortie) -> (lat: String, lon: String, fix: LocationService.Fix?) {
        if let f = LocationService.shared.fresh {
            return (Coord.format(f.lat, isLat: true), Coord.format(f.lon, isLat: false), f)
        }
        for e in log.entries.reversed() where !Util.str(e["lat"]).isEmpty || !Util.str(e["lon"]).isEmpty {
            return (Util.str(e["lat"]), Util.str(e["lon"]), nil)
        }
        return ("", "", nil)
    }

    /// A checkpoint stamped now; returns its id (nil when a one-shot checkpoint was already there).
    @discardableResult
    func stampCheckpoint(_ item: Checkpoints.Item) -> String? {
        guard let log = activeSortie else { return nil }
        guard !log.closed else {
            Toaster.shared.show("Sortie closed · reopen it on Close to log")
            return nil
        }
        if !item.repeatable, Checkpoints.latestEntry(log, kind: item.kind) != nil { return nil }
        let before = log.json["times"]
        let pos = startPosition(log)
        let source = pos.fix != nil ? "gps" : (pos.lat.isEmpty && pos.lon.isEmpty ? "pending" : "last")
        var entry: JSON = ["id": Util.uid(), "kind": item.kind, "event": item.label, "time": Zulu.now(),
                           "hobbs": log.lastHobbs, "lat": pos.lat, "lon": pos.lon, "note": "", "createdAt": Util.now(),
                           "positionSource": source]
        if let f = pos.fix {
            entry["gpsAccuracy"] = Int(f.accuracy.rounded())
            entry["gpsTime"] = Zulu.fmt(Zulu.hhmm(f.at))
        }
        let id = Util.str(entry["id"])
        updateLog(log.id) { j in
            var d = SortieDoc(root: j)
            d.set("entries", log.entries + [entry])
            if let key = Checkpoints.timeKey[item.kind] { d.set("times." + key, ["time": entry["time"]!, "hobbs": entry["hobbs"]!]) }
            j = d.root
        }
        if pos.fix == nil, (setting("gpsLive") as? Bool) ?? true { fillPositionLater(entry: id) }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let logId = log.id
        let summary = item.label + " logged · " + Zulu.fmt(Util.str(entry["time"])) + " · " + positionSummary(entry)
        Toaster.shared.show(summary, action: "Undo") {
            self.updateLog(logId) { j in
                var d = SortieDoc(root: j)
                d.set("entries", Sortie(json: j).entries.filter { Util.str($0["id"]) != id })
                if let before { d.set("times", before) }
                j = d.root
            }
        }
        return id
    }

    /// How a stored entry's position was obtained, for the log and its feedback.
    func positionSummary(_ json: JSON) -> String {
        let lat = Util.str(json["lat"]), lon = Util.str(json["lon"])
        switch Util.str(json["positionSource"]) {
        case "gps":
            if let accuracy = Util.num(json["gpsAccuracy"]) { return "GPS ±\(Int(accuracy.rounded())) m" }
            return "GPS"
        case "last": return "last logged position"
        case "pending": return lat.isEmpty && lon.isEmpty ? "position pending" : "last logged position"
        case "manual": return "manual position"
        default:
            if let accuracy = Util.num(json["gpsAccuracy"]) { return "GPS ±\(Int(accuracy.rounded())) m" }
            return lat.isEmpty && lon.isEmpty ? "no position" : "position set"
        }
    }

    /// No fix when it was stamped: fill the position when one arrives, unless
    /// the user has since reviewed or edited it.
    func fillPositionLater(entry id: String, observation: Bool = false) {
        LocationService.shared.request { fix in
            guard let fix, let log = self.activeSortie else { return }
            let key = observation ? "observations" : "entries"
            guard let i = log.list(key).firstIndex(where: { Util.str($0["id"]) == id }) else { return }
            let existing = log.list(key)[i]
            guard (existing["positionEdited"] as? Bool) != true, Util.str(existing["positionSource"]) != "manual" else { return }
            self.updateLog(log.id) { j in
                var d = SortieDoc(root: j)
                d.set("\(key).\(i).lat", Coord.format(fix.lat, isLat: true))
                d.set("\(key).\(i).lon", Coord.format(fix.lon, isLat: false))
                d.set("\(key).\(i).gpsAccuracy", Int(fix.accuracy.rounded()))
                d.set("\(key).\(i).gpsTime", Zulu.fmt(Zulu.hhmm(fix.at)))
                d.set("\(key).\(i).positionSource", "gps")
                j = d.root
            }
        }
    }

    /// Saves an entry from the editor; a checkpoint also sets its time and Hobbs.
    func saveEntry(_ values: JSON, id: String?) {
        guard let log = activeSortie, !log.closed else { return }
        updateLog(log.id) { j in
            var d = SortieDoc(root: j)
            var list = Sortie(json: j).entries
            if let id, let i = list.firstIndex(where: { Util.str($0["id"]) == id }) {
                for (k, v) in values { list[i][k] = v }
            } else {
                var e = values
                e["id"] = Util.uid()
                e["createdAt"] = Util.now()
                if e["positionSource"] == nil { e["positionSource"] = "manual" }
                list.append(e)
                if Util.str(e["positionSource"]) == "pending", (setting("gpsLive") as? Bool) ?? true {
                    let newId = Util.str(e["id"])
                    DispatchQueue.main.async { [weak self] in self?.fillPositionLater(entry: newId) }
                }
            }
            d.set("entries", list)
            if let key = Checkpoints.timeKey[Util.str(values["kind"])] {
                d.set("times." + key, ["time": values["time"] ?? "", "hobbs": values["hobbs"] ?? ""])
            }
            j = d.root
        }
        Toaster.shared.show(id == nil ? "Entry added" : "Entry updated")
    }

    func deleteEntry(_ id: String) {
        guard let log = activeSortie, !log.closed, let i = log.entries.firstIndex(where: { Util.str($0["id"]) == id }) else { return }
        let removed = log.entries[i]
        let before = log.json["times"]
        updateLog(log.id) { j in
            var d = SortieDoc(root: j)
            var list = Sortie(json: j).entries
            list.remove(at: i)
            d.set("entries", list)
            if let key = Checkpoints.timeKey[Util.str(removed["kind"])], d.string("times.\(key).time") == Util.str(removed["time"]) {
                d.set("times." + key, ["time": "", "hobbs": ""])
            }
            j = d.root
        }
        let logId = log.id
        Toaster.shared.show("Entry deleted", action: "Undo") {
            self.updateLog(logId) { j in
                var d = SortieDoc(root: j)
                var list = Sortie(json: j).entries
                list.insert(removed, at: min(i, list.count))
                d.set("entries", list)
                if let before { d.set("times", before) }
                j = d.root
            }
        }
    }

    @discardableResult
    func addOpsCheck(normal: Bool = true) -> String? {
        guard let log = activeSortie else { return nil }
        guard !log.closed else {
            Toaster.shared.show("Sortie closed · reopen it on Close to log")
            return nil
        }
        let last = log.list("ops").last
        let op: JSON = ["id": Util.uid(), "time": Zulu.now(), "hobbs": log.lastHobbs,
                        "fuel": last?["fuel"] ?? "", "altimeter": last?["altimeter"] ?? "",
                        "normal": normal, "createdAt": Util.now()]
        updateLog(log.id) { j in j["ops"] = Sortie(json: j).list("ops") + [op] }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        Notify.scheduleOps()
        let logId = log.id, id = Util.str(op["id"])
        let message = (normal ? "OPS check recorded at " : "OPS issue flagged at ") + Zulu.fmt(Util.str(op["time"]))
        Toaster.shared.show(message, action: "Undo") {
            self.updateLog(logId) { j in j["ops"] = Sortie(json: j).list("ops").filter { Util.str($0["id"]) != id } }
        }
        return id
    }

    /// A new observation stays a draft until it has text or a photo.
    func newObservationDraft() -> JSON? {
        guard let log = activeSortie else { return nil }
        guard !log.closed else {
            Toaster.shared.show("Sortie closed · reopen it on Close to log")
            return nil
        }
        let pos = startPosition(log)
        let source = pos.fix != nil ? "gps" : (pos.lat.isEmpty && pos.lon.isEmpty ? "pending" : "last")
        var obs: JSON = ["id": Util.uid(), "time": Zulu.now(), "hobbs": log.lastHobbs, "lat": pos.lat, "lon": pos.lon,
                         "text": "", "photos": [Any](), "createdAt": Util.now(), "positionSource": source]
        if let f = pos.fix {
            obs["gpsAccuracy"] = Int(f.accuracy.rounded())
            obs["gpsTime"] = Zulu.fmt(Zulu.hhmm(f.at))
        }
        return obs
    }

    func addObservation(_ obs: JSON) {
        guard let log = activeSortie, !log.closed else { return }
        updateLog(log.id) { j in j["observations"] = Sortie(json: j).observations + [obs] }
        if Util.str(obs["positionSource"]) == "pending", (setting("gpsLive") as? Bool) ?? true {
            fillPositionLater(entry: Util.str(obs["id"]), observation: true)
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    func setCheckpointSkipped(_ logId: String, kind: String, skipped: Bool) {
        updateLog(logId) { j in
            var list = (j["skippedCheckpoints"] as? [String]) ?? []
            if skipped {
                if !list.contains(kind) { list.append(kind) }
            } else {
                list.removeAll { $0 == kind }
            }
            j["skippedCheckpoints"] = list
        }
    }

    /// The next OPS check, the interval after the last one.
    func nextOpsDue(_ log: Sortie) -> String {
        guard let last = log.list("ops").last, Zulu.valid(Util.str(last["time"])) else { return "" }
        return Zulu.add(Util.str(last["time"]), Int(Util.num(setting("opsInterval")) ?? 30))
    }
}

extension Zulu {
    static func hhmm(_ date: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.hour, .minute], from: date)
        return Util.pad2(c.hour ?? 0) + Util.pad2(c.minute ?? 0)
    }
}

// MARK: - Photos

enum Photos {
    static let max = 6

    /// A photo as the log keeps it: JPEG at most 1600 px, and a 260 px thumbnail.
    static func record(_ image: UIImage) -> JSON? {
        let edge = Swift.max(image.size.width, image.size.height)
        let scale = Swift.min(1, 1600 / edge)
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let full = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(origin: .zero, size: size)); image.draw(in: CGRect(origin: .zero, size: size))
        }
        let ts = Swift.min(1, 260 / Swift.max(size.width, size.height))
        let tsize = CGSize(width: (size.width * ts).rounded(), height: (size.height * ts).rounded())
        let thumb = UIGraphicsImageRenderer(size: tsize).image { _ in full.draw(in: CGRect(origin: .zero, size: tsize)) }
        guard let data = full.jpegData(compressionQuality: 0.82), let tdata = thumb.jpegData(compressionQuality: 0.68) else { return nil }
        return ["id": Util.uid(), "data": "data:image/jpeg;base64," + data.base64EncodedString(),
                "thumb": "data:image/jpeg;base64," + tdata.base64EncodedString(),
                "w": Int(size.width), "h": Int(size.height), "addedAt": Util.now()]
    }

    static func image(_ dataURL: String) -> UIImage? {
        guard let comma = dataURL.firstIndex(of: ","), let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...])) else { return nil }
        return UIImage(data: data)
    }
}

/// The camera, for a photo of what was seen.
struct CameraPicker: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(done) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void
        init(_ done: @escaping (UIImage?) -> Void) { self.done = done }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            done(info[.originalImage] as? UIImage)
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    }
}

// MARK: - The map

/// A position on the recorded track while a flight is replayed.
struct SimulatedPosition {
    let coordinate: CLLocationCoordinate2D
    let course: Double
}

final class SimulatedPoint: NSObject, MKAnnotation {
    @objc dynamic var coordinate: CLLocationCoordinate2D
    init(_ coordinate: CLLocationCoordinate2D) { self.coordinate = coordinate; super.init() }
}

final class FlyMapModel: ObservableObject {
    weak var map: MKMapView?
    var followed = false

    func zoom(_ step: Double) {
        guard let map else { return }
        var r = map.region
        let f = step > 0 ? 0.5 : 2.0
        r.span = MKCoordinateSpan(latitudeDelta: min(80, r.span.latitudeDelta * f), longitudeDelta: min(80, r.span.longitudeDelta * f))
        map.setRegion(r, animated: true)
    }
    func recenter() {
        guard let map else { return }
        if let f = LocationService.shared.fresh {
            map.setCenter(CLLocationCoordinate2D(latitude: f.lat, longitude: f.lon), animated: true)
        } else {
            Toaster.shared.show("No GPS fix yet")
        }
    }
}

struct FlyMap: UIViewRepresentable {
    let log: Sortie
    let layer: ChartLayer
    let model: FlyMapModel
    var simulated: SimulatedPosition? = nil

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = simulated == nil
        map.showsCompass = true
        map.isPitchEnabled = false
        map.pointOfInterestFilter = .excludingAll
        model.map = map
        // start on the search area, the last position logged, or the iPad's position
        if let region = FlyMap.startRegion(log) { map.setRegion(region, animated: false) }
        else if let f = LocationService.shared.fresh {
            map.setRegion(MKCoordinateRegion(center: .init(latitude: f.lat, longitude: f.lon), latitudinalMeters: 60000, longitudinalMeters: 60000), animated: false)
        }
        if let simulated {
            let point = SimulatedPoint(simulated.coordinate)
            context.coordinator.simPoint = point
            context.coordinator.simCourse = simulated.course
            map.addAnnotation(point)
            if let rect = FlyMap.trackRect(log) {
                map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 90, left: 20, bottom: 190, right: 110), animated: false)
            }
        }
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        model.map = map
        if let simulated, let point = context.coordinator.simPoint {
            context.coordinator.simCourse = simulated.course
            point.coordinate = simulated.coordinate
            if let view = map.view(for: point) {
                view.transform = CGAffineTransform(rotationAngle: CGFloat(simulated.course) * .pi / 180)
            }
        }
        let c = context.coordinator
        if c.layer != layer {
            c.layer = layer
            map.overlays.filter { $0 is ChartOverlay || $0 is CapGridOverlay }.forEach { map.removeOverlay($0) }
            c.aviation?.clear()
            if layer != .sectional { DispatchQueue.main.async { c.mapView(map, regionDidChangeAnimated: false) } }
            map.insertOverlay(ChartOverlay(layer), at: 0, level: .aboveLabels)
            map.addOverlay(CapGridOverlay(), level: .aboveLabels)
        }
        let key = FlyMap.drawingKey(log)
        if c.drawn != key {
            c.drawn = key
            map.overlays.filter { !($0 is ChartOverlay || $0 is CapGridOverlay || $0 is AirspaceShape) }.forEach { map.removeOverlay($0) }
            map.removeAnnotations(map.annotations.filter { !($0 is MKUserLocation || $0 is AviationPoint || $0 is SimulatedPoint) })
            FlyMap.draw(log, on: map)
        }
    }

    static func drawingKey(_ log: Sortie) -> String {
        [log.id, String(log.track.count), log.s("sar.corners.nw.lat"), log.s("sar.corners.se.lon"), log.s("sar.corners.ne.lat"),
         log.s("sar.corners.sw.lon"), log.s("entry.lat"), log.s("exit.lat"), String(log.entries.count),
         log.entries.map { Util.str($0["lat"]) }.joined()].joined(separator: "|")
    }

    static func point(_ lat: String, _ lon: String) -> CLLocationCoordinate2D? {
        guard let a = Coord.parse(lat, isLat: true), let b = Coord.parse(lon, isLat: false) else { return nil }
        return CLLocationCoordinate2D(latitude: a, longitude: b)
    }

    static func corners(_ log: Sortie) -> [CLLocationCoordinate2D] {
        ["nw", "ne", "se", "sw"].compactMap { point(log.s("sar.corners.\($0).lat"), log.s("sar.corners.\($0).lon")) }
    }

    static func trackRect(_ log: Sortie) -> MKMapRect? {
        let t = log.track.filter { $0.count >= 3 }
        guard t.count > 1 else { return nil }
        let points = t.map { MKMapPoint(CLLocationCoordinate2D(latitude: $0[1], longitude: $0[2])) }
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
        let w = max(maxX - minX, 100), h = max(maxY - minY, 100)
        return MKMapRect(x: minX - w * 0.1, y: minY - h * 0.1, width: w * 1.2, height: h * 1.2)
    }

    static func startRegion(_ log: Sortie) -> MKCoordinateRegion? {
        var pts = corners(log)
        if let p = point(log.s("entry.lat"), log.s("entry.lon")) { pts.append(p) }
        if pts.isEmpty, let last = log.entries.last, let p = point(Util.str(last["lat"]), Util.str(last["lon"])) { pts.append(p) }
        guard !pts.isEmpty else { return nil }
        let lats = pts.map(\.latitude), lons = pts.map(\.longitude)
        let center = CLLocationCoordinate2D(latitude: (lats.min()! + lats.max()!) / 2, longitude: (lons.min()! + lons.max()!) / 2)
        let span = MKCoordinateSpan(latitudeDelta: max(0.3, (lats.max()! - lats.min()!) * 1.6), longitudeDelta: max(0.3, (lons.max()! - lons.min()!) * 1.6))
        return MKCoordinateRegion(center: center, span: span)
    }

    static func draw(_ log: Sortie, on map: MKMapView) {
        let box = corners(log)
        if box.count == 4 {
            let area = MKPolygon(coordinates: box, count: 4)
            area.title = "area"
            map.addOverlay(area, level: .aboveLabels)
        }
        if let fpl = log.json["fpl"] as? JSON, let points = fpl["points"] as? [[Any]] {
            let route = points.compactMap { p -> CLLocationCoordinate2D? in
                guard p.count >= 2, let a = Util.num(p[0]), let b = Util.num(p[1]) else { return nil }
                return .init(latitude: a, longitude: b)
            }
            if route.count > 1 {
                let line = MKPolyline(coordinates: route, count: route.count)
                line.title = "route"
                map.addOverlay(line, level: .aboveLabels)
            }
        }
        let track = log.track.filter { $0.count >= 3 }.map { CLLocationCoordinate2D(latitude: $0[1], longitude: $0[2]) }
        if track.count > 1 {
            let line = MKPolyline(coordinates: track, count: track.count)
            line.title = "track"
            map.addOverlay(line, level: .aboveLabels)
        }
        for (label, path) in [("Entry", "entry"), ("Exit", "exit")] {
            if let p = point(log.s(path + ".lat"), log.s(path + ".lon")) {
                let a = MKPointAnnotation(); a.coordinate = p; a.title = label; map.addAnnotation(a)
            }
        }
        for e in log.entries {
            if let p = point(Util.str(e["lat"]), Util.str(e["lon"])) {
                let a = MKPointAnnotation(); a.coordinate = p
                a.title = Util.str(e["event"]); a.subtitle = Zulu.fmt(Util.str(e["time"]))
                map.addAnnotation(a)
            }
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var layer: ChartLayer?
        var aviation: AviationLayer?
        private var settle: DispatchWorkItem?

        // the FAA's airspace, airports and navaids on Topo and Terrain, once the map settles
        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            settle?.cancel()
            let w = DispatchWorkItem { [weak self, weak mapView] in
                guard let self, let mapView else { return }
                if self.aviation == nil { self.aviation = AviationLayer(map: mapView) }
                if self.layer == .sectional { self.aviation?.clear() } else { self.aviation?.update() }
            }
            settle = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: w)
        }
        var drawn = ""
        var placed = false
        var simPoint: SimulatedPoint?
        var simCourse: Double = 0

        // nothing to start from: the first GPS fix centres the map
        func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
            if let plane = mapView.view(for: userLocation) { turn(plane) }
            guard !placed, let loc = userLocation.location else { return }
            placed = true
            if mapView.region.span.latitudeDelta > 5 {
                mapView.setRegion(MKCoordinateRegion(center: loc.coordinate, latitudinalMeters: 60000, longitudinalMeters: 60000), animated: false)
            }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tiles = overlay as? MKTileOverlay { return MKTileOverlayRenderer(tileOverlay: tiles) }
            if let air = overlay as? AirspaceShape { return AviationLayer.renderer(air) }
            if let poly = overlay as? MKPolygon {
                let r = MKPolygonRenderer(polygon: poly)
                r.strokeColor = UIColor.systemPink
                r.fillColor = UIColor.systemPink.withAlphaComponent(0.08)
                r.lineWidth = 2.5
                return r
            }
            if let line = overlay as? MKPolyline {
                let r = MKPolylineRenderer(polyline: line)
                if line.title == "route" {
                    r.strokeColor = UIColor.systemPurple; r.lineWidth = 2; r.lineDashPattern = [6, 5]
                } else {
                    r.strokeColor = UIColor(red: 0.07, green: 0.44, blue: 0.75, alpha: 0.9); r.lineWidth = 3.5
                }
                return r
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if let point = annotation as? SimulatedPoint, point === simPoint {
                let v = mapView.dequeueReusableAnnotationView(withIdentifier: "sim") as? AircraftAnnotationView
                    ?? AircraftAnnotationView(annotation: annotation, reuseIdentifier: "sim")
                v.annotation = annotation
                v.show(Self.aircraftImage)
                v.canShowCallout = false
                v.displayPriority = .required
                v.zPriority = .max
                v.startGlow()
                v.transform = CGAffineTransform(rotationAngle: CGFloat(simCourse) * .pi / 180)
                return v
            }
            if annotation is MKUserLocation { return aircraftView(annotation, on: mapView) }
            if let av = annotation as? AviationPoint { return AviationLayer.view(av, mapView) }
            let v = mapView.dequeueReusableAnnotationView(withIdentifier: "pt") as? MKMarkerAnnotationView
                ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: "pt")
            v.annotation = annotation
            let t = annotation.title ?? ""
            v.markerTintColor = t == "Entry" ? .systemGreen : t == "Exit" ? .systemRed : UIColor(red: 0.07, green: 0.44, blue: 0.75, alpha: 1)
            v.glyphImage = UIImage(systemName: t == "Entry" || t == "Exit" ? "flag.fill" : "mappin")
            v.displayPriority = .required
            return v
        }

        /// Where the iPad is, shown where its own blue dot was: the supplied top-view
        /// Cessna, in the app's blue with a white halo and a glow that breathes.
        private func aircraftView(_ annotation: MKAnnotation, on map: MKMapView) -> MKAnnotationView {
            let v = map.dequeueReusableAnnotationView(withIdentifier: "aircraft") as? AircraftAnnotationView
                ?? AircraftAnnotationView(annotation: annotation, reuseIdentifier: "aircraft")
            v.annotation = annotation
            v.show(Self.aircraftImage)
            v.canShowCallout = false
            v.displayPriority = .required
            v.zPriority = .max
            v.startGlow()
            turn(v)
            return v
        }

        /// The plane points where the aircraft is flying: its course, when the fix carries one.
        private func turn(_ plane: MKAnnotationView) {
            let course = (plane.annotation as? MKUserLocation)?.location?.course ?? -1
            plane.transform = course.isFinite && course >= 0
                ? CGAffineTransform(rotationAngle: CGFloat(course) * .pi / 180)
                : .identity
        }

        private static let aircraftImage: UIImage? = {
            guard let drawn = UIImage(named: "AircraftTop") else { return nil }
            let w: CGFloat = 36, h = w * drawn.size.height / max(drawn.size.width, 1)
            let plane = drawn.withTintColor(UIColor(Theme.blue), renderingMode: .alwaysTemplate)
            return UIGraphicsImageRenderer(size: CGSize(width: w, height: h)).image { _ in
                let c = UIGraphicsGetCurrentContext()!
                c.setShadow(offset: .zero, blur: 2.5, color: UIColor.white.withAlphaComponent(0.95).cgColor)
                plane.draw(in: CGRect(x: 0, y: 0, width: w, height: h))
                c.setShadow(offset: .zero, blur: 0, color: nil)   // the drawn outline again, crisp over its own halo
                plane.draw(in: CGRect(x: 0, y: 0, width: w, height: h))
            }
        }()
    }
}

/// The aircraft's position plane: blue, with a soft glow that pulses so it is
/// easy to pick out on a busy chart.
final class AircraftAnnotationView: MKAnnotationView {
    private let glow = UIView()
    private let plane = UIImageView()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 64, height: 64)
        backgroundColor = .clear
        clipsToBounds = false

        let gradient = CAGradientLayer()
        gradient.frame = bounds
        gradient.type = .radial
        gradient.colors = [UIColor(Theme.blue).withAlphaComponent(0.6).cgColor, UIColor(Theme.blue).withAlphaComponent(0).cgColor]
        gradient.locations = [0, 1]
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        glow.frame = bounds
        glow.isUserInteractionEnabled = false
        glow.layer.addSublayer(gradient)
        addSubview(glow)

        plane.contentMode = .scaleAspectFit
        plane.isUserInteractionEnabled = false
        addSubview(plane)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        glow.frame = bounds
        glow.layer.sublayers?.first?.frame = glow.bounds
        show(plane.image)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        startGlow()
    }

    func show(_ image: UIImage?) {
        plane.image = image
        guard let image, image.size.width > 0 else { plane.frame = .zero; return }
        let w: CGFloat = 36
        let h = w * image.size.height / image.size.width
        plane.frame = CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
    }

    /// The glow is its own radial view inside the annotation: MapKit clips a
    /// layer shadow outside the annotation's bounds, so a shadow glow never showed.
    func startGlow() {
        glow.layer.removeAnimation(forKey: "pulse")
        glow.alpha = 0.8
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 0.25
        pulse.toValue = 1.0
        pulse.duration = 1.2
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        glow.layer.add(pulse, forKey: "pulse")
    }
}

// MARK: - The screen

struct FlyScreen: View {
    @ObservedObject var app = AppState.shared
    @ObservedObject var gps = LocationService.shared
    @StateObject private var map = FlyMapModel()
    let dark: Bool
    @State private var showLog = false
    @State private var editing: EntryEdit?
    @State private var hobbsFor: String?
    @State private var observing: ObservationEdit?
    @State private var showCompleted = false
    private var c: MissionsPalette { .of(dark) }

    struct EntryEdit: Identifiable { let id: String; let entryId: String? }
    struct ObservationEdit: Identifiable { let id: String; let draft: JSON? }

    var body: some View {
        if let log = app.activeSortie {
            ZStack(alignment: .topLeading) {
                FlyMap(log: log, layer: ChartLayer.current, model: map).ignoresSafeArea(edges: [.horizontal, .bottom])   // under the glass tab bar
                VStack(alignment: .leading, spacing: 10) {
                    opsChip(log)
                    if log.closed {
                        Label("Closed · reopen to log", systemImage: "lock.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .glass(in: Capsule())
                            .environment(\.colorScheme, .dark)
                    }
                    if let f = gps.fresh {
                        positionCard(f)
                    } else {
                        noPositionCard
                    }
                }
                .padding(14)
                rail(log)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(14)
                bottomBar(log)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(14)
                    .aboveTabBar()
            }
            .sheet(isPresented: $showLog) {
                FlightLogSheet(dark: dark,
                               edit: { id in showLog = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { editing = EntryEdit(id: id, entryId: id) } },
                               observe: { id in showLog = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { observing = ObservationEdit(id: id, draft: nil) } },
                               stamp: { item in showLog = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { logCheckpoint(item) } })
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(item: $editing) { e in EntryEditor(entryId: e.entryId, dark: dark) }
            .sheet(item: $observing) { o in
                ObservationEditor(obsId: o.id, draft: o.draft, dark: dark)
                    .presentationDetents([.medium, .large])
            }
            .onAppear {
                #if DEBUG
                // Simulator checks: "-showLog YES" opens the timeline, "-newObservation YES" a draft.
                if UserDefaults.standard.bool(forKey: "showLog") { showLog = true }
                if UserDefaults.standard.bool(forKey: "newObservation"), let draft = app.newObservationDraft() {
                    observing = ObservationEdit(id: Util.str(draft["id"]), draft: draft)
                }
                #endif
            }
        }
    }

    private func positionCard(_ f: LocationService.Fix) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(Coord.format(f.lat, isLat: true) + "   " + Coord.format(f.lon, isLat: false))
                .font(.system(.headline, design: .monospaced)).foregroundStyle(.white)
            let grid = [CapGrid.name(f.lat, f.lon), CapGrid.cell(f.lat, f.lon)].filter { !$0.isEmpty }.joined(separator: " · ")
            Text((grid.isEmpty ? "" : grid + " · ") + "±\(Int(f.accuracy.rounded())) m · " + ChartLayer.current.attribution)
                .font(.caption).foregroundStyle(.white.opacity(0.75))
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .glass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .environment(\.colorScheme, .dark)
    }

    private var noPositionCard: some View {
        let live = (app.setting("gpsLive") as? Bool) ?? true
        return VStack(alignment: .leading, spacing: 3) {
            Label(live ? (gps.status.text.isEmpty ? "No GPS fix" : gps.status.text) : "Live GPS is off",
                  systemImage: live ? "location.slash" : "location.slash.fill")
                .font(.headline)
            Text(live ? "New entries use the last logged position until a fix arrives." : "Turn Live GPS on in Settings to stamp new entries.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.75))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .glass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
    }

    private func opsChip(_ log: Sortie) -> some View {
        let ops = log.list("ops")
        let text: String, color: Color
        if let last = ops.last {
            let t = Util.str(last["time"])
            let interval = Int(Util.num(app.setting("opsInterval")) ?? 30)
            let since = Zulu.minutes(t).map { (Zulu.minutes(Zulu.now())! - $0 + 1440) % 1440 }
            if let since, since < 480, since > interval + 4 {
                (text, color) = ("OPS check due · last " + Zulu.fmt(t), .orange)
            } else {
                let next = app.nextOpsDue(log)
                if (last["normal"] as? Bool ?? true) {
                    (text, color) = ("OPS normal " + Zulu.fmt(t) + (next.isEmpty ? "" : " · next " + Zulu.fmt(next)), .green)
                } else {
                    (text, color) = ("OPS flagged " + Zulu.fmt(t) + (next.isEmpty ? "" : " · next " + Zulu.fmt(next)), .orange)
                }
            }
        } else {
            (text, color) = ("No OPS checks yet", .gray)
        }
        return HStack(spacing: 8) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(text).font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .glass(in: Capsule())
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("OPS status: " + text)
    }

    private func rail(_ log: Sortie) -> some View {
        let next = Checkpoints.next(log)
        let completed = Checkpoints.flight.filter { Checkpoints.latestEntry(log, kind: $0.kind) != nil || Checkpoints.isSkipped(log, kind: $0.kind) }.count
        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                if let next {
                    Text("NEXT").font(.caption2.weight(.heavy)).tracking(1.2).foregroundStyle(.white.opacity(0.75))
                    Button { activate(next, log) } label: { nextRailLabel(next) }
                        .glassTile(prominent: true)
                        .disabled(log.closed)
                        .accessibilityLabel("Next: \(next.label)")
                        .accessibilityHint("Logs this checkpoint now")
                }
                railGroup("Flight", Checkpoints.flight.filter {
                    $0.kind != next?.kind && (showCompleted || (Checkpoints.latestEntry(log, kind: $0.kind) == nil && !Checkpoints.isSkipped(log, kind: $0.kind)))
                }, log: log)
                railGroup("Search", Checkpoints.search, log: log)
                if completed > 0 {
                    Button { withAnimation { showCompleted.toggle() } } label: {
                        Text(showCompleted ? "Hide completed" : "Completed · \(completed)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 76)
                    }
                    .buttonStyle(.plain)
                }
                Button { editing = EntryEdit(id: "new", entryId: nil) } label: { railLabel("+ Checkpoint", "flag", time: nil, count: 0, skipped: false) }
                    .glassTile()
                    .disabled(log.closed)
                Button {
                    if let draft = app.newObservationDraft() {
                        observing = ObservationEdit(id: Util.str(draft["id"]), draft: draft)
                    }
                } label: {
                    railLabel("+ Observation", "eye", time: log.observations.isEmpty ? nil : "\(log.observations.count)", count: 0, skipped: false)
                }
                .glassTile()
                .disabled(log.closed)
            }
        }
        .frame(width: 92)
        .padding(.bottom, 148)   // clear of the bottom bar and the tab bar
        .popover(isPresented: Binding(get: { hobbsFor != nil }, set: { if !$0 { hobbsFor = nil } }), arrowEdge: .trailing) {
            if let id = hobbsFor { HobbsKeypad(entryId: id, dark: dark) { hobbsFor = nil } }
        }
    }

    private func railGroup(_ title: String, _ items: [Checkpoints.Item], log: Sortie) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !items.isEmpty {
                Text(title.uppercased()).font(.caption2.weight(.heavy)).tracking(1.1)
                    .foregroundStyle(.white.opacity(0.7))
            }
            ForEach(items, id: \.kind) { q in railButton(q, log) }
        }
    }

    private func railButton(_ q: Checkpoints.Item, _ log: Sortie) -> some View {
        let entry = Checkpoints.latestEntry(log, kind: q.kind)
        let done = entry != nil
        let skipped = Checkpoints.isSkipped(log, kind: q.kind)
        let count = Checkpoints.count(log, kind: q.kind)
        return Button { activate(q, log) } label: {
            railLabel(q.label, q.icon, time: done ? Zulu.fmt(Util.str(entry?["time"])) : nil, count: count, skipped: skipped)
        }
        .disabled(log.closed)
        .glassTile(tint: skipped ? .gray : done ? Theme.green : nil)
        .contextMenu {
            if let entry {
                Button { editing = EntryEdit(id: Util.str(entry["id"]), entryId: Util.str(entry["id"])) } label: {
                    Label("Edit latest", systemImage: "pencil")
                }
            }
            if q.repeatable {
                Button { logCheckpoint(q) } label: { Label("Log another", systemImage: "plus") }
            }
            if skipped {
                Button { app.setCheckpointSkipped(log.id, kind: q.kind, skipped: false) } label: {
                    Label("Clear Not used", systemImage: "arrow.uturn.backward")
                }
            } else if !done {
                Button { app.setCheckpointSkipped(log.id, kind: q.kind, skipped: true) } label: {
                    Label("Skip / Not used", systemImage: "minus.circle")
                }
            }
        }
        .accessibilityLabel(q.label + (skipped ? ", not used" : done
            ? ", done at " + Zulu.fmt(Util.str(entry?["time"])) + (count > 1 ? ", \(count) times" : "")
            : ", not logged"))
        .accessibilityHint(done && !q.repeatable ? "Opens the latest entry" : q.repeatable ? "Logs another occurrence" : "Logs this checkpoint now")
    }

    /// One tap logs; a repeatable search event logs another occurrence.
    private func activate(_ item: Checkpoints.Item, _ log: Sortie) {
        if item.repeatable || Checkpoints.latestEntry(log, kind: item.kind) == nil {
            logCheckpoint(item)
        } else if let entry = Checkpoints.latestEntry(log, kind: item.kind) {
            editing = EntryEdit(id: Util.str(entry["id"]), entryId: Util.str(entry["id"]))
        }
    }

    private func logCheckpoint(_ item: Checkpoints.Item) {
        guard let log = app.activeSortie else { return }
        if Checkpoints.isSkipped(log, kind: item.kind) {
            app.setCheckpointSkipped(log.id, kind: item.kind, skipped: false)
        }
        guard let id = app.stampCheckpoint(item) else { return }
        if (app.setting("hobbsPrompt") as? Bool) ?? true { hobbsFor = id }
    }

    private func nextRailLabel(_ item: Checkpoints.Item) -> some View {
        VStack(spacing: 3) {
            Image(systemName: item.icon).font(.system(size: 22, weight: .semibold))
            Text(item.label).font(.caption.weight(.bold)).lineLimit(1).minimumScaleFactor(0.8)
            Text("Tap to log").font(.caption2).opacity(0.75)
        }
        .frame(width: 76, height: 88)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    /// A square logging tile: icon, label, and the time or count under it.
    private func railLabel(_ label: String, _ icon: String, time: String?, count: Int, skipped: Bool) -> some View {
        let status = skipped ? "N/A" : time.map { count > 1 ? "\(count)× · \($0)" : $0 }
        return VStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: 20, weight: .semibold))
            Text(label).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            Text(status ?? " ").font(.caption2.monospacedDigit()).opacity(status == nil ? 0 : 0.85)
        }
        .frame(width: 69, height: 76)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private func bottomBar(_ log: Sortie) -> some View {
        HStack(alignment: .bottom, spacing: 10) {
            Button { app.addOpsCheck() } label: { pill("Log OPS check", "checkmark.circle") }
                .buttonStyle(.plain)
                .disabled(log.closed)
                .accessibilityHint("Records a normal check now. Undo is offered afterwards.")
                .contextMenu {
                    Button { app.addOpsCheck(normal: true) } label: { Label("Log normal", systemImage: "checkmark.circle") }
                    Button { app.addOpsCheck(normal: false) } label: { Label("Flag issue", systemImage: "exclamationmark.triangle") }
                }
            Button { showLog = true } label: {
                pill("Log" + (log.entries.count + log.observations.count > 0 ? " · \(log.entries.count + log.observations.count)" : ""), "list.bullet")
            }
            .buttonStyle(.plain)
            round("flag") { app.addOpsCheck(normal: false) }
                .disabled(log.closed)
                .accessibilityHint("Logs an OPS check marked as an issue")
            Spacer()
            Rectangle().fill(.white.opacity(0.22)).frame(width: 1, height: 36).padding(.horizontal, 4)
            VStack(spacing: 8) {
                round("plus") { map.zoom(1) }
                round("minus") { map.zoom(-1) }
                round("location") { map.recenter() }
            }
            Picker("Chart", selection: Binding(get: { ChartLayer.current }, set: { app.setSetting("chartLayer", $0.rawValue) })) {
                ForEach(ChartLayer.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(width: 280)
            .padding(6)
            .glass(in: Capsule())
        }
        .glassGroup()
        .environment(\.colorScheme, .dark)
    }

    private func pill(_ text: String, _ icon: String) -> some View {
        Label(text, systemImage: icon).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 11)
            .glass(in: Capsule(), interactive: true)
    }

    private func round(_ icon: String, _ run: @escaping () -> Void) -> some View {
        let label = ["plus": "Zoom in", "minus": "Zoom out", "location": "Centre on aircraft", "flag": "Flag OPS issue"][icon] ?? icon
        return Button(action: run) {
            Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 44, height: 44).glass(in: Circle(), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - Hobbs keypad, next to the checkpoint just stamped

struct HobbsKeypad: View {
    @ObservedObject var app = AppState.shared
    let entryId: String
    let dark: Bool
    let done: () -> Void

    /// Engine Start and Shut Down carry a tach reading as well.
    private static let tachKey = ["engine-start": "tachStart", "shut-down": "tachEnd"]

    var body: some View {
        if let log = app.activeSortie, let e = log.entries.first(where: { Util.str($0["id"]) == entryId }) {
            let key = Self.tachKey[Util.str(e["kind"])]
            // Shut Down starts from the Engine Start tach, ready to be adjusted upwards
            let tach = key.map { k in !log.s("times." + k).isEmpty ? log.s("times." + k) : k == "tachEnd" ? log.s("times.tachStart") : "" }
            MeterPad(title: Util.str(e["event"]).isEmpty ? "Hobbs" : Util.str(e["event"]),
                     subtitle: Zulu.fmt(Util.str(e["time"])) + " · " + app.positionSummary(e),
                     readings: [MeterPad.Reading(label: "Hobbs", value: Util.str(e["hobbs"]))] + (tach.map { [MeterPad.Reading(label: "Tach", value: $0)] } ?? []),
                     cancelLabel: "Save without Hobbs") { values in
                if let values {
                    var v = e
                    v["hobbs"] = values[0]
                    app.saveEntry(v, id: entryId)
                    if let key { app.setLogField(log.id, "times." + key, values[1]) }
                }
                done()
            }
        }
    }
}

// MARK: - A log entry: new or edited

struct EntryEditor: View {
    @ObservedObject var app = AppState.shared
    @Environment(\.dismiss) private var dismiss
    let entryId: String?
    let dark: Bool
    @State private var kind = ""
    @State private var time = ""
    @State private var hobbs = ""
    @State private var lat = ""
    @State private var lon = ""
    @State private var event = ""
    @State private var note = ""
    @State private var gpsText = ""
    @State private var positionSource = "pending"
    @State private var positionEdited = false
    @State private var originalLat = ""
    @State private var originalLon = ""
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("Time (UTC)")
                        Spacer()
                        TextField("HHMM", text: $time).keyboardType(.numberPad).multilineTextAlignment(.trailing).monospacedDigit().frame(width: 80)
                        Text("Z").foregroundStyle(.secondary)
                        Button("Now") { time = Zulu.now() }.glassButton().controlSize(.small)
                    }
                    HStack {
                        Text("Hobbs")
                        Spacer()
                        MeterField(label: "Hobbs", value: hobbs, suggestion: app.activeSortie?.lastHobbs ?? "") { hobbs = $0 }
                    }
                }
                Section {
                    coordRow("Latitude", $lat, isLat: true)
                    coordRow("Longitude", $lon, isLat: false)
                    Button {
                        LocationService.shared.request { f in
                            guard let f else { gpsText = "No GPS fix"; return }
                            lat = Coord.format(f.lat, isLat: true); lon = Coord.format(f.lon, isLat: false)
                            gpsText = "GPS ±\(Int(f.accuracy.rounded())) m · " + Zulu.fmt(Zulu.hhmm(f.at))
                        }
                    } label: { Label("Use current position", systemImage: "location") }
                    if !gpsText.isEmpty { Text(gpsText).font(.caption).foregroundStyle(.secondary) }
                } footer: { Text("Position is filled from GPS when there is a fix, otherwise from your last entry. Overwrite it if it is wrong.") }
                Section {
                    if entryId == nil {
                        TextField("Event", text: $event)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack { ForEach(Checkpoints.events, id: \.self) { e in Button(e) { event = e }.glassButton().controlSize(.small) } }
                        }
                    } else {
                        // An entry's type is fixed once logged; only its time,
                        // position and remarks can be corrected.
                        HStack {
                            Text("Event")
                            Spacer()
                            Text(event.isEmpty ? "Log entry" : event).foregroundStyle(.secondary)
                        }
                    }
                    TextField("Remarks", text: $note, axis: .vertical).lineLimit(2...6)
                }
                if let entryId {
                    Section {
                        Button(role: .destructive) { dismiss(); app.deleteEntry(entryId) } label: { Label("Delete entry", systemImage: "trash") }
                    }
                }
            }
            .disabled(app.activeSortie?.closed ?? false)
            .navigationTitle(entryId == nil ? "New log entry" : "Edit log entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.fontWeight(.bold) }
            }
        }
        .onAppear(perform: load)
        .preferredColorScheme(dark ? .dark : .light)
    }

    private func coordRow(_ label: String, _ text: Binding<String>, isLat: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            HStack {
                Text(label)
                Spacer()
                TextField(isLat ? "N 42 30.00" : "W 71 15.00", text: text).multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled().keyboardType(.numbersAndPunctuation).monospacedDigit()
            }
            let h = Coord.help(text.wrappedValue, isLat: isLat)
            Text(h.text).font(.caption2).foregroundStyle(h.error ? .red : .secondary)
        }
    }

    private func load() {
        guard !loaded, let log = app.activeSortie else { return }
        loaded = true
        if let id = entryId, let e = log.entries.first(where: { Util.str($0["id"]) == id }) {
            kind = Util.str(e["kind"]); time = Util.str(e["time"]); hobbs = Util.str(e["hobbs"])
            lat = Util.str(e["lat"]); lon = Util.str(e["lon"]); event = Util.str(e["event"]); note = Util.str(e["note"])
            positionSource = Util.str(e["positionSource"])
            if positionSource.isEmpty { positionSource = e["gpsAccuracy"] != nil ? "gps" : (lat.isEmpty && lon.isEmpty ? "pending" : "manual") }
            positionEdited = (e["positionEdited"] as? Bool) ?? false
            gpsText = app.positionSummary(e)
        } else {
            let p = app.startPosition(log)
            time = Zulu.now(); hobbs = log.lastHobbs; lat = p.lat; lon = p.lon
            positionSource = p.fix != nil ? "gps" : (p.lat.isEmpty && p.lon.isEmpty ? "pending" : "last")
            gpsText = positionSource == "gps" ? "GPS" : (positionSource == "last" ? "Last logged position" : "Position pending")
        }
        originalLat = Coord.parse(lat, isLat: true).map { Coord.format($0, isLat: true) } ?? lat
        originalLon = Coord.parse(lon, isLat: false).map { Coord.format($0, isLat: false) } ?? lon
    }

    private func save() {
        let t = Zulu.normalize(time)
        guard Zulu.valid(t) else { Toaster.shared.show("Enter a valid UTC time (HHMM)"); return }
        let la = lat.trimmingCharacters(in: .whitespaces), lo = lon.trimmingCharacters(in: .whitespaces)
        if !la.isEmpty && Coord.parse(la, isLat: true) == nil { Toaster.shared.show("Latitude is not valid"); return }
        if !lo.isEmpty && Coord.parse(lo, isLat: false) == nil { Toaster.shared.show("Longitude is not valid"); return }
        let norm = { (s: String, isLat: Bool) in Coord.parse(s, isLat: isLat).map { Coord.format($0, isLat: isLat) } ?? s }
        let normLat = norm(la, true), normLon = norm(lo, false)
        var source = positionSource
        var edited = positionEdited
        if normLat != originalLat || normLon != originalLon {
            source = "manual"
            edited = true
        } else if entryId != nil {
            // Opening and saving an existing entry is a review of its position.
            edited = true
        }
        var values: JSON = ["time": t, "hobbs": hobbs.trimmingCharacters(in: .whitespaces), "lat": normLat, "lon": normLon,
                            "event": event.trimmingCharacters(in: .whitespaces).isEmpty ? "Log entry" : event.trimmingCharacters(in: .whitespaces),
                            "note": note.trimmingCharacters(in: .whitespacesAndNewlines), "kind": kind,
                            "positionSource": source]
        if edited { values["positionEdited"] = true }
        app.saveEntry(values, id: entryId)
        dismiss()
    }
}

// MARK: - An observation: what was seen, where, and photos

struct ObservationEditor: View {
    @ObservedObject var app = AppState.shared
    @Environment(\.dismiss) private var dismiss
    let obsId: String
    let draft: JSON?
    let dark: Bool
    @State private var local: JSON
    @State private var camera = false
    @State private var picked: PhotosPickerItem?
    @State private var viewing: UIImage?

    private var isDraft: Bool { draft != nil }
    private var index: Int? { app.activeSortie?.observations.firstIndex { Util.str($0["id"]) == obsId } }

    init(obsId: String, draft: JSON?, dark: Bool) {
        self.obsId = obsId
        self.draft = draft
        self.dark = dark
        _local = State(initialValue: draft ?? [:])
    }

    var body: some View {
        NavigationStack {
            if let log = app.activeSortie {
                let obs = isDraft ? local : (index.flatMap { log.observations[safe: $0] } ?? [:])
                if !obs.isEmpty {
                    let photos = (obs["photos"] as? [JSON]) ?? []
                    Form {
                        Section {
                            HStack {
                                Text(Zulu.fmt(Util.str(obs["time"]))).monospacedDigit()
                                Spacer()
                                Text(app.positionSummary(obs))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            TextField("What did you see? Include altitude, heading, and anything distinctive.",
                                      text: binding("text", log: log), axis: .vertical)
                                .lineLimit(3...10)
                            HStack {
                                Text("Hobbs")
                                Spacer()
                                MeterField(label: "Hobbs", value: Util.str(obs["hobbs"]), suggestion: log.lastHobbs) {
                                    set("hobbs", $0, log: log)
                                }
                            }
                        }
                        Section {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 10) {
                                    ForEach(Array(photos.enumerated()), id: \.offset) { pi, p in
                                        if let img = Photos.image(Util.str(p["thumb"]).isEmpty ? Util.str(p["data"]) : Util.str(p["thumb"])) {
                                            Image(uiImage: img).resizable().scaledToFill().frame(width: 96, height: 72).clipShape(RoundedRectangle(cornerRadius: 10))
                                                .onTapGesture { viewing = Photos.image(Util.str(p["data"])) }
                                                .contextMenu {
                                                    Button(role: .destructive) {
                                                        setPhotos(photos.enumerated().filter { $0.offset != pi }.map(\.element), log: log)
                                                        Toaster.shared.show("Photo removed", action: "Undo") {
                                                            setPhotos(photos, log: log)
                                                        }
                                                    } label: { Label("Remove photo", systemImage: "trash") }
                                                }
                                        }
                                    }
                                }
                            }
                            if photos.count < Photos.max {
                                HStack {
                                    Button { camera = true } label: { Label("Camera", systemImage: "camera") }
                                    Spacer()
                                    PhotosPicker(selection: $picked, matching: .images) { Label("Photo library", systemImage: "photo") }
                                }
                            } else {
                                Text("Up to \(Photos.max) photos per observation").font(.caption).foregroundStyle(.secondary)
                            }
                        } header: { Text("Photos") }
                        Section {
                            Button(role: .destructive) { discard(log: log, obs: obs) } label: {
                                Label(isDraft ? "Discard draft" : "Discard observation", systemImage: "trash")
                            }
                        }
                    }
                    .disabled(log.closed)
                    .navigationTitle("Observation " + (isDraft ? "\((log.observations.count) + 1)" : "\((index ?? 0) + 1)"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { finish(log: log) }.fontWeight(.bold)
                        }
                    }
                    .sheet(isPresented: $camera) { CameraPicker { img in camera = false; if let img { add(img, log: log) } }.ignoresSafeArea() }
                    .onChange(of: picked) { item in
                        guard let item else { return }
                        item.loadTransferable(type: Data.self) { result in
                            if case let .success(data?) = result, let img = UIImage(data: data) {
                                DispatchQueue.main.async { add(img, log: log) }
                            }
                        }
                        picked = nil
                    }
                    .fullScreenCover(item: Binding(get: { viewing.map { PhotoBox(image: $0) } }, set: { viewing = $0?.image })) { box in
                        ZStack(alignment: .topTrailing) {
                            Color.black.ignoresSafeArea()
                            Image(uiImage: box.image).resizable().scaledToFit()
                            Button { viewing = nil } label: { Image(systemName: "xmark.circle.fill").font(.largeTitle).foregroundStyle(.white) }.padding()
                        }
                    }
                } else {
                    Text("Observation not found").foregroundStyle(.secondary).padding()
                }
            }
        }
        .preferredColorScheme(dark ? .dark : .light)
    }

    private func binding(_ key: String, log: Sortie) -> Binding<String> {
        Binding(get: {
            if isDraft { return Util.str(local[key]) }
            guard let i = index else { return "" }
            return Util.str(app.activeSortie?.observations[safe: i]?[key])
        }, set: { value in
            set(key, value, log: log)
        })
    }

    private func set(_ key: String, _ value: Any, log: Sortie) {
        if isDraft { local[key] = value }
        else if let i = index { app.setLog(log.id, "observations.\(i).\(key)", value) }
    }

    private func setPhotos(_ photos: [JSON], log: Sortie) {
        if isDraft { local["photos"] = photos }
        else if let i = index { app.setLog(log.id, "observations.\(i).photos", photos) }
    }

    private func finish(log: Sortie) {
        if isDraft {
            let text = Util.str(local["text"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let photos = (local["photos"] as? [JSON]) ?? []
            if !text.isEmpty || !photos.isEmpty { app.addObservation(local) }
        }
        dismiss()
    }

    private func discard(log: Sortie, obs: JSON) {
        guard !isDraft else { dismiss(); return }
        let at = index ?? 0
        dismiss()
        app.updateLog(log.id) { j in j["observations"] = Sortie(json: j).observations.filter { Util.str($0["id"]) != obsId } }
        Toaster.shared.show("Observation discarded", action: "Undo") {
            app.updateLog(log.id) { j in
                var list = Sortie(json: j).observations
                list.insert(obs, at: min(at, list.count))
                j["observations"] = list
            }
        }
    }

    struct PhotoBox: Identifiable { let id = UUID(); let image: UIImage }

    private func add(_ image: UIImage, log: Sortie) {
        guard let record = Photos.record(image) else { Toaster.shared.show("Could not add that photo"); return }
        let obs: JSON
        if isDraft { obs = local }
        else if let i = index { obs = log.observations[i] }
        else { return }
        let photos = (obs["photos"] as? [JSON]) ?? []
        setPhotos(photos + [record], log: log)
        Toaster.shared.show("Photo added")
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

// MARK: - The flight log: timeline and OPS checks

struct FlightLogSheet: View {
    @ObservedObject var app = AppState.shared
    let dark: Bool
    let edit: (String) -> Void
    let observe: (String) -> Void
    let stamp: (Checkpoints.Item) -> Void
    @State private var expandedOps: Int?

    enum Item: Identifiable {
        case entry(JSON), obs(JSON, Int), ops(JSON, Int)
        var id: String {
            switch self {
            case let .entry(e): return "e" + Util.str(e["id"])
            case let .obs(o, _): return "o" + Util.str(o["id"])
            case let .ops(o, _): return "p" + Util.str(o["id"])
            }
        }
        var time: String {
            switch self { case let .entry(e): return Util.str(e["time"]); case let .obs(o, _): return Util.str(o["time"]); case let .ops(o, _): return Util.str(o["time"]) }
        }
        var at: Double {
            switch self { case let .entry(e): return Util.num(e["createdAt"]) ?? 0; case let .obs(o, _): return Util.num(o["createdAt"]) ?? 0; case let .ops(_, i): return Double(i) }
        }
    }

    var body: some View {
        NavigationStack {
            if let log = app.activeSortie {
                List {
                    Section { summary(log) }
                    Section("Timeline") {
                        let items = timeline(log)
                        if items.isEmpty {
                            Text("Checkpoints you tap, observations you add and OPS checks appear here, in time order.").foregroundStyle(.secondary)
                        }
                        ForEach(items) { row($0, log: log) }
                        if let next = Checkpoints.next(log), !log.closed {
                            Button { stamp(next) } label: {
                                HStack {
                                    Text("Next").font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                                    Image(systemName: next.icon).foregroundStyle(.secondary)
                                    VStack(alignment: .leading) {
                                        Text(next.label).foregroundStyle(.secondary)
                                        Text("Tap to stamp it now").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        Button { app.addOpsCheck() } label: { Label("Record OPS check", systemImage: "plus.circle") }
                            .contextMenu {
                                Button { app.addOpsCheck(normal: true) } label: { Label("Log normal", systemImage: "checkmark.circle") }
                                Button { app.addOpsCheck(normal: false) } label: { Label("Flag issue", systemImage: "exclamationmark.triangle") }
                            }
                    }
                }
                .disabled(log.closed)
                .navigationTitle("Flight log")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .preferredColorScheme(dark ? .dark : .light)
    }

    private func timeline(_ log: Sortie) -> [Item] {
        var items: [Item] = log.entries.map { .entry($0) }
        items += log.observations.enumerated().map { .obs($0.element, $0.offset) }
        items += log.list("ops").enumerated().map { .ops($0.element, $0.offset) }
        return items.sorted { a, b in
            if let x = Zulu.minutes(a.time), let y = Zulu.minutes(b.time), x != y { return x < y }
            return a.at < b.at
        }
    }

    private func summary(_ log: Sortie) -> some View {
        let start = log.time("engineStart"), end = log.time("shutDown")
        let engine = Zulu.valid(start) ? Zulu.diff(start, Zulu.valid(end) ? end : Zulu.now()) : nil
        let next = app.nextOpsDue(log)
        return HStack {
            stat(Zulu.valid(end) ? "Engine time" : "Engine running", Zulu.duration(engine))
            stat("Checkpoints", "\(log.entries.count)")
            stat("Observations", "\(log.observations.count)")
            stat("OPS checks", "\(log.list("ops").count)" + (next.isEmpty || Zulu.valid(end) ? "" : " · next " + Zulu.fmt(next)))
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline.monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func row(_ item: Item, log: Sortie) -> some View {
        switch item {
        case let .entry(e):
            let q = Checkpoints.quick.first { $0.kind == Util.str(e["kind"]) }
            Button { edit(Util.str(e["id"])) } label: {
                HStack(alignment: .top) {
                    Text(Zulu.fmt(Util.str(e["time"]))).font(.subheadline.monospacedDigit()).frame(width: 52, alignment: .leading)
                    Image(systemName: q?.icon ?? "flag").foregroundStyle(.blue).frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Util.str(e["event"]).isEmpty ? "Log entry" : Util.str(e["event"])).font(.body.weight(.semibold))
                        let meta = [Util.str(e["hobbs"]).isEmpty ? "" : "Hobbs " + Util.str(e["hobbs"]),
                                    app.positionSummary(e)].filter { !$0.isEmpty }
                        if !meta.isEmpty { Text(meta.joined(separator: " · ")).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                        if !Util.str(e["note"]).isEmpty { Text(Util.str(e["note"])).font(.caption) }
                    }
                }
            }
            .foregroundStyle(.primary)
            .swipeActions { Button(role: .destructive) { app.deleteEntry(Util.str(e["id"])) } label: { Label("Delete", systemImage: "trash") } }
        case let .obs(o, i):
            Button { observe(Util.str(o["id"])) } label: {
                HStack(alignment: .top) {
                    Text(Zulu.fmt(Util.str(o["time"]))).font(.subheadline.monospacedDigit()).frame(width: 52, alignment: .leading)
                    Image(systemName: "eye").foregroundStyle(.orange).frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Observation \(i + 1)").font(.body.weight(.semibold))
                        Text(Util.str(o["text"]).isEmpty ? "No note yet. Tap to add one." : Util.str(o["text"])).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                        Text(app.positionSummary(o)).font(.caption2).foregroundStyle(.secondary)
                        let photos = (o["photos"] as? [JSON]) ?? []
                        if !photos.isEmpty { Label("\(photos.count) photo\(photos.count == 1 ? "" : "s")", systemImage: "photo").font(.caption) }
                    }
                }
            }
            .foregroundStyle(.primary)
        case let .ops(op, i):
            VStack(spacing: 8) {
                Button {
                    expandedOps = expandedOps == i ? nil : i
                } label: {
                    HStack {
                        Text(Zulu.fmt(Util.str(op["time"]))).font(.subheadline.monospacedDigit()).frame(width: 52, alignment: .leading)
                        Image(systemName: (op["normal"] as? Bool ?? true) ? "checkmark.circle" : "exclamationmark.triangle")
                            .foregroundStyle((op["normal"] as? Bool ?? true) ? .green : .orange).frame(width: 22)
                        Text("OPS check \(i + 1)").font(.body.weight(.semibold))
                        Spacer()
                        Text((op["normal"] as? Bool ?? true) ? "Normal" : "Flagged").font(.caption).foregroundStyle(.secondary)
                        Image(systemName: expandedOps == i ? "chevron.up" : "chevron.down").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
                if expandedOps == i { opsRow(log, op, i) }
            }
        }
    }

    private func opsRow(_ log: Sortie, _ op: JSON, _ i: Int) -> some View {
        let path = "ops.\(i)."
        let field = { (key: String, ph: String, kb: UIKeyboardType) in
            TextField(ph, text: Binding(get: { Util.str(app.activeSortie?.list("ops")[safe: i]?[key]) }, set: { app.setLog(log.id, path + key, $0) }))
                .keyboardType(kb).monospacedDigit().textFieldStyle(.roundedBorder)
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Check \(i + 1)").font(.subheadline.weight(.semibold))
                Spacer()
                Toggle("OPS normal", isOn: Binding(get: { app.activeSortie?.list("ops")[safe: i]?["normal"] as? Bool ?? true },
                                                    set: { app.setLog(log.id, path + "normal", $0) }))
                    .fixedSize()
            }
            HStack {
                field("time", "Time", .numberPad)
                MeterField(label: "Hobbs", value: Util.str(app.activeSortie?.list("ops")[safe: i]?["hobbs"]), suggestion: log.lastHobbs,
                           compact: true) { app.setLog(log.id, path + "hobbs", $0) }
                field("fuel", "Fuel", .default)
                field("altimeter", "Altimeter", .numberPad)
            }
        }
        .swipeActions {
            Button(role: .destructive) {
                app.updateLog(log.id) { j in j["ops"] = Sortie(json: j).list("ops").filter { Util.str($0["id"]) != Util.str(op["id"]) } }
            } label: { Label("Delete", systemImage: "trash") }
        }
    }
}
