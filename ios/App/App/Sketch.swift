import UIKit
import SwiftUI
import MapKit
import PencilKit
import CryptoKit

/* The sketch pad: pages of graph paper, plain paper or a chart, drawn on
   with PencilKit (Apple Pencil or a finger, with Apple's tool palette).
   A chart page is a large region of the chart: the drawing pans and zooms
   over it, and the chart under it follows. Each change keeps the drawing
   and a picture of the page (chart and ink) for the PDF. */

enum Sketches {
    static let backgrounds: [(String, String)] = [("grid", "Grid"), ("plain", "Plain"), ("sectional", "Sectional"), ("topo", "Topo"), ("terrain", "Terrain")]
    /// What can be shown on a map page, over its chart: each page keeps its own choice
    /// (page.layers), with today's behaviour the default: all but the flight track.
    static let layers: [(key: String, label: String, icon: String, aviation: Bool)] = [
        ("capGrid", "CAP grid", "grid", false),
        ("airspace", "Airspace", "circle.dashed", true),
        ("waypoints", "Airports & navaids", "mappin.and.ellipse", true),
        ("plan", "Search area & plan", "skew", false),
        ("track", "Flight track", "point.bottomleft.forward.to.point.topright.scurvepath", false)]
    /// Unset: a chart shows everything but the track; paper (grid or plain) shows nothing until asked.
    static func layerOn(_ page: JSON, _ key: String) -> Bool {
        ((page["layers"] as? JSON)?[key] as? Bool) ?? (ChartLayer(rawValue: Util.str(page["bg"])) != nil && key != "track")
    }

    /// What is drawn on each sketch map now (layer → what it was drawn from), so an update
    /// touches only a layer that changed: re-adding them all made the chart redraw (flicker).
    private static var drawn: [ObjectIdentifier: [String: String]] = [:]
    static func forget(_ map: MKMapView) { drawn[ObjectIdentifier(map)] = nil }

    /// The CAP grid, the search area and flight plan, and the flight track on a map page, as chosen.
    static func applyLayers(_ page: JSON, log: Sortie, to map: MKMapView) {
        var now = drawn[ObjectIdentifier(map)] ?? [:]
        func set(_ key: String, _ titles: [String], _ sig: String?, _ make: () -> [MKOverlay]) {
            guard now[key] != sig else { return }
            map.overlays.filter { o in key == "capGrid" ? o is CapGridOverlay : titles.contains((o as? MKShape)?.title ?? "") }
                .forEach { map.removeOverlay($0) }
            if sig != nil { make().forEach { map.addOverlay($0, level: .aboveLabels) } }
            now[key] = sig
        }
        set("capGrid", [], layerOn(page, "capGrid") ? "on" : nil) { [CapGridOverlay()] }

        let box = FlyMap.corners(log)
        let route = ((log.json["fpl"] as? JSON)?["points"] as? [[Any]] ?? []).compactMap { p -> CLLocationCoordinate2D? in
            guard p.count >= 2, let a = Util.num(p[0]), let b = Util.num(p[1]) else { return nil }
            return .init(latitude: a, longitude: b)
        }
        let planSig = (box + route).map { String(format: "%.5f,%.5f", $0.latitude, $0.longitude) }.joined(separator: ";")
        set("plan", ["area", "route"], layerOn(page, "plan") ? planSig : nil) {
            var out: [MKOverlay] = []
            if box.count == 4 { let a = MKPolygon(coordinates: box, count: 4); a.title = "area"; out.append(a) }
            if route.count > 1 { let l = MKPolyline(coordinates: route, count: route.count); l.title = "route"; out.append(l) }
            return out
        }

        let track = log.track.filter { $0.count >= 3 }.map { CLLocationCoordinate2D(latitude: $0[1], longitude: $0[2]) }
        set("track", ["track"], layerOn(page, "track") ? "\(track.count)" : nil) {
            guard track.count > 1 else { return [] }
            let l = MKPolyline(coordinates: track, count: track.count); l.title = "track"
            return [l]
        }
        drawn[ObjectIdentifier(map)] = now
    }

    // MARK: strokes, for crew sync

    /// One PencilKit stroke as a record: its data, and its id.
    static func strokeRecord(_ s: PKStroke) -> JSON {
        ["id": strokeId(s), "d": PKDrawing(strokes: [s]).dataRepresentation().base64EncodedString()]
    }

