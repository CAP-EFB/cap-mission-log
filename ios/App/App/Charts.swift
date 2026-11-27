import UIKit
import MapKit

/* The charts under Fly and the sketch pad: the FAA sectional, the USGS
   topographic map and Esri's shaded relief, as tiles. A tile comes from the
   maps saved for offline use, then the cache, then the network, then a saved
   or cached tile from a few zoom levels up, enlarged, so the map does not go
   blank where it was seen or saved. Above a chart's own detail, its deepest
   tile is enlarged. */

enum ChartLayer: String, CaseIterable, Identifiable {
    case sectional, topo, terrain
    var id: String { rawValue }
    var label: String { ["sectional": "Sectional", "topo": "Topo", "terrain": "Terrain"][rawValue]! }
    var url: String {
        switch self {
        case .sectional: return "https://tiles.arcgis.com/tiles/ssFJjBXIUyZDrSYZ/arcgis/rest/services/VFR_Sectional/MapServer/tile/{z}/{y}/{x}"
        case .topo: return "https://basemap.nationalmap.gov/arcgis/rest/services/USGSTopo/MapServer/tile/{z}/{y}/{x}"
        case .terrain: return "https://server.arcgisonline.com/ArcGIS/rest/services/World_Shaded_Relief/MapServer/tile/{z}/{y}/{x}"
        }
    }
    var maxNative: Int { [ChartLayer.sectional: 12, .topo: 16, .terrain: 13][self]! }
    var minNative: Int { self == .sectional ? 8 : 0 }
    /// The zooms saved for offline use.
    var saveZooms: ClosedRange<Int> { [ChartLayer.sectional: 8...12, .topo: 6...14, .terrain: 6...13][self]! }
    var attribution: String {
        [ChartLayer.sectional: "FAA AIS · not for navigation", .topo: "USGS The National Map · not for navigation",
         .terrain: "Esri, USGS, NOAA · not for navigation"][self]!
    }
    var source: String { [ChartLayer.sectional: "FAA sectional", .topo: "USGS topographic map", .terrain: "Esri shaded relief"][self]! }

    static var current: ChartLayer { ChartLayer(rawValue: Util.str(AppState.shared.setting("chartLayer"))) ?? .sectional }
}

