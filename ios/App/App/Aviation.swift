import UIKit
import MapKit

/* Aviation data on the Topo and Terrain maps (the sectional prints its own):
   Class B, C, D and surface E airspace, special use airspace, airports,
   navaids, and low-altitude reporting points and waypoints, from the FAA's
   own open data (the Aeronautical Data Delivery Service). It comes in 1°
   squares, is kept on the iPad (and saved with offline maps), and is fetched
   again after 28 days when there is a connection. */

enum Aviation {
    static let base = "https://services6.arcgis.com/ssFJjBXIUyZDrSYZ/arcgis/rest/services/"
    static let maxAge: TimeInterval = 28 * 86400
    static let queries: [(key: String, svc: String, where_: String, fields: String, shape: Bool)] = [
        ("airspace", "Class_Airspace", "CLASS IN ('B','C','D') OR LOCAL_TYPE='CLASS_E2'", "CLASS,LOCAL_TYPE,NAME,IDENT,UPPER_VAL,UPPER_CODE,LOWER_VAL,LOWER_CODE", true),
        ("sua", "Special_Use_Airspace", "TYPE_CODE IN ('R','P','W','A','MOA')", "NAME,TYPE_CODE,UPPER_VAL,UPPER_CODE,LOWER_VAL,LOWER_CODE", true),
        ("airports", "US_Airport", "TYPE_CODE IN ('AD','SP') AND OPERSTATUS='OPERATIONAL'", "IDENT,ICAO_ID,NAME,ELEVATION,PRIVATEUSE,TYPE_CODE", false),
        ("navaids", "NAVAIDSystem", "1=1", "IDENT,NAME_TXT,CLASS_TXT", false),
        ("points", "DesignatedPoints", "US_LOW=1 AND TYPE_CODE IN ('RPT','WPT')", "IDENT,TYPE_CODE", false)]

    private static var memory: [String: (at: Date, data: [String: Data])] = [:]
    private static let lock = NSLock()

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MissionLog/aviation", isDirectory: true)
    }

    /// One 1° square: from memory, from the iPad, or from the FAA (whatever was kept when offline).
    static func cell(_ lat: Int, _ lon: Int, refresh: Bool = false) -> [String: Data]? {
        let key = "\(lat),\(lon)"
        lock.lock(); let mem = memory[key]; lock.unlock()
        if !refresh, let mem, Date().timeIntervalSince(mem.at) < maxAge { return mem.data }
        let dir = folder.appendingPathComponent("\(lat)_\(lon)", isDirectory: true)
        let stamp = (try? FileManager.default.attributesOfItem(atPath: dir.path)[.modificationDate] as? Date) ?? nil
        var stored: [String: Data] = [:]
        for q in queries { if let d = try? Data(contentsOf: dir.appendingPathComponent(q.key + ".json")) { stored[q.key] = d } }
        if !refresh, let stamp, Date().timeIntervalSince(stamp) < maxAge, stored.count == queries.count {
            lock.lock(); memory[key] = (stamp, stored); lock.unlock()
            return stored
        }
        if let fetched = fetch(lat, lon) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            for (k, d) in fetched { try? d.write(to: dir.appendingPathComponent(k + ".json"), options: .atomic) }
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: dir.path)
            lock.lock(); memory[key] = (Date(), fetched); lock.unlock()
            return fetched
        }
        return stored.isEmpty ? nil : stored
    }

    /// The five layers of a square from the FAA, as GeoJSON (blocking; call off the main queue).
    private static func fetch(_ lat: Int, _ lon: Int) -> [String: Data]? {
        var out: [String: Data] = [:]
        let group = DispatchGroup()
        let l = NSLock()
        var failed = false
        for q in queries {
            var c = URLComponents(string: base + q.svc + "/FeatureServer/0/query")!
            c.queryItems = [.init(name: "where", value: q.where_), .init(name: "geometry", value: "\(lon),\(lat),\(lon + 1),\(lat + 1)"),
                            .init(name: "geometryType", value: "esriGeometryEnvelope"), .init(name: "inSR", value: "4326"),
                            .init(name: "spatialRel", value: "esriSpatialRelIntersects"), .init(name: "outFields", value: q.fields),
                            .init(name: "outSR", value: "4326"), .init(name: "f", value: "geojson"), .init(name: "resultRecordCount", value: "2000")]
                + (q.shape ? [.init(name: "maxAllowableOffset", value: "0.0015"), .init(name: "geometryPrecision", value: "4")] : [])
            guard let url = c.url else { continue }
            group.enter()
            URLSession.shared.dataTask(with: url) { data, response, _ in
                l.lock()
                if let data, (response as? HTTPURLResponse)?.statusCode == 200, String(data: data.prefix(200), encoding: .utf8)?.contains("\"error\"") != true {
                    out[q.key] = data
                } else { failed = true }
                l.unlock()
                group.leave()
            }.resume()
        }
        group.wait()
        return failed ? nil : out
    }

    /// The 1° squares a box covers (at most 16).
    static func cells(south: Double, west: Double, north: Double, east: Double, max: Int = 12) -> [(Int, Int)] {
        var out: [(Int, Int)] = []
        for la in Int(south.rounded(.down))...Int(north.rounded(.down)) {
            for lo in Int(west.rounded(.down))...Int(east.rounded(.down)) { out.append((la, lo)) }
        }
        return Array(out.prefix(max))
    }

    /// Keeps a sortie's area on the iPad, with its offline maps.
    static func save(_ area: MapArea) {
        var pts: [(Double, Double)] = area.points + area.route
        for b in area.boxes { pts.append((b.s, b.w)); pts.append((b.n, b.e)) }
        guard !pts.isEmpty else { return }
        let pad = area.margin / 60
        let list = cells(south: pts.map(\.0).min()! - pad, west: pts.map(\.1).min()! - pad * 1.4,
                         north: pts.map(\.0).max()! + pad, east: pts.map(\.1).max()! + pad * 1.4, max: 16)
        DispatchQueue.global(qos: .utility).async { for (a, b) in list { _ = cell(a, b, refresh: true) } }
    }
}