    /// The same stroke has the same id on every iPad; a moved or changed stroke is a new one.
    /// Taken from what the stroke is (its points, pen, colour, place and when it was drawn), not
    /// from its encoded bytes, which differ from one encoding to the next.
    static func strokeId(_ s: PKStroke) -> String {
        var c: (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        s.ink.color.getRed(&c.0, green: &c.1, blue: &c.2, alpha: &c.3)
        let r = { (v: CGFloat) in String(format: "%.2f", v) }
        var text = "\(s.ink.inkType.rawValue)|\(r(c.0)),\(r(c.1)),\(r(c.2)),\(r(c.3))|"
        text += [s.transform.a, s.transform.b, s.transform.c, s.transform.d, s.transform.tx, s.transform.ty].map(r).joined(separator: ",")
        text += "|" + String(format: "%.3f", s.path.creationDate.timeIntervalSinceReferenceDate)
        for p in s.path {
            text += ";" + r(p.location.x) + "," + r(p.location.y) + "," + String(format: "%.3f", p.timeOffset) + "," + r(p.size.width)
        }
        return SHA256.hash(data: Data(text.utf8)).prefix(9).map { String(format: "%02x", $0) }.joined()
    }

    static func strokeRecords(base64: String) -> [JSON] {
        guard let data = Data(base64Encoded: base64), let d = try? PKDrawing(data: data) else { return [] }
        return d.strokes.map(strokeRecord)
    }

    /// The drawing the records make, in their order.
    static func drawing(from records: [JSON]) -> PKDrawing {
        PKDrawing(strokes: records.flatMap { r -> [PKStroke] in
            guard let data = Data(base64Encoded: Util.str(r["d"])), let d = try? PKDrawing(data: data) else { return [] }
            return d.strokes
        })
    }

    /// A small picture of each background, for choosing one.
    static func thumbnail(_ key: String) -> String {
        ["grid": "BgGrid", "plain": "BgPlain", "sectional": "BgSectional", "topo": "BgTopo", "terrain": "BgTerrain"][key] ?? "BgGrid"
    }
    static let regionZoom = 12
    static let regionSize = 12000.0

    static func isChart(_ bg: String) -> Bool { ChartLayer(rawValue: bg) != nil }

    /// A page on the zoomable map canvas (every page but an older fixed-size one already drawn on).
    static func isMapPage(_ p: JSON) -> Bool {
        let bg = Util.str(p["bg"])
        return bg != "image" && Util.str(p["ink"]).isEmpty && Util.str(p["inkBase"]).isEmpty && (Util.str(p["pk"]).isEmpty || p["region"] is JSON)
    }

    /// Where a new map page starts: the search area fitted, else the GPS, else the last track point.
    static func startView(_ log: Sortie, width: Double, height: Double, layer: String) -> (lat: Double, lon: Double, zoom: Double) {
        let maxZoom = layer == "sectional" ? 12 : 14, plainZoom = layer == "sectional" ? 11.0 : 12.0
        let corners = ["nw", "ne", "sw", "se"].compactMap { k -> (Double, Double)? in
            guard let a = Coord.parse(log.s("sar.corners.\(k).lat"), isLat: true), let b = Coord.parse(log.s("sar.corners.\(k).lon"), isLat: false) else { return nil }
            return (a, b)
        }
        if corners.count >= 2 {
            let n = corners.map(\.0).max()!, s = corners.map(\.0).min()!, e = corners.map(\.1).max()!, w = corners.map(\.1).min()!
            var zoom = 8
            for z in stride(from: maxZoom, through: 8, by: -1) {
                let dx = (Mercator.x(e, z) - Mercator.x(w, z)) * 256, dy = (Mercator.y(s, z) - Mercator.y(n, z)) * 256
                if dx <= width * 0.72 && dy <= height * 0.72 { zoom = z; break }
            }
            return ((n + s) / 2, (e + w) / 2, Double(zoom))
        }
        if let f = LocationService.shared.last { return (f.lat, f.lon, plainZoom) }
        if let p = log.track.last, p.count >= 3 { return (p[1], p[2], plainZoom) }
        return (39.5, -98.35, 7)
    }

    /// The paper under a drawing: white, with the graph lines on a grid page.
    static func paper(_ page: JSON, size: CGSize) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
            let bg = Util.str(page["bg"])
            if bg == "grid" {
                let g = ctx.cgContext
                g.setLineWidth(1)
                var x = 0.0
                while x <= size.width {
                    g.setStrokeColor(Int(x) % 125 == 0 ? UIColor(red: 0.79, green: 0.85, blue: 0.9, alpha: 1).cgColor : UIColor(red: 0.89, green: 0.93, blue: 0.96, alpha: 1).cgColor)
                    g.move(to: CGPoint(x: x + 0.5, y: 0)); g.addLine(to: CGPoint(x: x + 0.5, y: size.height)); g.strokePath()
                    x += 25
                }
                var y = 0.0
                while y <= size.height {
                    g.setStrokeColor(Int(y) % 125 == 0 ? UIColor(red: 0.79, green: 0.85, blue: 0.9, alpha: 1).cgColor : UIColor(red: 0.89, green: 0.93, blue: 0.96, alpha: 1).cgColor)
                    g.move(to: CGPoint(x: 0, y: y + 0.5)); g.addLine(to: CGPoint(x: size.width, y: y + 0.5)); g.strokePath()
                    y += 25
                }
            } else if (isChart(bg) || bg == "image"), let img = Photos.image(Util.str(page["bgImage"])) {
                img.draw(in: CGRect(origin: .zero, size: size))
            }
            if let base = Photos.image(Util.str(page["inkBase"])) { base.draw(in: CGRect(origin: .zero, size: size)) }
        }
    }

    static func dataURL(_ image: UIImage, jpeg: Bool) -> String {
        if jpeg, let d = image.jpegData(compressionQuality: 0.85) { return "data:image/jpeg;base64," + d.base64EncodedString() }
        return "data:image/png;base64," + (image.pngData()?.base64EncodedString() ?? "")
    }
}

