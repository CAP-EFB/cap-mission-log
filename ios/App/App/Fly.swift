import UIKit
import SwiftUI
import MapKit
import PhotosUI

/* Fly: the chart filling the screen, with the sortie's controls over it. The
   checkpoints down the right (the next one marked, done ones with their
   time), + Checkpoint and + Observation; the OPS status at the top; zoom,
   centre and the chart switch; OPS check and the flight log at the bottom.
   The flight log is a sheet that slides up over the map at half or full
   height: the timeline of checkpoints, observations and OPS checks. */

// MARK: - What is logged in the air

enum Checkpoints {
    struct Item { let kind, label, icon: String }
    static let quick: [Item] = [
        .init(kind: "engine-start", label: "Engine Start", icon: "power"),
        .init(kind: "wheels-up", label: "Wheels Up", icon: "airplane.departure"),
        .init(kind: "in-area", label: "In Area", icon: "arrow.right.to.line"),
        .init(kind: "on-target", label: "On Target", icon: "scope"),
        .init(kind: "out-of-area", label: "Out of Area", icon: "arrow.right.square"),
        .init(kind: "wheels-down", label: "Wheels Down", icon: "airplane.arrival"),
        .init(kind: "shut-down", label: "Shut Down", icon: "stop.circle")]
    static let timeKey: [String: String] = ["engine-start": "engineStart", "wheels-up": "wheelsUp", "in-area": "inArea",
        "out-of-area": "outOfArea", "wheels-down": "wheelsDown", "shut-down": "shutDown"]
    static let events = ["Engine Start", "Wheels Up", "In Area", "On Target", "Out of Area", "Wheels Down", "Shut Down",
                         "Radio check", "Photo", "Contact", "Divert", "Notes"]