/// An airspace outline and how to draw it.
final class AirspaceShape: MKPolygon {
    var stroke = UIColor.blue
    var width: CGFloat = 2
    var dash: [NSNumber]?
    var fillAlpha: CGFloat = 0
}

final class AviationPoint: MKPointAnnotation {
    enum Kind { case airport, privateAirport, seaplane, navaid, fix, reporting }
    var kind: Kind = .airport
    var label = ""
}

/// Draws the squares in view onto a map, again when it settles.
final class AviationLayer {
    private weak var map: MKMapView?
    private var drawn = ""
    private var shapes: [MKOverlay] = []
    private var points: [MKAnnotation] = []
    /// What is drawn: the airspace shapes, and the airports, navaids and fixes.
    var showAirspace = true { didSet { if showAirspace != oldValue { drawn = "" } } }
    var showPoints = true { didSet { if showPoints != oldValue { drawn = "" } } }

    init(map: MKMapView) { self.map = map }

    func clear() {
        map?.removeOverlays(shapes); map?.removeAnnotations(points)
        shapes = []; points = []; drawn = ""
    }

    func update() {
        guard let map else { return }
        let zoom = Int(log2(360 * Double(map.bounds.width) / 256 / max(map.region.span.longitudeDelta, 1e-6)))
        guard zoom >= 7 else { clear(); return }
        let r = map.region
        let padLat = r.span.latitudeDelta * 0.2, padLon = r.span.longitudeDelta * 0.2
        let list = Aviation.cells(south: r.center.latitude - r.span.latitudeDelta / 2 - padLat, west: r.center.longitude - r.span.longitudeDelta / 2 - padLon,
                                  north: r.center.latitude + r.span.latitudeDelta / 2 + padLat, east: r.center.longitude + r.span.longitudeDelta / 2 + padLon)
        let key = list.map { "\($0.0),\($0.1)" }.joined(separator: "|") + "@\(min(zoom, 12))"
        guard key != drawn else { return }
        drawn = key
        DispatchQueue.global(qos: .userInitiated).async {
            let sets = list.compactMap { Aviation.cell($0.0, $0.1) }
            DispatchQueue.main.async { self.draw(sets, zoom: zoom, key: key) }
        }
    }