/// The sketch pad's state for the screen: which page, and the map under a chart page.
final class SketchModel: ObservableObject {
    @Published var index: [String: Int] = [:]
    weak var map: MKMapView? { didSet { aviation = map.map { AviationLayer(map: $0) } } }
    var aviationLayer: AviationLayer? { aviation }
    var region: JSON?
    var aviationOn = false
    private var aviation: AviationLayer?
    private var settle: DispatchWorkItem?

    func page(_ log: Sortie) -> (page: JSON, index: Int, count: Int) {
        let pages = log.list("sketches")
        guard !pages.isEmpty else { return (Blank.sketchPage(), 0, 1) }
        let i = min(max(index[log.id] ?? 0, 0), pages.count - 1)
        return (pages[i], i, pages.count)
    }

    /// The chart under the drawing shows what the drawing's window shows.
    func follow(_ v: [String: Any]) {
        guard let map, let r = region, let s = Util.num(v["scale"]), s > 0 else { return }
        let zb = Int(Util.num(r["zb"]) ?? 12)
        let f = pow(2.0, Double(20 - zb))
        let ox = Util.num(r["ox"]) ?? 0, oy = Util.num(r["oy"]) ?? 0
        let x = Util.num(v["x"]) ?? 0, y = Util.num(v["y"]) ?? 0, w = Util.num(v["width"]) ?? 0, h = Util.num(v["height"]) ?? 0
        let rect = MKMapRect(x: (ox + x / s) * f, y: (oy + y / s) * f, width: w / s * f, height: h / s * f)
        map.setVisibleMapRect(rect, animated: false)
        // the airspace, airports and navaids on Topo and Terrain, once the page stops moving
        guard aviationOn else { return }
        settle?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.aviation?.update() }
        settle = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    /// Where the screen is, as the page's centre and zoom (kept as page.map).
    func center(_ v: [String: Any]) -> JSON? {
        guard let r = region, let s = Util.num(v["scale"]), s > 0 else { return nil }
        let zb = Int(Util.num(r["zb"]) ?? 12)
        let cx = (Util.num(r["ox"]) ?? 0) + ((Util.num(v["x"]) ?? 0) + (Util.num(v["width"]) ?? 0) / 2) / s
        let cy = (Util.num(r["oy"]) ?? 0) + ((Util.num(v["y"]) ?? 0) + (Util.num(v["height"]) ?? 0) / 2) / s
        return ["lat": Mercator.lat(cy / 256, zb), "lon": Mercator.lon(cx / 256, zb), "zoom": Double(zb) + log2(s)]
    }
}

struct SketchScreen: View {
    @ObservedObject var app = AppState.shared
    @StateObject private var model = SketchModel()
    let dark: Bool
    @State private var confirmDelete = false
    private var c: MissionsPalette { .of(dark) }