    static func entry(_ log: Sortie, kind: String) -> JSON? { log.entries.first { Util.str($0["kind"]) == kind } }
    static func next(_ log: Sortie) -> Item? {
        quick.first { q in Util.str(entry(log, kind: q.kind)?["time"]).isEmpty }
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

    /// A checkpoint stamped now; returns its id (nil when it was already there).
    @discardableResult
    func stampCheckpoint(_ item: Checkpoints.Item) -> String? {
        guard let log = activeSortie, Checkpoints.entry(log, kind: item.kind) == nil else { return nil }
        let before = log.json["times"]
        let pos = startPosition(log)
        var entry: JSON = ["id": Util.uid(), "kind": item.kind, "event": item.label, "time": Zulu.now(),
                           "hobbs": log.lastHobbs, "lat": pos.lat, "lon": pos.lon, "note": "", "createdAt": Util.now()]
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
        Toaster.shared.show(item.label + " logged at " + Zulu.fmt(Util.str(entry["time"])), action: "Undo") {
            self.updateLog(logId) { j in
                var d = SortieDoc(root: j)
                d.set("entries", Sortie(json: j).entries.filter { Util.str($0["id"]) != id })
                if let before { d.set("times", before) }
                j = d.root
            }
        }
        return id
    }

    /// No fix when it was stamped: fill the position when one arrives (unless typed over).
    func fillPositionLater(entry id: String, observation: Bool = false) {
        LocationService.shared.request { fix in
            guard let fix, let log = self.activeSortie else { return }
            let key = observation ? "observations" : "entries"
            guard let i = log.list(key).firstIndex(where: { Util.str($0["id"]) == id }) else { return }
            self.updateLog(log.id) { j in
                var d = SortieDoc(root: j)
                d.set("\(key).\(i).lat", Coord.format(fix.lat, isLat: true))
                d.set("\(key).\(i).lon", Coord.format(fix.lon, isLat: false))
                d.set("\(key).\(i).gpsAccuracy", Int(fix.accuracy.rounded()))
                d.set("\(key).\(i).gpsTime", Zulu.fmt(Zulu.hhmm(fix.at)))
                j = d.root
            }
        }
    }

    /// Saves an entry from the editor; a checkpoint also sets its time and Hobbs.
    func saveEntry(_ values: JSON, id: String?) {
        guard let log = activeSortie else { return }
        updateLog(log.id) { j in
            var d = SortieDoc(root: j)
            var list = Sortie(json: j).entries
            if let id, let i = list.firstIndex(where: { Util.str($0["id"]) == id }) {
                for (k, v) in values { list[i][k] = v }
            } else {
                var e = values
                e["id"] = Util.uid()
                e["createdAt"] = Util.now()
                list.append(e)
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
        guard let log = activeSortie, let i = log.entries.firstIndex(where: { Util.str($0["id"]) == id }) else { return }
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

    func addOpsCheck() {
        guard let log = activeSortie else { return }
        let last = log.list("ops").last
        let op: JSON = ["id": Util.uid(), "time": Zulu.now(), "hobbs": log.lastHobbs,
                        "fuel": last?["fuel"] ?? "", "altimeter": last?["altimeter"] ?? "", "normal": true]
        updateLog(log.id) { j in j["ops"] = Sortie(json: j).list("ops") + [op] }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        Notify.scheduleOps()
        let logId = log.id, id = Util.str(op["id"])
        Toaster.shared.show("OPS check recorded at " + Zulu.fmt(Util.str(op["time"])), action: "Undo") {
            self.updateLog(logId) { j in j["ops"] = Sortie(json: j).list("ops").filter { Util.str($0["id"]) != id } }
        }
    }

    @discardableResult
    func addObservation() -> String? {
        guard let log = activeSortie else { return nil }
        let pos = startPosition(log)
        var obs: JSON = ["id": Util.uid(), "time": Zulu.now(), "hobbs": log.lastHobbs, "lat": pos.lat, "lon": pos.lon,
                         "text": "", "photos": [Any](), "createdAt": Util.now()]
        if let f = pos.fix {
            obs["gpsAccuracy"] = Int(f.accuracy.rounded())
            obs["gpsTime"] = Zulu.fmt(Zulu.hhmm(f.at))
        }
        updateLog(log.id) { j in j["observations"] = Sortie(json: j).observations + [obs] }
        let id = Util.str(obs["id"])
        if pos.fix == nil, (setting("gpsLive") as? Bool) ?? true { fillPositionLater(entry: id, observation: true) }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        return id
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

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.showsCompass = true
        map.isPitchEnabled = false
        map.pointOfInterestFilter = .excludingAll
        model.map = map
        // start on the search area, the last position logged, or the iPad's position
        if let region = FlyMap.startRegion(log) { map.setRegion(region, animated: false) }
        else if let f = LocationService.shared.fresh {
            map.setRegion(MKCoordinateRegion(center: .init(latitude: f.lat, longitude: f.lon), latitudinalMeters: 60000, longitudinalMeters: 60000), animated: false)
        }
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        model.map = map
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
            map.removeAnnotations(map.annotations.filter { !($0 is MKUserLocation || $0 is AviationPoint) })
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

        // nothing to start from: the first GPS fix centres the map
        func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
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
            guard !(annotation is MKUserLocation) else { return nil }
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
    @State private var observing: String?
    private var c: MissionsPalette { .of(dark) }

    struct EntryEdit: Identifiable { let id: String; let entryId: String? }

    var body: some View {
        if let log = app.activeSortie {
            ZStack(alignment: .topLeading) {
                FlyMap(log: log, layer: ChartLayer.current, model: map).ignoresSafeArea(edges: [.horizontal, .bottom])   // under the glass tab bar
                VStack(alignment: .leading, spacing: 10) {
                    opsChip(log)
                    if let f = gps.fresh {
                        positionCard(f)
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
                FlightLogSheet(dark: dark, edit: { id in showLog = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { editing = EntryEdit(id: id, entryId: id) } },
                               observe: { id in showLog = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { observing = id } })
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(item: $editing) { e in EntryEditor(entryId: e.entryId, dark: dark) }
            .sheet(item: Binding(get: { observing.map { EntryEdit(id: $0, entryId: $0) } }, set: { observing = $0?.id })) { o in
                ObservationEditor(obsId: o.id, dark: dark)
                    .presentationDetents([.medium, .large])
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
                (text, color) = ("OPS " + ((last["normal"] as? Bool ?? true) ? "normal " : "flagged ") + Zulu.fmt(t) + (next.isEmpty ? "" : " · next " + Zulu.fmt(next)), .green)
            }
        } else {
            (text, color) = ("No OPS checks yet", .gray)
        }
        return Button { app.addOpsCheck() } label: {
            HStack(spacing: 8) { Circle().fill(color).frame(width: 9, height: 9); Text(text).font(.subheadline.weight(.semibold)) }
                .padding(.horizontal, 14).padding(.vertical, 9)
                .glass(in: Capsule(), interactive: true)
        }
        .buttonStyle(.plain)
        .environment(\.colorScheme, .dark)
    }

    private func rail(_ log: Sortie) -> some View {
        let next = Checkpoints.next(log)
        return VStack(alignment: .trailing, spacing: 8) {
            ForEach(Checkpoints.quick, id: \.kind) { q in
                let entry = Checkpoints.entry(log, kind: q.kind)
                let done = !Util.str(entry?["time"]).isEmpty
                Button {
                    if let entry { editing = EntryEdit(id: Util.str(entry["id"]), entryId: Util.str(entry["id"])) }
                    else if let id = app.stampCheckpoint(q), (app.setting("hobbsPrompt") as? Bool) ?? true { hobbsFor = id }
                } label: {
                    railLabel(q.label, q.icon, time: done ? Zulu.fmt(Util.str(entry?["time"])) : nil, next: q.kind == next?.kind, done: done)
                }
                .buttonStyle(.plain)
                .popover(isPresented: Binding(get: { hobbsFor != nil && Util.str(Checkpoints.entry(log, kind: q.kind)?["id"]) == hobbsFor },
                                              set: { if !$0 { hobbsFor = nil } }), arrowEdge: .trailing) {
                    if let id = hobbsFor { HobbsKeypad(entryId: id, dark: dark) { hobbsFor = nil } }
                }
            }
            Button { editing = EntryEdit(id: "new", entryId: nil) } label: { railLabel("+ Checkpoint", "flag", time: nil, next: false, done: false) }
                .buttonStyle(.plain)
            Button { if let id = app.addObservation() { observing = id } } label: {
                railLabel("+ Observation", "eye", time: log.observations.isEmpty ? nil : "\(log.observations.count)", next: false, done: false)
            }
            .buttonStyle(.plain)
        }
    }

    private func railLabel(_ label: String, _ icon: String, time: String?, next: Bool, done: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).frame(width: 20)
            VStack(alignment: .leading, spacing: 0) {
                Text(label).font(.subheadline.weight(.semibold))
                if let time { Text(time).font(.caption.monospacedDigit()).opacity(0.8) }
            }
            Spacer(minLength: 0)
        }
        .frame(width: 168, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 9)
        // the next checkpoint in the app's blue, those done in green, the rest clear glass
        .glass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), tint: next ? Theme.blue : done ? Theme.green.opacity(0.7) : nil, interactive: true)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private func bottomBar(_ log: Sortie) -> some View {
        HStack(alignment: .bottom, spacing: 10) {
            Button { app.addOpsCheck() } label: { pill("OPS check", "checkmark.circle") }.buttonStyle(.plain)
            Button { showLog = true } label: {
                pill("Log" + (log.entries.count + log.observations.count > 0 ? " · \(log.entries.count + log.observations.count)" : ""), "list.bullet")
            }
            .buttonStyle(.plain)
            Spacer()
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
        Button(action: run) {
            Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 44, height: 44).glass(in: Circle(), interactive: true)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Hobbs keypad, next to the checkpoint just stamped

struct HobbsKeypad: View {
    @ObservedObject var app = AppState.shared
    let entryId: String
    let dark: Bool
    let done: () -> Void
    @State private var hobbs = ""
    @State private var tach = ""
    @State private var onTach = false
    @State private var fresh = true   // a suggested reading: the first digit replaces it
    @State private var problem = ""

    /// Engine Start and Shut Down carry a tach reading as well.
    private static let tachKey = ["engine-start": "tachStart", "shut-down": "tachEnd"]
    private var entry: JSON? { app.activeSortie?.entries.first { Util.str($0["id"]) == entryId } }
    private var tachKey: String? { Self.tachKey[Util.str(entry?["kind"])] }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(Util.str(entry?["event"]).isEmpty ? "Hobbs" : Util.str(entry?["event"])).font(.headline)
                Spacer()
                Text(Zulu.fmt(Util.str(entry?["time"]))).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                meter("Hobbs", hobbs, active: !onTach) { switchTo(tach: false) }
                if tachKey != nil { meter("Tach", tach, active: onTach) { switchTo(tach: true) } }
            }
            .frame(height: tachKey != nil ? 152 : 176)
            let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", ".", "0", "⌫", "−0.1", "Clear", "+0.1"]
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(keys, id: \.self) { k in
                    let aux = k.count > 1 || k == "⌫"
                    Button { press(k) } label: {
                        Text(k).font(aux ? .body.weight(.semibold) : .title2.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .foregroundStyle(aux ? Theme.blue : .primary)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(aux ? Theme.blue.opacity(0.12) : Color.secondary.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                }
            }
            if !problem.isEmpty { Text(problem).font(.footnote).foregroundStyle(.red) }
            Text(tachKey != nil ? "On G1000 aircraft tach is ENG HOURS (ENGINE, then SYSTEM)." : "Type the reading, or adjust the last one with ±0.1.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack {
                Button("Skip") { done() }.glassButton()
                Spacer()
                if tachKey != nil && !onTach {
                    Button("Next: tach") { switchTo(tach: true) }.glassButton(prominent: true)
                } else {
                    Button("Save") { save() }.glassButton(prominent: true)
                }
            }
        }
        .padding(16)
        .frame(width: tachKey != nil ? 340 : 260)
        .onAppear(perform: load)
    }

    private func meter(_ label: String, _ value: String, active: Bool, tap: @escaping () -> Void) -> some View {
        Button(action: tap) { HobbsMeter(title: label == "Tach" ? "TACH" : "HOURS", value: value, active: active, suggested: active && fresh) }
            .buttonStyle(.plain)
            .accessibilityLabel(label + " " + (value.isEmpty ? "not entered" : value))
    }

    private func load() {
        guard let log = app.activeSortie, let e = entry else { return }
        hobbs = Util.str(e["hobbs"])
        if let key = tachKey {
            // Shut Down starts from the Engine Start tach, ready to be adjusted upwards
            let own = log.s("times." + key)
            tach = !own.isEmpty ? own : key == "tachEnd" ? log.s("times.tachStart") : ""
        }
        fresh = true
    }

    private func switchTo(tach: Bool) {
        onTach = tach
        fresh = true
    }

    /// As on a calculator: a suggested reading is replaced by the first digit, while ⌫ and ±0.1 adjust it.
    private func press(_ k: String) {
        problem = ""
        var value = onTach ? tach : hobbs
        let decimals = value.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first?.count ?? 0
        switch k {
        case "+0.1", "−0.1":
            guard let n = Double(value) else { return }
            value = String(format: "%.\(max(1, decimals))f", max(0, n + (k == "+0.1" ? 0.1 : -0.1)))
        case "Clear": value = ""
        case "⌫": if !value.isEmpty { value.removeLast() }
        case ".":
            if fresh || value.isEmpty { value = "0." } else if !value.contains(".") { value += "." }
        default:
            if fresh { value = k }
            else if value.count < 8 && !(value.contains(".") && decimals >= 2) { value += k }
        }
        fresh = false
        if onTach { tach = value } else { hobbs = value }
    }

    private func save() {
        let clean = { (v: String) -> String in var t = v.trimmingCharacters(in: .whitespaces); if t.hasSuffix(".") { t.removeLast() }; return t }
        let h = clean(hobbs), t = clean(tach)
        if !h.isEmpty && Double(h) == nil { problem = "Enter a valid Hobbs reading"; return }
        if tachKey != nil && !t.isEmpty && Double(t) == nil { problem = "Enter a valid tach reading"; return }
        guard let log = app.activeSortie, var v = entry else { done(); return }
        v["hobbs"] = h
        app.saveEntry(v, id: entryId)
        if let key = tachKey { app.setLogField(log.id, "times." + key, t) }
        done()
    }
}

// MARK: - The reading as a panel hour meter

/// A panel hour meter: a square bezel with mounting holes round a black face,
/// the hourglass, an arc and HOURS in white, and a drum counter whose whole
/// hours are white on black and tenths black on white. What has not been
/// typed yet shows as faint zeros; the meter being typed into has a blue ring.
struct HobbsMeter: View {
    let title: String
    let value: String
    let active: Bool
    let suggested: Bool

    /// Whole-hour drums (at least four) and tenth drums (at least one); padding zeros are marked faint.
    private var drums: (whole: [(String, Bool)], tenths: [(String, Bool)]) {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let whole = parts.first ?? "", frac = parts.count > 1 ? parts[1] : ""
        let w = Array(repeating: ("0", true), count: max(0, 4 - whole.count)) + whole.map { (String($0), false) }
        let f = frac.map { (String($0), false) } + Array(repeating: ("0", true), count: max(0, 1 - frac.count))
        return (w, f)
    }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let face = side * 0.86
            ZStack {
                // the bezel
                RoundedRectangle(cornerRadius: side * 0.16, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.27), Color(white: 0.13)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(RoundedRectangle(cornerRadius: side * 0.16, style: .continuous).stroke(Color(white: 0.38), lineWidth: 1))
                ForEach(0..<4, id: \.self) { i in
                    Circle().fill(Color(white: 0.06))
                        .overlay(Circle().stroke(Color(white: 0.32), lineWidth: 1))
                        .frame(width: side * 0.09, height: side * 0.09)
                        .offset(x: (i % 2 == 0 ? -1 : 1) * side * 0.39, y: (i < 2 ? -1 : 1) * side * 0.39)
                }
                // the face
                Circle().fill(Color.black)
                    .overlay(Circle().stroke(Color(white: 0.22), lineWidth: side * 0.025))
                    .frame(width: face, height: face)
                VStack(spacing: side * 0.025) {
                    Image(systemName: "hourglass").font(.system(size: side * 0.1, weight: .bold)).foregroundStyle(.white)
                    Arc().stroke(.white, lineWidth: max(1, side * 0.012)).frame(width: face * 0.62, height: side * 0.06)
                    Text(title).font(.system(size: side * 0.11, weight: .bold)).foregroundStyle(.white)
                    counter(side: side)
                    Spacer().frame(height: side * 0.06)
                }
                .offset(y: side * 0.03)
            }
            .frame(width: side, height: side)
            .overlay(RoundedRectangle(cornerRadius: side * 0.16, style: .continuous).stroke(active ? Theme.blue : .clear, lineWidth: 3))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func counter(side: CGFloat) -> some View {
        let d = drums
        let w = side * 0.105, h = side * 0.15
        return VStack(alignment: .trailing, spacing: 1) {
            HStack(spacing: 1) {
                ForEach(Array(d.whole.enumerated()), id: \.offset) { _, x in drum(x.0, faint: x.1, tenth: false, w: w, h: h) }
                ForEach(Array(d.tenths.enumerated()), id: \.offset) { _, x in drum(x.0, faint: x.1, tenth: true, w: w, h: h) }
            }
            .padding(2)
            .background(Color(white: 0.55))
            .clipShape(RoundedRectangle(cornerRadius: 2))
            Text("1/10").font(.system(size: side * 0.055, weight: .semibold)).foregroundStyle(.white)
        }
    }

    /// One number wheel, shaded top and bottom so it reads as a cylinder.
    private func drum(_ digit: String, faint: Bool, tenth: Bool, w: CGFloat, h: CGFloat) -> some View {
        let ink: Color = tenth ? .black : .white
        return Text(digit)
            .font(.system(size: h * 0.78, weight: .semibold, design: .monospaced))
            .foregroundStyle(faint ? ink.opacity(0.3) : (suggested ? ink.opacity(0.75) : ink))
            .frame(width: w, height: h)
            .background(tenth ? Color.white : Color.black)
            .overlay(LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .clear, location: 0.3),
                                            .init(color: .clear, location: 0.7), .init(color: .black.opacity(0.55), location: 1)],
                                    startPoint: .top, endPoint: .bottom))
    }

    private struct Arc: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: r.minX, y: r.maxY))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY), control: CGPoint(x: r.midX, y: r.minY - r.height))
            return p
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
                        TextField("1234.5", text: $hobbs).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit().frame(width: 110)
                        Button("Last") { hobbs = app.activeSortie?.lastHobbs ?? "" }.glassButton().controlSize(.small)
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
                    TextField("Event", text: $event)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack { ForEach(Checkpoints.events, id: \.self) { e in Button(e) { event = e }.glassButton().controlSize(.small) } }
                    }
                    TextField("Remarks", text: $note, axis: .vertical).lineLimit(2...6)
                }
                if let entryId {
                    Section {
                        Button(role: .destructive) { dismiss(); app.deleteEntry(entryId) } label: { Label("Delete entry", systemImage: "trash") }
                    }
                }
            }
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
        } else {
            let p = app.startPosition(log)
            time = Zulu.now(); hobbs = log.lastHobbs; lat = p.lat; lon = p.lon
            if let f = p.fix { gpsText = "GPS ±\(Int(f.accuracy.rounded())) m" }
        }
    }

    private func save() {
        let t = Zulu.normalize(time)
        guard Zulu.valid(t) else { Toaster.shared.show("Enter a valid UTC time (HHMM)"); return }
        let la = lat.trimmingCharacters(in: .whitespaces), lo = lon.trimmingCharacters(in: .whitespaces)
        if !la.isEmpty && Coord.parse(la, isLat: true) == nil { Toaster.shared.show("Latitude is not valid"); return }
        if !lo.isEmpty && Coord.parse(lo, isLat: false) == nil { Toaster.shared.show("Longitude is not valid"); return }
        let norm = { (s: String, isLat: Bool) in Coord.parse(s, isLat: isLat).map { Coord.format($0, isLat: isLat) } ?? s }
        app.saveEntry(["time": t, "hobbs": hobbs.trimmingCharacters(in: .whitespaces), "lat": norm(la, true), "lon": norm(lo, false),
                       "event": event.trimmingCharacters(in: .whitespaces).isEmpty ? "Log entry" : event.trimmingCharacters(in: .whitespaces),
                       "note": note.trimmingCharacters(in: .whitespacesAndNewlines), "kind": kind], id: entryId)
        dismiss()
    }
}