/// Tiles on disk: saved maps (kept) and the cache (the system may clear it).
final class TileStore {
    static let shared = TileStore()
    private let fm = FileManager.default
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 12
        c.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: c)
    }()

    var savedRoot: URL {
        fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MissionLog/tiles", isDirectory: true)
    }
    var cacheRoot: URL {
        fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("tiles", isDirectory: true)
    }
    func savedFile(_ l: ChartLayer, _ z: Int, _ x: Int, _ y: Int) -> URL { savedRoot.appendingPathComponent("\(l.rawValue)/\(z)/\(x)/\(y)") }
    func cacheFile(_ l: ChartLayer, _ z: Int, _ x: Int, _ y: Int) -> URL { cacheRoot.appendingPathComponent("\(l.rawValue)/\(z)/\(x)/\(y)") }

    func local(_ l: ChartLayer, _ z: Int, _ x: Int, _ y: Int) -> Data? {
        (try? Data(contentsOf: savedFile(l, z, x, y))) ?? (try? Data(contentsOf: cacheFile(l, z, x, y)))
    }

    private func write(_ data: Data, to url: URL) {
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// From the network; kept in the cache, or among the saved maps when saving.
    func fetch(_ l: ChartLayer, _ z: Int, _ x: Int, _ y: Int, save: Bool = false, _ done: @escaping (Data?) -> Void) {
        let s = l.url.replacingOccurrences(of: "{z}", with: "\(z)").replacingOccurrences(of: "{y}", with: "\(y)").replacingOccurrences(of: "{x}", with: "\(x)")
        guard let url = URL(string: s) else { done(nil); return }
        session.dataTask(with: url) { data, response, _ in
            guard let data, (response as? HTTPURLResponse)?.statusCode == 200, UIImage(data: data) != nil else { done(nil); return }
            self.write(data, to: save ? self.savedFile(l, z, x, y) : self.cacheFile(l, z, x, y))
            done(data)
        }.resume()
    }

    /// A tile for the map: local, network, or enlarged from a tile up to four zooms above.
    func tile(_ l: ChartLayer, _ z: Int, _ x: Int, _ y: Int, _ done: @escaping (Data?) -> Void) {
        // zoomed out past the sectional's charts: the topographic map instead
        if z < l.minNative { tile(.topo, z, x, y, done); return }
        if z > l.maxNative { enlarge(l, z, x, y, from: l.maxNative, done); return }
        if let d = local(l, z, x, y) { done(d); return }
        fetch(l, z, x, y) { data in
            if let data { done(data) } else { self.enlarge(l, z, x, y, from: z - 1, done) }
        }
    }

    /// The part of a tile at a lower zoom that covers (z, x, y), scaled up.
    private func enlarge(_ l: ChartLayer, _ z: Int, _ x: Int, _ y: Int, from: Int, _ done: @escaping (Data?) -> Void) {
        let lowest = max(0, z - 6)
        func attempt(_ pz: Int) {
            guard pz >= lowest, pz >= 0 else { done(nil); return }
            let d = z - pz
            let px = x >> d, py = y >> d
            let use = { (data: Data) in done(TileStore.crop(data, d: d, x: x, y: y)) }
            if let data = local(l, pz, px, py) { use(data); return }
            if pz == l.maxNative || z > l.maxNative {
                fetch(l, pz, px, py) { data in if let data { use(data) } else { attempt(pz - 1) } }
            } else {
                attempt(pz - 1)
            }
        }
        attempt(from)
    }

    static func crop(_ data: Data, d: Int, x: Int, y: Int) -> Data? {
        guard let image = UIImage(data: data)?.cgImage else { return nil }
        let n = 1 << d
        let size = CGFloat(image.width) / CGFloat(n)
        let rect = CGRect(x: CGFloat(x % n) * size, y: CGFloat(y % n) * size, width: size, height: size)
        guard let part = image.cropping(to: rect.integral) else { return nil }
        let out = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256)).image { ctx in
            ctx.cgContext.interpolationQuality = .high
            UIImage(cgImage: part).draw(in: CGRect(x: 0, y: 0, width: 256, height: 256))
        }
        return out.pngData()
    }
}

/// A chart as a map overlay.
final class ChartOverlay: MKTileOverlay {
    let layer: ChartLayer
    init(_ layer: ChartLayer) {
        self.layer = layer
        super.init(urlTemplate: nil)
        canReplaceMapContent = true
        minimumZ = 0
        maximumZ = 19
        tileSize = CGSize(width: 256, height: 256)
    }
    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        TileStore.shared.tile(layer, path.z, path.x, path.y) { data in
            // a tile fetched over the network arrives on a background queue; MapKit does not
            // draw it until the map next moves, so the chart stayed blank until a pan or zoom.
            // Handing it over on the main queue lets the renderer show it as it arrives.
            DispatchQueue.main.async { result(data ?? Data(), nil) }
        }
    }
}

// MARK: - Web Mercator

enum Mercator {
    static func lon(_ x: Double, _ z: Int) -> Double { x / Double(1 << z) * 360 - 180 }
    static func lat(_ y: Double, _ z: Int) -> Double {
        let n = Double.pi - 2 * Double.pi * y / Double(1 << z)
        return 180 / Double.pi * atan(0.5 * (exp(n) - exp(-n)))
    }
    static func x(_ lon: Double, _ z: Int) -> Double { (lon + 180) / 360 * Double(1 << z) }
    static func y(_ lat: Double, _ z: Int) -> Double {
        let r = lat * Double.pi / 180
        return (1 - log(tan(r) + 1 / cos(r)) / Double.pi) / 2 * Double(1 << z)
    }
    /// The tiles at zoom z that cover a box of latitudes and longitudes.
    static func tiles(south: Double, west: Double, north: Double, east: Double, z: Int) -> [(Int, Int)] {
        let x0 = Int(x(west, z)), x1 = Int(x(east, z)), y0 = Int(y(north, z)), y1 = Int(y(south, z))
        guard x1 >= x0, y1 >= y0 else { return [] }
        var out: [(Int, Int)] = []
        for tx in x0...x1 { for ty in y0...y1 { out.append((tx, ty)) } }
        return out
    }
}