    var body: some View {
        if let log = app.activeSortie {
            let p = model.page(log)
            // the controls are UIKit buttons inside the canvas's own view: SwiftUI buttons laid
            // over the PencilKit canvas receive the touch on the iPad but never fire
            SketchHost(log: log, page: p.page, model: model, readOnly: log.closed, controls: SketchControls(
                readOnly: log.closed,
                background: Util.str(p.page["bg"]),
                layers: Dictionary(uniqueKeysWithValues: Sketches.layers.map { ($0.key, Sketches.layerOn(p.page, $0.key)) }),
                setLayer: { key, on in
                    var l = (p.page["layers"] as? JSON) ?? [:]
                    l[key] = on
                    app.setLog(log.id, "sketches.\(p.index).layers", l)
                },
                index: p.index, count: p.count,
                setBackground: { setBackground($0, log: log, page: p) },
                undo: { SketchPad.shared.undo() }, redo: { SketchPad.shared.redo() }, clear: { clearPage(log, p) },
                previous: { go(log, p.index - 1) }, next: { go(log, p.index + 1) },
                add: { addPage(log, p) }, delete: { confirmDelete = true }))
                .id(Util.str(p.page["id"]) + Util.str(p.page["bg"]))
                .ignoresSafeArea(edges: .bottom)
            .confirmationDialog(p.count > 1 ? "Delete page \(p.index + 1) of the sketch pad?" : "Clear the only page of the sketch pad, background and all?",
                                isPresented: $confirmDelete, titleVisibility: .visible) {
                Button(p.count > 1 ? "Delete page" : "Clear page", role: .destructive) { deletePage(log, p) }
            }
            .onDisappear { SketchPad.shared.hide() }
            .overlay(alignment: .bottom) {
                if log.closed {
                    Label("Closed · reopen on Close to draw", systemImage: "lock.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .glass(in: Capsule())
                        .padding(.bottom, 92)
                }
            }
        }
    }

    private func setPages(_ log: Sortie, _ pages: [JSON]) { app.setLog(log.id, "sketches", pages) }

    private func go(_ log: Sortie, _ i: Int) {
        SketchPad.shared.flush()
        model.index[log.id] = i
    }

    private func addPage(_ log: Sortie, _ p: (page: JSON, index: Int, count: Int)) {
        SketchPad.shared.flush()
        // each page has its own background: a new one is a blank sheet, whatever the last one was
        let pages = (app.activeSortie?.list("sketches") ?? []) + [Blank.sketchPage("plain")]
        setPages(log, pages)
        model.index[log.id] = pages.count - 1
        Toaster.shared.show("Page \(pages.count) added")
    }

    private func deletePage(_ log: Sortie, _ p: (page: JSON, index: Int, count: Int)) {
        SketchPad.shared.hide()
        var pages = log.list("sketches")
        if pages.count > 1 { pages.remove(at: p.index); model.index[log.id] = max(0, p.index - 1) }
        else { pages = [Blank.sketchPage()] }
        setPages(log, pages)
    }

    private func clearPage(_ log: Sortie, _ p: (page: JSON, index: Int, count: Int)) {
        SketchPad.shared.clear()
        app.setLog(log.id, "sketches.\(p.index).pk", "")
        app.setLog(log.id, "sketches.\(p.index).strokes", [Any]())
        app.setLog(log.id, "sketches.\(p.index).inkBase", "")
        app.setLog(log.id, "sketches.\(p.index).ink", "")
    }

    private func setBackground(_ bg: String, log: Sortie, page p: (page: JSON, index: Int, count: Int)) {
        guard Util.str(p.page["bg"]) != bg else { return }
        SketchPad.shared.flush()
        let path = "sketches.\(p.index)."
        if Sketches.isMapPage(p.page) {
            app.setLog(log.id, path + "bg", bg)
            app.setLog(log.id, path + "image", "")
        } else if !Sketches.isChart(bg) && Util.str(p.page["bg"]) != "image" {
            app.setLog(log.id, path + "bg", bg)
            app.setLog(log.id, path + "bgImage", "")
            app.setLog(log.id, path + "map", NSNull())
        } else {
            // drawn before backgrounds could change under a drawing: a new page for the chart
            let pages = log.list("sketches") + [Blank.sketchPage(bg)]
            setPages(log, pages)
            model.index[log.id] = pages.count - 1
            Toaster.shared.show("This page was drawn before backgrounds could change under a drawing · started page \(pages.count) for the \(ChartLayer(rawValue: bg)?.label.lowercased() ?? bg)")
        }
    }
}

/// The box the page lives in. The canvas is put in when the box is first laid
/// out in a window: on the Mac, `updateUIView` can run before the window exists,
/// and the old one-shot show then found nowhere to draw and never asked again.
final class SketchHostView: UIView {
    var showPage: ((SketchHostView) -> Void)?
    private var shownSize: CGSize = .zero

    override func didMoveToWindow() {
        super.didMoveToWindow()
        showWhenReady()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        showWhenReady()
    }

    private func showWhenReady() {
        guard window != nil, bounds.width > 10, bounds.height > 10 else { return }
        // the async show in updateUIView has usually done it already; this is only
        // the first layout that arrived too late, or a real resize
        guard bounds.size != shownSize || !subviews.contains(where: { $0 is PKCanvasView || $0 is MKMapView }) else { return }
        shownSize = bounds.size
        showPage?(self)
    }
}

/// The page on screen: the chart (for a map page) with PencilKit over it.
struct SketchHost: UIViewRepresentable {
    let log: Sortie
    let page: JSON
    let model: SketchModel
    let readOnly: Bool
    let controls: SketchControls

    func makeUIView(context: Context) -> SketchHostView {
        let box = SketchHostView()
        box.backgroundColor = UIColor(red: 0.91, green: 0.93, blue: 0.95, alpha: 1)
        box.clipsToBounds = true
        return box
    }

    func updateUIView(_ box: SketchHostView, context: Context) {
        let bar = box.subviews.compactMap { $0 as? SketchControlBar }.first ?? {
            let b = SketchControlBar(frame: box.bounds)
            b.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            box.addSubview(b)
            return b
        }()
        bar.apply(controls)
        box.showPage = { [bar] box in
            show(in: box)
            box.bringSubviewToFront(bar)   // over the canvas and the map
        }
        DispatchQueue.main.async {
            show(in: box)
            box.bringSubviewToFront(bar)
        }
    }