    private func draw(_ sets: [[String: Data]], zoom: Int, key: String) {
        guard let map, key == drawn else { return }
        map.removeOverlays(shapes); map.removeAnnotations(points)
        shapes = []; points = []
        var seen = Set<String>()
        let decoder = MKGeoJSONDecoder()
        func features(_ d: Data?) -> [MKGeoJSONFeature] { (d.flatMap { try? decoder.decode($0) } ?? []).compactMap { $0 as? MKGeoJSONFeature } }
        func props(_ f: MKGeoJSONFeature) -> JSON { f.properties.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? JSON } ?? [:] }
        func once(_ f: MKGeoJSONFeature, _ p: JSON) -> Bool {
            let c = f.geometry.first.map { "\($0.coordinate.latitude),\($0.coordinate.longitude)" } ?? ""
            return seen.insert(Util.str(p["IDENT"]) + Util.str(p["NAME"]) + c).inserted
        }
        func polygons(_ f: MKGeoJSONFeature) -> [MKPolygon] {
            f.geometry.flatMap { g -> [MKPolygon] in
                if let p = g as? MKPolygon { return [p] }
                if let m = g as? MKMultiPolygon { return m.polygons }
                return []
            }
        }
        func add(_ f: MKGeoJSONFeature, stroke: UIColor, width: CGFloat, dash: [NSNumber]?, fill: CGFloat) {
            for p in polygons(f) {
                let s = AirspaceShape(points: p.points(), count: p.pointCount)
                s.stroke = stroke; s.width = width; s.dash = dash; s.fillAlpha = fill
                shapes.append(s)
            }
        }
        let blue = UIColor(red: 0.12, green: 0.37, blue: 0.75, alpha: 1), magenta = UIColor(red: 0.66, green: 0.16, blue: 0.49, alpha: 1)
        for set in sets where showAirspace {
            for f in features(set["sua"]) {
                let p = props(f); guard once(f, p) else { continue }
                let moa = Util.str(p["TYPE_CODE"]) == "MOA"
                add(f, stroke: moa ? magenta : UIColor(red: 0.18, green: 0.44, blue: 0.7, alpha: 1), width: 2, dash: [2, 6], fill: moa ? 0.04 : 0.06)
            }
            for f in features(set["airspace"]) {
                let p = props(f); guard once(f, p) else { continue }
                switch Util.str(p["LOCAL_TYPE"]) == "CLASS_E2" ? "E2" : Util.str(p["CLASS"]) {
                case "B": add(f, stroke: blue, width: 2.6, dash: nil, fill: 0.04)
                case "C": add(f, stroke: magenta, width: 2.6, dash: nil, fill: 0.04)
                case "D": add(f, stroke: blue, width: 1.8, dash: [8, 5], fill: 0.02)
                case "E2": add(f, stroke: magenta, width: 1.5, dash: [6, 5], fill: 0)
                default: break
                }
            }
        }
        for set in sets where showPoints {
            // airports and navaids from zoom 8 (named from 9), waypoints from 10
            for f in features(set["airports"]) {
                let p = props(f); guard once(f, p), let c = f.geometry.first?.coordinate else { continue }
                let priv = Int(Util.num(p["PRIVATEUSE"]) ?? 0) == 1
                if (priv && zoom < 11) || (!priv && zoom < 8) { continue }
                let a = AviationPoint(); a.coordinate = c
                a.kind = Util.str(p["TYPE_CODE"]) == "SP" ? .seaplane : priv ? .privateAirport : .airport
                a.label = zoom >= (priv ? 12 : 9) ? Util.str(p["IDENT"]) : ""
                points.append(a)
            }
            if zoom >= 8 {
                for f in features(set["navaids"]) {
                    let p = props(f); guard once(f, p), let c = f.geometry.first?.coordinate else { continue }
                    let a = AviationPoint(); a.coordinate = c; a.kind = .navaid; a.label = zoom >= 9 ? Util.str(p["IDENT"]) : ""
                    points.append(a)
                }
            }
            if zoom >= 10 {
                for f in features(set["points"]) {
                    let p = props(f); guard once(f, p), let c = f.geometry.first?.coordinate else { continue }
                    let a = AviationPoint(); a.coordinate = c; a.kind = Util.str(p["TYPE_CODE"]) == "RPT" ? .reporting : .fix
                    a.label = zoom >= 11 ? Util.str(p["IDENT"]) : ""
                    points.append(a)
                }
            }
        }
        map.addOverlays(shapes, level: .aboveLabels)
        map.addAnnotations(points)
    }

    static func renderer(_ s: AirspaceShape) -> MKOverlayRenderer {
        let r = MKPolygonRenderer(polygon: s)
        r.strokeColor = s.stroke; r.lineWidth = s.width; r.lineDashPattern = s.dash
        r.fillColor = s.fillAlpha > 0 ? s.stroke.withAlphaComponent(s.fillAlpha) : nil
        return r
    }

    /// A small symbol with its identifier, as on the chart.
    static func view(_ a: AviationPoint, _ map: MKMapView) -> MKAnnotationView {
        let v = map.dequeueReusableAnnotationView(withIdentifier: "av") ?? MKAnnotationView(annotation: a, reuseIdentifier: "av")
        v.annotation = a
        v.canShowCallout = false
        v.displayPriority = .defaultLow
        let color: UIColor = a.kind == .privateAirport ? UIColor(red: 0.66, green: 0.16, blue: 0.49, alpha: 1) : UIColor(red: 0.12, green: 0.37, blue: 0.75, alpha: 1)
        let symbol: String = {
            switch a.kind {
            case .airport, .privateAirport: return "circle.circle"
            case .seaplane: return "drop.circle"
            case .navaid: return "hexagon"
            case .fix: return "triangle"
            case .reporting: return "triangle.fill"
            }
        }()
        let label = a.label as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: color,
                                                   .strokeColor: UIColor.white, .strokeWidth: -3]
        let lw = a.label.isEmpty ? 0 : label.size(withAttributes: attrs).width + 4
        let size = CGSize(width: 16 + lw, height: 16)
        v.image = UIGraphicsImageRenderer(size: size).image { _ in
            UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))?
                .withTintColor(color, renderingMode: .alwaysOriginal).draw(in: CGRect(x: 1, y: 1, width: 14, height: 14))
            if !a.label.isEmpty { label.draw(at: CGPoint(x: 17, y: 1), withAttributes: attrs) }
        }
        v.centerOffset = CGPoint(x: lw / 2, y: 0)
        return v
    }
}