// MARK: - The CAP grid as a layer

/// 15-minute grid lines in purple with their numbers, and the 7.5-minute
/// quarters dashed when zoomed in. Drawn into tiles, so it pans with the chart.
final class CapGridOverlay: MKTileOverlay {
    private let purple = UIColor(red: 0.48, green: 0.12, blue: 0.64, alpha: 1)

    init() {
        super.init(urlTemplate: nil)
        canReplaceMapContent = false
        minimumZ = 7
        maximumZ = 19
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let z = path.z
        let size = CGFloat(256)
        let west = Mercator.lon(Double(path.x), z), east = Mercator.lon(Double(path.x + 1), z)
        let north = Mercator.lat(Double(path.y), z), south = Mercator.lat(Double(path.y + 1), z)
        let px = { (lon: Double) in CGFloat((lon - west) / (east - west)) * size }
        let py = { (lat: Double) in CGFloat((Mercator.y(lat, z) - Double(path.y)) * 256) }
        let step = 0.25
        let inc = z >= 10 ? step / 2 : step
        var anything = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { ctx in
            let g = ctx.cgContext
            for (id, n, s, wW, eW) in CapGrid.sectionals {
                let w = -wW, e = -eW
                let s0 = max(s, south), n0 = min(n, north), w0 = max(w, west), e0 = min(e, east)
                guard s0 < n0, w0 < e0 else { continue }
                anything = true
                func line(_ a: CGPoint, _ b: CGPoint, major: Bool) {
                    g.setStrokeColor(purple.withAlphaComponent(major ? 0.85 : 0.6).cgColor)
                    g.setLineWidth(major ? 1.6 : 0.8)
                    g.setLineDash(phase: 0, lengths: major ? [] : [4, 4])
                    g.move(to: a); g.addLine(to: b); g.strokePath()
                }
                var lat = (s0 / inc).rounded(.up) * inc
                while lat <= n0 + 1e-9 {
                    let major = abs(lat / step - (lat / step).rounded()) < 1e-6
                    line(CGPoint(x: px(w0), y: py(lat)), CGPoint(x: px(e0), y: py(lat)), major: major)
                    lat += inc
                }
                var lon = (w0 / inc).rounded(.up) * inc
                while lon <= e0 + 1e-9 {
                    let major = abs(lon / step - (lon / step).rounded()) < 1e-6
                    line(CGPoint(x: px(lon), y: py(s0)), CGPoint(x: px(lon), y: py(n0)), major: major)
                    lon += inc
                }
                guard z >= 9 else { continue }
                // the number in each 15-minute grid whose centre is on this tile
                var top = (south / step).rounded(.up) * step
                while top <= north + step {
                    var left = (west / step).rounded(.down) * step
                    while left < east {
                        let cLat = top - step / 2, cLon = left + step / 2
                        if cLat > south && cLat <= north && cLon >= west && cLon < east {
                            let name = CapGrid.name(top - 0.01, left + 0.01)
                            if name.hasPrefix(id + " ") {
                                let text = String(name.dropLast(2)) as NSString
                                let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 12, weight: .bold),
                                    .foregroundColor: purple, .strokeColor: UIColor.white, .strokeWidth: -3]
                                let sz = text.size(withAttributes: attrs)
                                text.draw(at: CGPoint(x: px(cLon) - sz.width / 2, y: py(cLat) - sz.height / 2), withAttributes: attrs)
                            }
                        }
                        left += step
                    }
                    top += step
                }
            }
        }
        // MapKit draws a tile it is handed from the queue that asked for it only when
        // the map next moves; hand it over on main so it appears as it is made.
        DispatchQueue.main.async { result(anything ? image.pngData() : Data(), nil) }
    }
}