    private func show(in box: UIView) {
        // a late update for a page that has since left the screen must not bring the canvas
        // (and Apple's tool palette with it) back over another tab
        guard box.window != nil, box.bounds.width > 10, box.bounds.height > 10 else { return }
        SketchPad.shared.setReadOnly(readOnly)
        let logId = log.id
        let pageId = Util.str(page["id"])
        let bg = Util.str(page["bg"])
        let app = AppState.shared
        let pageIndex = { app.logs.first { $0.id == logId }?.list("sketches").firstIndex { Util.str($0["id"]) == pageId } }

        if Sketches.isMapPage(page) {
            // the region of the chart this page draws on, made once where it starts
            var region = page["region"] as? JSON
            let start = (page["map"] as? JSON).flatMap { m -> (Double, Double, Double)? in
                guard let a = Util.num(m["lat"]), let b = Util.num(m["lon"]), let z = Util.num(m["zoom"]) else { return nil }
                return (a, b, z)
            } ?? Sketches.startView(log, width: Double(box.bounds.width), height: Double(box.bounds.height), layer: bg)
            if region == nil {
                let cx = Mercator.x(start.1, Sketches.regionZoom) * 256, cy = Mercator.y(start.0, Sketches.regionZoom) * 256
                region = ["zb": Sketches.regionZoom, "ox": (cx - Sketches.regionSize / 2).rounded(), "oy": (cy - Sketches.regionSize / 2).rounded(),
                          "w": Sketches.regionSize, "h": Sketches.regionSize]
                if let i = pageIndex() {
                    app.setLog(logId, "sketches.\(i).region", region!)
                    if page["map"] is NSNull || page["map"] == nil { app.setLog(logId, "sketches.\(i).map", ["lat": start.0, "lon": start.1, "zoom": start.2]) }
                }
            }
            model.region = region
            let r = region!
            let zb = Int(Util.num(r["zb"]) ?? 12)
            let w = Util.num(r["w"]) ?? Sketches.regionSize, h = Util.num(r["h"]) ?? Sketches.regionSize

            let map: MKMapView
            if let existing = box.subviews.compactMap({ $0 as? MKMapView }).first { map = existing }
            else {
                map = MKMapView(frame: box.bounds)
                map.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                map.isUserInteractionEnabled = false
                map.pointOfInterestFilter = .excludingAll
                if let layer = ChartLayer(rawValue: bg) { map.addOverlay(ChartOverlay(layer), level: .aboveLabels) }
                else { map.addOverlay(PlainOverlay(grid: bg == "grid"), level: .aboveLabels) }
                map.delegate = SketchMapDelegate.shared
                // lines drawn on this page in the browser stay under the ink
                for stroke in page["strokes"] as? [JSON] ?? [] {
                    let pts = ((stroke["p"] as? [[Any]]) ?? []).compactMap { q -> CLLocationCoordinate2D? in
                        guard q.count >= 2, let a = Util.num(q[0]), let b = Util.num(q[1]) else { return nil }
                        return .init(latitude: a, longitude: b)
                    }
                    if pts.count > 1 { map.addOverlay(MKPolyline(coordinates: pts, count: pts.count), level: .aboveLabels) }
                }
                Sketches.forget(map)   // a new map has nothing drawn yet
                box.insertSubview(map, at: 0)
            }
            if model.map !== map { model.map = map }
            Sketches.applyLayers(page, log: log, to: map)
            let airspace = Sketches.layerOn(page, "airspace"), waypoints = Sketches.layerOn(page, "waypoints")
            model.aviationLayer?.showAirspace = airspace
            model.aviationLayer?.showPoints = waypoints
            model.aviationOn = (bg == "topo" || bg == "terrain") && (airspace || waypoints)
            if model.aviationOn { model.aviationLayer?.update() } else { model.aviationLayer?.clear() }
            let minScale = max(pow(2, Double(7 - zb)), Double(box.bounds.width) / w, Double(box.bounds.height) / h)
            let zoom = max(start.2, Double(zb) + log2(minScale))
            let s = pow(2, zoom - Double(zb))
            let cx = Mercator.x(start.1, zb) * 256, cy = Mercator.y(start.0, zb) * 256
            let ox = Util.num(r["ox"]) ?? 0, oy = Util.num(r["oy"]) ?? 0
            let view = SketchPad.MapView(scale: CGFloat(s), offset: CGPoint(x: (cx - ox) * s - Double(box.bounds.width) / 2, y: (cy - oy) * s - Double(box.bounds.height) / 2),
                                         minScale: CGFloat(minScale), maxScale: CGFloat(pow(2, Double(15 - zb))))
            SketchPad.shared.onViewport = { v in model.follow(v) }
            SketchPad.shared.onChanged = { id, drawing, ink, viewport in
                guard let i = pageIndex(), id == pageId else { return }
                app.setLog(logId, "sketches.\(i).pk", drawing)
                app.setLog(logId, "sketches.\(i).pkStrokes", Sketches.strokeRecords(base64: drawing))   // what crew sync merges
                if let v = viewport {
                    model.follow(v)
                    if let at = model.center(v) { app.setLog(logId, "sketches.\(i).map", at) }
                }
                // the page's picture for the PDF: the chart on screen with the ink, cut to the page's shape
                let screen = UIGraphicsImageRenderer(bounds: map.bounds).image { _ in
                    map.drawHierarchy(in: map.bounds, afterScreenUpdates: false)
                    Photos.image(ink)?.draw(in: map.bounds)
                }
                let pw = Util.num(page["w"]) ?? 1000, ph = Util.num(page["h"]) ?? 1250
                let out = UIGraphicsImageRenderer(size: CGSize(width: pw, height: ph)).image { _ in
                    let scale = max(pw / Double(map.bounds.width), ph / Double(map.bounds.height))
                    let sw = Double(map.bounds.width) * scale, sh = Double(map.bounds.height) * scale
                    screen.draw(in: CGRect(x: (pw - sw) / 2, y: (ph - sh) / 2, width: sw, height: sh))
                }
                app.setLog(logId, "sketches.\(i).image", Sketches.dataURL(out, jpeg: true))
            }
            SketchPad.shared.show(in: box, frame: box.bounds, pageId: pageId, size: CGSize(width: w, height: h),
                                  drawing: Util.str(page["pk"]), background: "", map: view)
        } else {
            // a paper page (or one drawn before 1.33.0): the paper under the drawing
            box.subviews.compactMap { $0 as? MKMapView }.forEach { $0.removeFromSuperview() }
            let size = CGSize(width: Util.num(page["w"]) ?? 1000, height: Util.num(page["h"]) ?? 1250)
            let paper = Sketches.paper(page, size: size)
            SketchPad.shared.onViewport = nil
            SketchPad.shared.onChanged = { id, drawing, ink, _ in
                guard let i = pageIndex(), id == pageId else { return }
                app.setLog(logId, "sketches.\(i).pk", drawing)
                app.setLog(logId, "sketches.\(i).pkStrokes", Sketches.strokeRecords(base64: drawing))   // what crew sync merges
                let base = Photos.image(Util.str(page["inkBase"]))
                let mine = Photos.image(ink)
                let inkImage = base == nil && mine == nil ? nil : UIGraphicsImageRenderer(size: size).image { _ in
                    base?.draw(in: CGRect(origin: .zero, size: size)); mine?.draw(in: CGRect(origin: .zero, size: size))
                }
                app.setLog(logId, "sketches.\(i).ink", inkImage.map { Sketches.dataURL($0, jpeg: false) } ?? "")
                let flat = UIGraphicsImageRenderer(size: size).image { _ in
                    paper.draw(in: CGRect(origin: .zero, size: size)); mine?.draw(in: CGRect(origin: .zero, size: size))
                }
                let printable = inkImage != nil || Sketches.isChart(Util.str(page["bg"])) || Util.str(page["bg"]) == "image"
                app.setLog(logId, "sketches.\(i).image", printable ? Sketches.dataURL(flat, jpeg: true) : "")
            }
            SketchPad.shared.show(in: box, frame: box.bounds, pageId: pageId, size: size,
                                  drawing: Util.str(page["pk"]), background: Sketches.dataURL(paper, jpeg: true), map: nil)
        }
    }
}

/// Graph paper or plain white under a map page with no chart.
final class PlainOverlay: MKTileOverlay {
    let grid: Bool
    init(grid: Bool) {
        self.grid = grid
        super.init(urlTemplate: nil)
        canReplaceMapContent = true
    }
    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let size = CGSize(width: 256, height: 256)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
            guard grid else { return }
            let g = ctx.cgContext
            g.setLineWidth(1)
            for i in stride(from: 0, through: 256, by: 32) {
                g.setStrokeColor((i % 128 == 0 ? UIColor(red: 0.79, green: 0.85, blue: 0.9, alpha: 1) : UIColor(red: 0.89, green: 0.93, blue: 0.96, alpha: 1)).cgColor)
                g.move(to: CGPoint(x: CGFloat(i) + 0.5, y: 0)); g.addLine(to: CGPoint(x: CGFloat(i) + 0.5, y: 256)); g.strokePath()
                g.move(to: CGPoint(x: 0, y: CGFloat(i) + 0.5)); g.addLine(to: CGPoint(x: 256, y: CGFloat(i) + 0.5)); g.strokePath()
            }
        }
        // MapKit draws a tile it is handed from the queue that asked for it only when
        // the map next moves; hand it over on main so it appears as it is made.
        DispatchQueue.main.async { result(img.pngData(), nil) }
    }
}