// MARK: - An observation: what was seen, where, and photos

struct ObservationEditor: View {
    @ObservedObject var app = AppState.shared
    @Environment(\.dismiss) private var dismiss
    let obsId: String
    let dark: Bool
    @State private var camera = false
    @State private var picked: PhotosPickerItem?
    @State private var viewing: UIImage?

    private var index: Int? { app.activeSortie?.observations.firstIndex { Util.str($0["id"]) == obsId } }

    var body: some View {
        NavigationStack {
            if let log = app.activeSortie, let i = index {
                let obs = log.observations[i]
                let photos = (obs["photos"] as? [JSON]) ?? []
                Form {
                    Section {
                        HStack {
                            Text(Zulu.fmt(Util.str(obs["time"]))).monospacedDigit()
                            Spacer()
                            let where_ = [Util.str(obs["lat"]), Util.str(obs["lon"])].filter { !$0.isEmpty }.joined(separator: "  ")
                            Text(where_.isEmpty ? "No position yet" : where_ + (obs["gpsAccuracy"] != nil ? " · ±\(Util.str(obs["gpsAccuracy"])) m" : ""))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        TextField("What did you see? Include altitude, heading, and anything distinctive.",
                                  text: Binding(get: { Util.str(app.activeSortie?.observations[safe: i]?["text"]) },
                                                set: { app.setLog(log.id, "observations.\(i).text", $0) }), axis: .vertical)
                            .lineLimit(3...10)
                        HStack {
                            TextField("Hobbs", text: Binding(get: { Util.str(app.activeSortie?.observations[safe: i]?["hobbs"]) },
                                                             set: { app.setLog(log.id, "observations.\(i).hobbs", $0) }))
                                .keyboardType(.decimalPad).monospacedDigit()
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
                                                    app.setLog(log.id, "observations.\(i).photos", photos.enumerated().filter { $0.offset != pi }.map(\.element))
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
                        Button(role: .destructive) {
                            dismiss()
                            app.updateLog(log.id) { j in j["observations"] = Sortie(json: j).observations.filter { Util.str($0["id"]) != obsId } }
                            Toaster.shared.show("Observation discarded")
                        } label: { Label("Discard observation", systemImage: "trash") }
                    }
                }
                .navigationTitle("Observation \(i + 1)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.fontWeight(.bold) } }
                .sheet(isPresented: $camera) { CameraPicker { img in camera = false; if let img { add(img) } }.ignoresSafeArea() }
                .onChange(of: picked) { item in
                    guard let item else { return }
                    item.loadTransferable(type: Data.self) { result in
                        if case let .success(data?) = result, let img = UIImage(data: data) { DispatchQueue.main.async { add(img) } }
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
            }
        }
        .preferredColorScheme(dark ? .dark : .light)
    }

    struct PhotoBox: Identifiable { let id = UUID(); let image: UIImage }

    private func add(_ image: UIImage) {
        guard let log = app.activeSortie, let i = index, let record = Photos.record(image) else { Toaster.shared.show("Could not add that photo"); return }
        let photos = ((log.observations[i]["photos"] as? [JSON]) ?? []) + [record]
        app.setLog(log.id, "observations.\(i).photos", photos)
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
                            Button { app.stampCheckpoint(next) } label: {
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
                    }
                    Section("OPS checks") {
                        ForEach(Array(log.list("ops").enumerated()), id: \.offset) { i, op in opsRow(log, op, i) }
                        Button { app.addOpsCheck() } label: { Label("Record OPS check", systemImage: "plus.circle") }
                    }
                }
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
                                    [Util.str(e["lat"]), Util.str(e["lon"])].filter { !$0.isEmpty }.joined(separator: " "),
                                    e["gpsAccuracy"] == nil ? "" : "±\(Util.str(e["gpsAccuracy"])) m"].filter { !$0.isEmpty }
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
                        let photos = (o["photos"] as? [JSON]) ?? []
                        if !photos.isEmpty { Label("\(photos.count) photo\(photos.count == 1 ? "" : "s")", systemImage: "photo").font(.caption) }
                    }
                }
            }
            .foregroundStyle(.primary)
        case let .ops(op, i):
            HStack {
                Text(Zulu.fmt(Util.str(op["time"]))).font(.subheadline.monospacedDigit()).frame(width: 52, alignment: .leading)
                Image(systemName: (op["normal"] as? Bool ?? true) ? "checkmark.circle" : "exclamationmark.triangle").foregroundStyle((op["normal"] as? Bool ?? true) ? .green : .orange).frame(width: 22)
                Text("OPS check \(i + 1)").font(.body.weight(.semibold))
                Spacer()
                Text((op["normal"] as? Bool ?? true) ? "Normal" : "Flagged").font(.caption).foregroundStyle(.secondary)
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
                field("hobbs", "Hobbs", .decimalPad)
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