final class SketchMapDelegate: NSObject, MKMapViewDelegate {
    static let shared = SketchMapDelegate()
    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        (annotation as? AviationPoint).map { AviationLayer.view($0, mapView) }
    }

    func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
        if let t = overlay as? MKTileOverlay { return MKTileOverlayRenderer(tileOverlay: t) }
        if let air = overlay as? AirspaceShape { return AviationLayer.renderer(air) }
        if let p = overlay as? MKPolygon {
            let r = MKPolygonRenderer(polygon: p); r.strokeColor = .systemPink; r.lineWidth = 2.5; return r
        }
        if let l = overlay as? MKPolyline {
            let r = MKPolylineRenderer(polyline: l)
            switch l.title {
            case "route": r.strokeColor = .systemPurple; r.lineWidth = 2.5; r.lineDashPattern = [6, 5]
            case "track": r.strokeColor = UIColor(red: 0.07, green: 0.44, blue: 0.75, alpha: 0.9); r.lineWidth = 3.5
            default: r.strokeColor = UIColor(red: 0.85, green: 0.11, blue: 0.38, alpha: 1); r.lineWidth = 3   // drawn in the browser
            }
            return r
        }
        return MKOverlayRenderer(overlay: overlay)
    }
}

// MARK: - The controls over the page

/// What the sketch controls show and do.
struct SketchControls {
    let readOnly: Bool
    let background: String
    let layers: [String: Bool]
    let setLayer: (String, Bool) -> Void
    let index: Int
    let count: Int
    let setBackground: (String) -> Void
    let undo: () -> Void
    let redo: () -> Void
    let clear: () -> Void
    let previous: () -> Void
    let next: () -> Void
    let add: () -> Void
    let delete: () -> Void
}

/// The background menu at the top left and the editing and page buttons at the top
/// right, as UIKit glass buttons floating over the page. The bar itself lets every
/// touch that misses a button through to the canvas.
final class SketchControlBar: UIView, UIPopoverPresentationControllerDelegate {
    private var controls: SketchControls?
    private let background = UIButton(type: .custom)
    private let backgroundShadow = UIView()
    private let pageLabel = UILabel()
    private var buttons: [UIButton] = []
    private let rightStack = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        overrideUserInterfaceStyle = .light   // paper and charts are light
        // the current background as a picture, as map apps show their map style
        background.layer.cornerRadius = 12
        background.layer.cornerCurve = .continuous
        background.layer.borderColor = UIColor.white.cgColor
        background.layer.borderWidth = 2.5
        background.clipsToBounds = true
        background.imageView?.contentMode = .scaleAspectFill
        background.accessibilityLabel = "Background"
        background.addAction(UIAction { [weak self] _ in self?.chooseBackground() }, for: .touchUpInside)
        backgroundShadow.layer.shadowColor = UIColor.black.cgColor
        backgroundShadow.layer.shadowOpacity = 0.28
        backgroundShadow.layer.shadowRadius = 6
        backgroundShadow.layer.shadowOffset = CGSize(width: 0, height: 3)
        backgroundShadow.addSubview(background)
        addSubview(backgroundShadow)

        let items: [(String, String, (SketchControls) -> () -> Void)] = [
            ("arrow.uturn.backward", "Undo", { $0.undo }), ("arrow.uturn.forward", "Redo", { $0.redo }), ("trash", "Clear page", { $0.clear }),
            ("chevron.left", "Previous page", { $0.previous }), ("", "", { _ in {} }), ("chevron.right", "Next page", { $0.next }),
            ("plus", "Add page", { $0.add }), ("minus.circle", "Delete page", { $0.delete })]
        rightStack.axis = .horizontal
        rightStack.spacing = 6
        rightStack.alignment = .center
        for (icon, label, pick) in items {
            if icon.isEmpty {
                pageLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
                pageLabel.textColor = UIColor(red: 0.09, green: 0.13, blue: 0.17, alpha: 1)
                pageLabel.textAlignment = .center
                pageLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
                rightStack.addArrangedSubview(pageLabel)
                continue
            }
            let b = UIButton(type: .system)
            var config = Self.style(capsule: false)
            config.image = UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold))
            b.configuration = config
            b.accessibilityLabel = label
            b.widthAnchor.constraint(equalToConstant: 44).isActive = true
            b.heightAnchor.constraint(equalToConstant: 44).isActive = true
            b.addAction(UIAction { [weak self] _ in if let c = self?.controls { pick(c)() } }, for: .touchUpInside)
            if icon == "trash" || icon == "chevron.left" {
                rightStack.addArrangedSubview(b)
                rightStack.setCustomSpacing(16, after: b)
            } else {
                rightStack.addArrangedSubview(b)
            }
            buttons.append(b)
        }
        addSubview(rightStack)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func style(capsule: Bool) -> UIButton.Configuration {
        var c: UIButton.Configuration
        if #available(iOS 26.0, *) { c = .glass() } else { c = .gray(); c.background.backgroundColor = UIColor.white.withAlphaComponent(0.85) }
        c.baseForegroundColor = UIColor(red: 0.09, green: 0.13, blue: 0.17, alpha: 1)
        c.cornerStyle = .capsule
        if capsule {
            c.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
            c.imagePadding = 8
        }
        return c
    }

    func apply(_ c: SketchControls) {
        controls = c
        background.setImage(UIImage(named: Sketches.thumbnail(c.background)), for: .normal)
        background.accessibilityValue = Sketches.backgrounds.first { $0.0 == c.background }?.1
        background.isEnabled = !c.readOnly
        pageLabel.text = "\(c.index + 1) / \(c.count)"
        let editButtons = Set(["Undo", "Redo", "Clear page", "Add page", "Delete page"])
        for button in buttons where editButtons.contains(button.accessibilityLabel ?? "") {
            button.isEnabled = !c.readOnly
        }
        buttons.first { $0.accessibilityLabel == "Previous page" }?.isEnabled = c.index > 0
        buttons.first { $0.accessibilityLabel == "Next page" }?.isEnabled = c.index < c.count - 1
        setNeedsLayout()
    }

    /// The backgrounds in a popover beside the button. (A button menu on iOS 26 grows out of
    /// the button and hides it while open.)
    private func chooseBackground() {
        guard let c = controls, let top = Present.top else { return }
        let list = BackgroundList(current: c.background, layers: c.layers, choose: { [weak self, weak top] key in
            top?.dismiss(animated: true) { SketchPad.shared.setPalette(true) }
            if key != c.background { self?.controls?.setBackground(key) }
        }, setLayer: { [weak self] key, on in self?.controls?.setLayer(key, on) })
        let host = UIHostingController(rootView: list)
        host.modalPresentationStyle = .popover
        let rows = Sketches.layers.filter { !$0.aviation || c.background == "topo" || c.background == "terrain" }.count
        host.preferredContentSize = CGSize(width: 340, height: 236 + CGFloat(rows) * 46 + 44)
        host.popoverPresentationController?.sourceView = background
        host.popoverPresentationController?.sourceRect = background.bounds
        host.popoverPresentationController?.permittedArrowDirections = [.up]
        host.popoverPresentationController?.delegate = self
        SketchPad.shared.setPalette(false)   // the pens step aside while the backgrounds are open
        top.present(host, animated: true)
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        SketchPad.shared.setPalette(true)
    }

    // a popover on the iPad in every size
    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle { .none }

    override func layoutSubviews() {
        super.layoutSubviews()
        let top: CGFloat = 12, side: CGFloat = 14
        backgroundShadow.frame = CGRect(x: side, y: top - 2, width: 52, height: 52)
        background.frame = backgroundShadow.bounds
        backgroundShadow.layer.shadowPath = UIBezierPath(roundedRect: backgroundShadow.bounds, cornerRadius: 12).cgPath
        let r = rightStack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        rightStack.frame = CGRect(x: bounds.width - side - r.width, y: top, width: r.width, height: 44)
    }

    /// Only the buttons take touches; the rest of the page draws.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        backgroundShadow.frame.contains(point) || rightStack.frame.contains(point)
    }
}

/// The sketch backgrounds as picture tiles with their names, the current one outlined,
/// and on a map page what to show over the chart.
private struct BackgroundList: View {
    let current: String
    @State var layers: [String: Bool]
    let choose: (String) -> Void
    let setLayer: (String, Bool) -> Void

    init(current: String, layers: [String: Bool], choose: @escaping (String) -> Void, setLayer: @escaping (String, Bool) -> Void) {
        self.current = current
        _layers = State(initialValue: layers)
        self.choose = choose
        self.setLayer = setLayer
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(84), spacing: 14), count: 3), spacing: 12) {
                ForEach(Sketches.backgrounds, id: \.0) { key, label in
                    let on = key == current
                    Button { choose(key) } label: {
                        VStack(spacing: 6) {
                            Image(Sketches.thumbnail(key)).resizable().scaledToFill()
                                .frame(width: 76, height: 76)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(on ? Theme.blue : Color.primary.opacity(0.15), lineWidth: on ? 3 : 1))
                            Text(label).font(.caption.weight(on ? .bold : .medium))
                                .foregroundStyle(on ? Theme.blue : .primary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(label + (on ? ", selected" : ""))
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            do {
                Divider()
                Text(ChartLayer(rawValue: current) != nil ? "Show on the map" : "Show on the page").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
                // the sectional prints its own airspace and waypoints
                ForEach(Sketches.layers.filter { !$0.aviation || current == "topo" || current == "terrain" }, id: \.key) { l in
                    Toggle(isOn: Binding(get: { layers[l.key] ?? true }, set: { layers[l.key] = $0; setLayer(l.key, $0) })) {
                        Label(l.label, systemImage: l.icon).font(.subheadline)
                    }
                    .tint(Theme.blue)
                    .padding(.horizontal, 16).frame(height: 46)
                }
            }
        }
    }
}
