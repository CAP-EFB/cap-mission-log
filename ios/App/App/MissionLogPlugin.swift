import UIKit
import SwiftUI
import Capacitor
import CoreLocation
import PencilKit
import Speech
import AVFoundation
import Vision
import VisionKit
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Mission Log's own native calls, reached from app.js as `MissionLog`:
/// keeping the screen awake, the flight recorder, the sortie's Live
/// Activity on the Lock Screen and in the Dynamic Island, and the PencilKit
/// sketch pad.
@objc(MissionLogPlugin)
public class MissionLogPlugin: CAPPlugin, CAPBridgedPlugin {
    public let identifier = "MissionLogPlugin"
    public let jsName = "MissionLog"
    public let pluginMethods: [CAPPluginMethod] = [
        CAPPluginMethod(name: "setKeepAwake", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "updateSortieActivity", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "endSortieActivity", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "startTrack", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "stopTrack", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "readTrack", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "trackStatus", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "sketchShow", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "sketchFrame", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "sketchVisible", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "sketchBackground", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "sketchHide", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "sketchUndo", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "sketchRedo", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "sketchClear", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "dictateStart", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "dictateStop", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "scanText", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "openSettings", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "nativeForm", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "missionsShow", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "missionsFrame", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "missionsVisible", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "missionsHide", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "missionsToast", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "sortiePicker", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "missionDetails", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "storeLoad", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "storeSave", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "storeInfo", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "briefShow", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "briefFrame", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "briefVisible", returnType: CAPPluginReturnPromise),
        CAPPluginMethod(name: "briefHide", returnType: CAPPluginReturnPromise)
    ]

    /// A native form sheet: text fields and dates, with Cancel and a save
    /// button that waits for the required fields. Resolves with the values
    /// by key, or cancelled. On iPad it opens as a centred card that the
    /// system keeps clear of the keyboard.
    @objc func nativeForm(_ call: CAPPluginCall) {
        let fields = (call.getArray("fields") as? [[String: Any]]) ?? []
        let spec = NativeForm.Spec(
            title: call.getString("title") ?? "",
            subtitle: call.getString("subtitle") ?? "",
            icon: call.getString("icon") ?? "",
            saveLabel: call.getString("saveLabel") ?? "Save",
            note: call.getString("note") ?? "",
            dark: call.getBool("dark") ?? false,
            fields: fields.map { f in
                NativeForm.Field(
                    key: f["key"] as? String ?? "",
                    label: f["label"] as? String ?? "",
                    placeholder: f["placeholder"] as? String ?? "",
                    value: f["value"] as? String ?? "",
                    kind: f["kind"] as? String ?? "text",
                    capitalize: f["capitalize"] as? String ?? "sentences",
                    required: f["required"] as? Bool ?? false,
                    half: f["half"] as? Bool ?? false,
                    options: f["options"] as? [String] ?? [])
            })
        DispatchQueue.main.async {
            guard let presenter = self.bridge?.viewController else { call.reject("no view"); return }
            let form = NativeForm(spec: spec) { values in
                if let values = values { call.resolve(["values": values]) } else { call.resolve(["cancelled": true]) }
            }
            let nav = UINavigationController(rootViewController: form)
            nav.modalPresentationStyle = .formSheet
            nav.preferredContentSize = CGSize(width: 560, height: 440)
            presenter.present(nav, animated: true)
        }
    }

    /// Opens Mission Log's page in the Settings app (microphone, speech
    /// recognition, camera, location). Apple lets an app open only its own page.
    // MARK: Missions

    /// The Missions tab, drawn natively over its place in the web view. The page
    /// sends the list as JSON each time it changes; taps come back as
    /// "missionsAction" events ({act, id}) for the page to carry out.
    @objc func missionsShow(_ call: CAPPluginCall) {
        let frame = rect(call)
        guard let json = call.getString("data")?.data(using: .utf8),
              let data = try? JSONDecoder().decode(MissionsData.self, from: json) else { call.reject("bad missions data"); return }
        DispatchQueue.main.async {
            guard let host = self.bridge?.webView else { call.reject("no web view"); return }
            MissionsPanel.shared.plugin = self
            MissionsPanel.shared.show(in: host, parent: self.bridge?.viewController, frame: frame, data: data)
            call.resolve()
        }
    }

    @objc func missionsFrame(_ call: CAPPluginCall) {
        let frame = rect(call)
        DispatchQueue.main.async { MissionsPanel.shared.setFrame(frame); call.resolve() }
    }

    /// Steps aside while a web sheet is open over the page.
    @objc func missionsVisible(_ call: CAPPluginCall) {
        let visible = call.getBool("visible") ?? true
        DispatchQueue.main.async { MissionsPanel.shared.setVisible(visible); call.resolve() }
    }

    @objc func missionsHide(_ call: CAPPluginCall) {
        DispatchQueue.main.async { MissionsPanel.shared.hide(); call.resolve() }
    }

    /// The page's toasts sit under the native list, so it shows them itself.
    @objc func missionsToast(_ call: CAPPluginCall) {
        let text = call.getString("text") ?? ""
        DispatchQueue.main.async { MissionsPanel.shared.model.flash(text); call.resolve() }
    }

    /// The header's sortie selector: a popover under the sortie name listing
    /// the mission's sorties. Resolves {id} of the one picked, or {} when dismissed.
    private var pickerDelegate: SortiePickerDelegate?

    @objc func sortiePicker(_ call: CAPPluginCall) {
        let frame = rect(call)
        guard let json = call.getString("data")?.data(using: .utf8),
              let data = try? JSONDecoder().decode(SortiePickerData.self, from: json) else { call.reject("bad sorties data"); return }
        DispatchQueue.main.async {
            guard let web = self.bridge?.webView, let parent = self.bridge?.viewController else { call.reject("no web view"); return }
            var answered = false
            let answer: ([String: Any]) -> Void = { result in
                if answered { return }
                answered = true
                call.resolve(result)
            }
            let host = UIHostingController(rootView: SortiePickerView(data: data) { id in
                answer(["id": id])
                parent.dismiss(animated: true)
            })
            host.modalPresentationStyle = .popover
            host.overrideUserInterfaceStyle = data.dark ? .dark : .light
            // header plus fixed-height rows: every row fits; past seven the list scrolls
            let rows = CGFloat(min(data.sorties.count, 7))
            host.preferredContentSize = CGSize(width: 400, height: SortiePickerView.headerHeight + rows * SortiePickerView.rowHeight + 8)
            let delegate = SortiePickerDelegate { answer([:]) }
            self.pickerDelegate = delegate
            if let pop = host.popoverPresentationController {
                pop.sourceView = web
                pop.sourceRect = frame
                pop.permittedArrowDirections = [.up, .down]
                pop.delegate = delegate
            }
            parent.present(host, animated: true)
        }
    }

    /// Mission details as a native form sheet. Resolves {act, values}: act is
    /// save, toggleClosed (with the edits) or delete; {} when cancelled.
    private var detailsDelegate: SortiePickerDelegate?

    @objc func missionDetails(_ call: CAPPluginCall) {
        guard let json = call.getString("data")?.data(using: .utf8),
              let data = try? JSONDecoder().decode(MissionDetailsData.self, from: json) else { call.reject("bad mission data"); return }
        DispatchQueue.main.async {
            guard let parent = self.bridge?.viewController else { call.reject("no view controller"); return }
            var answered = false
            let answer: ([String: Any]) -> Void = { result in
                if answered { return }
                answered = true
                call.resolve(result)
            }
            let host = UIHostingController(rootView: MissionDetailsView(data: data) { result in
                answer(result)
                parent.dismiss(animated: true)
            })
            host.modalPresentationStyle = .formSheet
            host.overrideUserInterfaceStyle = data.dark ? .dark : .light
            host.preferredContentSize = CGSize(width: 560, height: 720)
            let delegate = SortiePickerDelegate { answer([:]) }   // swiped away: cancelled
            self.detailsDelegate = delegate
            host.presentationController?.delegate = delegate
            parent.present(host, animated: true)
        }
    }

    // MARK: Data store

    /// The saved missions and sorties, from the native store: {json, savedAt}
    /// or {} when the store is empty (first launch, before migration).
    @objc func storeLoad(_ call: CAPPluginCall) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                if let json = try MissionStore.shared.load() {
                    call.resolve(["json": json])
                } else {
                    call.resolve([:])
                }
            } catch {
                call.reject("could not read the store: \(error.localizedDescription)")
            }
        }
    }

    /// Writes the whole document; resolves once it is on disk.
    @objc func storeSave(_ call: CAPPluginCall) {
        guard let json = call.getString("json"), !json.isEmpty else { call.reject("nothing to save"); return }
        MissionStore.shared.save(json) { error in
            if let error = error { call.reject("could not save: \(error.localizedDescription)") }
            else { call.resolve() }
        }
    }

    /// Where the store is and what is in it, for Settings and support.
    @objc func storeInfo(_ call: CAPPluginCall) {
        call.resolve(MissionStore.shared.info())
    }

    // MARK: Brief sections

    /// A Brief section as a native form over its pane: the page describes the
    /// section (groups of rows with their values) as JSON; each edit comes back
    /// as a "briefAction" event {act: set, path, value} or {act: goto, key}.
    @objc func briefShow(_ call: CAPPluginCall) {
        let frame = rect(call)
        guard let json = call.getString("data")?.data(using: .utf8),
              let data = try? JSONDecoder().decode(BriefFormData.self, from: json) else { call.reject("bad section data"); return }
        DispatchQueue.main.async {
            guard let host = self.bridge?.webView else { call.reject("no web view"); return }
            BriefPanel.shared.plugin = self
            BriefPanel.shared.show(in: host, parent: self.bridge?.viewController, frame: frame, data: data)
            call.resolve()
        }
    }

    @objc func briefFrame(_ call: CAPPluginCall) {
        let frame = rect(call)
        DispatchQueue.main.async { BriefPanel.shared.setFrame(frame); call.resolve() }
    }

    @objc func briefVisible(_ call: CAPPluginCall) {
        let visible = call.getBool("visible") ?? true
        DispatchQueue.main.async { BriefPanel.shared.setVisible(visible); call.resolve() }
    }

    @objc func briefHide(_ call: CAPPluginCall) {
        DispatchQueue.main.async { BriefPanel.shared.hide(); call.resolve() }
    }

    func briefAction(_ data: [String: Any]) {
        notifyListeners("briefAction", data: data)
    }

    func missionsAction(_ act: String, id: String) {
        notifyListeners("missionsAction", data: ["act": act, "id": id])
    }

    @objc func openSettings(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            guard let url = URL(string: UIApplication.openSettingsURLString) else { call.reject("no settings"); return }
            UIApplication.shared.open(url) { opened in call.resolve(["opened": opened]) }
        }
    }

    // MARK: notes: dictation and scanning

    /// Starts turning speech into text: "dictation" events carry the text so
    /// far (partial while speaking, final at the end). On the iPad where it can.
    @objc func dictateStart(_ call: CAPPluginCall) {
        Dictation.shared.plugin = self
        Dictation.shared.start { error in
            if let error = error { call.reject(error) } else { call.resolve() }
        }
    }

    @objc func dictateStop(_ call: CAPPluginCall) {
        DispatchQueue.main.async { Dictation.shared.stop(); call.resolve() }
    }

    func dictation(text: String, final: Bool) {
        notifyListeners("dictation", data: ["text": text, "final": final])
    }

    func dictationError(_ message: String) {
        NSLog("[dictation] %@", message)
        notifyListeners("dictation", data: ["error": message, "final": true])
    }

    /// Opens the iPad's document camera (auto-crop, several pages), reads the
    /// text off the pages and returns it.
    @objc func scanText(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            guard VNDocumentCameraViewController.isSupported else { call.reject("This iPad cannot scan documents"); return }
            guard let presenter = self.bridge?.viewController else { call.reject("no view"); return }
            let scanner = VNDocumentCameraViewController()
            let delegate = DocumentScan(call: call)
            scanner.delegate = delegate
            DocumentScan.current = delegate
            presenter.present(scanner, animated: true)
        }
    }

    // MARK: sketch pad (PencilKit)

    private func rect(_ call: CAPPluginCall) -> CGRect {
        CGRect(x: call.getDouble("x") ?? 0, y: call.getDouble("y") ?? 0,
               width: call.getDouble("width") ?? 0, height: call.getDouble("height") ?? 0)
    }

    /// Puts the PencilKit canvas over the page's place in the web view, with
    /// the page's background under the strokes and Apple's tool palette.
    /// The same page again only moves it; another page loads that drawing.
    @objc func sketchShow(_ call: CAPPluginCall) {
        let frame = rect(call)
        let pageId = call.getString("pageId") ?? ""
        let drawing = call.getString("drawing") ?? ""
        let background = call.getString("background") ?? ""
        let size = CGSize(width: call.getDouble("pageWidth") ?? 1000, height: call.getDouble("pageHeight") ?? 1250)
        // a map page: the canvas is the map's region, panned and zoomed like the map
        var map: SketchPad.MapView? = nil
        if call.getString("mode") == "map" {
            map = SketchPad.MapView(
                scale: CGFloat(call.getDouble("scale") ?? 1),
                offset: CGPoint(x: call.getDouble("offsetX") ?? 0, y: call.getDouble("offsetY") ?? 0),
                minScale: CGFloat(call.getDouble("minScale") ?? 0.05),
                maxScale: CGFloat(call.getDouble("maxScale") ?? 8))
        }
        DispatchQueue.main.async {
            guard let host = self.bridge?.webView else { call.reject("no web view"); return }
            SketchPad.shared.plugin = self
            SketchPad.shared.show(in: host, frame: frame, pageId: pageId, size: size, drawing: drawing, background: background, map: map)
            call.resolve()
        }
    }

    @objc func sketchFrame(_ call: CAPPluginCall) {
        let frame = rect(call)
        DispatchQueue.main.async { SketchPad.shared.setFrame(frame); call.resolve() }
    }

    /// Hides the canvas for a moment (a sheet over it) without leaving the page.
    @objc func sketchVisible(_ call: CAPPluginCall) {
        let visible = call.getBool("visible") ?? true
        DispatchQueue.main.async { SketchPad.shared.setVisible(visible); call.resolve() }
    }

    @objc func sketchBackground(_ call: CAPPluginCall) {
        let background = call.getString("background") ?? ""
        DispatchQueue.main.async { SketchPad.shared.setBackground(background); call.resolve() }
    }

    /// Leaving the sketch pad: the last strokes are sent, then the canvas goes.
    @objc func sketchHide(_ call: CAPPluginCall) {
        DispatchQueue.main.async { SketchPad.shared.hide(); call.resolve() }
    }

    @objc func sketchUndo(_ call: CAPPluginCall) {
        DispatchQueue.main.async { SketchPad.shared.undo(); call.resolve() }
    }

    @objc func sketchRedo(_ call: CAPPluginCall) {
        DispatchQueue.main.async { SketchPad.shared.redo(); call.resolve() }
    }

    @objc func sketchClear(_ call: CAPPluginCall) {
        DispatchQueue.main.async { SketchPad.shared.clear(); call.resolve() }
    }

    /// A page's strokes changed: its PencilKit drawing (to edit again) and its
    /// ink as a transparent PNG the page's size (for the PDF and printout).
    func sketchChanged(pageId: String, drawing: String, ink: String, viewport: [String: Any]? = nil) {
        var data: [String: Any] = ["pageId": pageId, "drawing": drawing, "ink": ink]
        if let viewport = viewport { data["viewport"] = viewport; data["mode"] = "map" }
        notifyListeners("sketchChanged", data: data)
    }

    /// A map page moved: where the canvas is now, for the map under it to follow.
    func sketchViewport(_ viewport: [String: Any]) {
        notifyListeners("sketchViewport", data: viewport)
    }

    // MARK: flight recorder

    /// Starts recording the flight track for one sortie; keeps going in the
    /// background (with the blue location indicator) until stopTrack.
    @objc func startTrack(_ call: CAPPluginCall) {
        guard let sortieId = call.getString("sortieId"), !sortieId.isEmpty else {
            call.reject("sortieId is required")
            return
        }
        DispatchQueue.main.async {
            TrackRecorder.shared.start(sortieId: sortieId)
            call.resolve(["recording": true, "sortieId": sortieId])
        }
    }

    @objc func stopTrack(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            TrackRecorder.shared.stop()
            call.resolve()
        }
    }

    /// The recorded points for a sortie: [time ms, lat, lon, altitude m, accuracy m, speed m/s, course °].
    @objc func readTrack(_ call: CAPPluginCall) {
        let sortieId = call.getString("sortieId") ?? ""
        // the recorder owns a CLLocationManager, which belongs on the main thread
        DispatchQueue.main.async {
            call.resolve(["points": TrackRecorder.shared.read(sortieId: sortieId)])
        }
    }

    @objc func trackStatus(_ call: CAPPluginCall) {
        DispatchQueue.main.async {
            call.resolve(["sortieId": TrackRecorder.shared.activeSortieId ?? ""])
        }
    }

    /// Stops the iPad dimming and locking while Mission Log is on screen.
    @objc func setKeepAwake(_ call: CAPPluginCall) {
        let enabled = call.getBool("enabled") ?? false
        DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = enabled
            call.resolve()
        }
    }

    /// Starts the sortie's Live Activity, or updates it if one is running.
    /// Times arrive from JavaScript as milliseconds since 1970 (0 = none).
    @objc func updateSortieActivity(_ call: CAPPluginCall) {
        #if canImport(ActivityKit)
        if #available(iOS 16.2, *) {
            guard ActivityAuthorizationInfo().areActivitiesEnabled else {
                call.resolve(["running": false, "reason": "Live Activities are turned off for Mission Log"])
                return
            }
            let date: (String) -> Date? = { key in
                guard let ms = call.getDouble(key), ms > 0 else { return nil }
                return Date(timeIntervalSince1970: ms / 1000)
            }
            let state = SortieActivityAttributes.ContentState(
                phase: call.getString("phase") ?? "",
                airborneSince: date("airborneSince"),
                nextOpsDue: date("nextOpsDue"),
                grid: call.getString("grid") ?? ""
            )
            let content = ActivityContent(state: state, staleDate: nil)
            Task {
                if let running = Activity<SortieActivityAttributes>.activities.first {
                    await running.update(content)
                    call.resolve(["running": true])
                    return
                }
                do {
                    let attributes = SortieActivityAttributes(
                        mission: call.getString("mission") ?? "",
                        sortie: call.getString("sortie") ?? "",
                        callsign: call.getString("callsign") ?? ""
                    )
                    _ = try Activity.request(attributes: attributes, content: content)
                    call.resolve(["running": true])
                } catch {
                    call.resolve(["running": false, "reason": error.localizedDescription])
                }
            }
            return
        }
        #endif
        call.resolve(["running": false, "reason": "Needs iPadOS 16.2 or later"])
    }

    /// Ends the Live Activity at Shut Down, or when the sortie is left.
    @objc func endSortieActivity(_ call: CAPPluginCall) {
        #if canImport(ActivityKit)
        if #available(iOS 16.2, *) {
            Task {
                for activity in Activity<SortieActivityAttributes>.activities {
                    await activity.end(nil, dismissalPolicy: .immediate)
                }
                call.resolve()
            }
            return
        }
        #endif
        call.resolve()
    }
}

/// Records the aircraft's track to a file per sortie, one JSON array per line,
/// so nothing is lost if the app is closed mid-flight. A point is kept every
/// 5 seconds at most, and only when the fix is better than 200 m.
final class TrackRecorder: NSObject, CLLocationManagerDelegate {
    static let shared = TrackRecorder()
    private let manager = CLLocationManager()
    private var lastKept: Date?
    private let activeKey = "missionlog.track.activeSortieId"

    var activeSortieId: String? {
        get { UserDefaults.standard.string(forKey: activeKey) }
        set { UserDefaults.standard.set(newValue, forKey: activeKey) }
    }

    private override init() {
        super.init()
        manager.delegate = self
        manager.activityType = .airborne
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 50
        manager.pausesLocationUpdatesAutomatically = false
    }

    func start(sortieId: String) {
        activeSortieId = sortieId
        lastKept = nil
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
    }

    func stop() {
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        activeSortieId = nil
    }

    private func fileURL(_ sortieId: String) -> URL? {
        let safe = sortieId.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        guard !safe.isEmpty,
              let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("tracks", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("track-\(safe).jsonl")
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let sortieId = activeSortieId, let url = fileURL(sortieId) else { return }
        var lines = ""
        for loc in locations where loc.horizontalAccuracy >= 0 && loc.horizontalAccuracy <= 200 {
            if let last = lastKept, loc.timestamp.timeIntervalSince(last) < 5 { continue }
            lastKept = loc.timestamp
            let point: [Double] = [
                (loc.timestamp.timeIntervalSince1970 * 1000).rounded(),
                loc.coordinate.latitude, loc.coordinate.longitude,
                loc.verticalAccuracy >= 0 ? loc.altitude : -9999,
                loc.horizontalAccuracy,
                loc.speed >= 0 ? loc.speed : -1,
                loc.course >= 0 ? loc.course : -1
            ]
            if let data = try? JSONSerialization.data(withJSONObject: point),
               let text = String(data: data, encoding: .utf8) {
                lines += text + "\n"
            }
        }
        guard !lines.isEmpty, let data = lines.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }

    func read(sortieId: String) -> [[Double]] {
        guard let url = fileURL(sortieId), let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [Double]
        }
    }
}

/// The sketch pad as PencilKit: a canvas the size of the page (1000 points
/// wide, as tall as the screen's shape made it; zoomed to fit its place on
/// screen and pinch-zoomable up to five times), the page's background in an image view under the strokes, and
/// Apple's tool picker. Whether a finger draws follows the iPad's own
/// "Only Draw with Apple Pencil" setting.
///
/// On a map page the canvas is the map's region instead (Web Mercator pixels
/// at one zoom), transparent, over the web map: its pan and zoom are the
/// map's, reported on every frame so the map follows, and the ink sent back
/// is the part on screen.
final class SketchPad: NSObject, PKCanvasViewDelegate {
    struct MapView {
        var scale: CGFloat
        var offset: CGPoint
        var minScale: CGFloat
        var maxScale: CGFloat
    }
    private var map: MapView?
    static let shared = SketchPad()
    weak var plugin: MissionLogPlugin?
    private var canvas: PKCanvasView?
    private let underlay = UIImageView()
    private var toolPicker: AnyObject?   // PKToolPicker, iPadOS 14+
    private var pageId = ""
    private var page = CGSize(width: 1000, height: 1250)
    private var pending: DispatchWorkItem?
    private var loading = false
    private var fitted = false   // zoomed to fit at least once since this page opened

    private func makeCanvas(in host: UIView) -> PKCanvasView {
        let view = PKCanvasView(frame: .zero)
        view.delegate = self
        view.backgroundColor = .clear
        view.isOpaque = false
        view.contentInsetAdjustmentBehavior = .never
        view.showsHorizontalScrollIndicator = false
        view.showsVerticalScrollIndicator = false
        view.bouncesZoom = true
        // paper and charts are light: ink keeps its true colours in dark mode
        view.overrideUserInterfaceStyle = .light
        view.layer.cornerRadius = 0
        view.clipsToBounds = true
        if #available(iOS 14.0, *) { view.drawingPolicy = .default }
        view.tool = PKInkingTool(.pen, color: UIColor(red: 0.09, green: 0.13, blue: 0.18, alpha: 1), width: 4)
        underlay.contentMode = .scaleToFill
        underlay.backgroundColor = .white
        view.insertSubview(underlay, at: 0)
        host.addSubview(view)
        if #available(iOS 14.0, *) {
            let picker = PKToolPicker()
            picker.addObserver(view)
            picker.setVisible(true, forFirstResponder: view)
            toolPicker = picker
        }
        canvas = view
        return view
    }

    func show(in host: UIView, frame: CGRect, pageId: String, size: CGSize, drawing: String, background: String, map: MapView? = nil) {
        let view = canvas ?? makeCanvas(in: host)
        if view.superview !== host { host.addSubview(view) }
        let opening = pageId != self.pageId || size != page
        if opening {
            flush()
            self.pageId = pageId
            page = size
            loading = true
            if let data = Data(base64Encoded: drawing), let loaded = try? PKDrawing(data: data) {
                view.drawing = loaded
            } else {
                view.drawing = PKDrawing()
            }
            view.undoManager?.removeAllActions()
            loading = false
            fitted = false
        }
        self.map = map
        underlay.isHidden = map != nil   // the web map shows through
        if map == nil { setBackground(background) }
        if let map = map, opening {
            view.frame = frame
            view.minimumZoomScale = map.minScale
            view.maximumZoomScale = map.maxScale
            view.zoomScale = map.scale
            layoutUnderlay()
            view.contentOffset = map.offset
            fitted = true
        } else {
            setFrame(frame)
        }
        setVisible(true)
        reportViewport()
    }

    func setFrame(_ frame: CGRect) {
        guard let view = canvas, frame.width > 0, frame.height > 0 else { return }
        if map != nil {
            // a map page keeps its place; only the window onto it changes
            view.frame = frame
            reportViewport()
            return
        }
        let fit = frame.width / page.width
        // keep how far in the crew had zoomed when the page moves or resizes
        let zoom = fitted ? view.zoomScale / max(view.minimumZoomScale, 0.0001) : 1
        view.frame = frame
        view.minimumZoomScale = fit
        view.maximumZoomScale = fit * 5
        view.zoomScale = min(fit * 5, max(fit, fit * zoom))
        fitted = true
        layoutUnderlay()
    }

    func setBackground(_ dataURL: String) {
        guard !dataURL.isEmpty else { return }
        let base64 = dataURL.components(separatedBy: ",").last ?? ""
        if let data = Data(base64Encoded: base64), let image = UIImage(data: data) {
            underlay.image = image
        }
    }

    func setVisible(_ visible: Bool) {
        guard let view = canvas else { return }
        view.isHidden = !visible
        if visible { view.becomeFirstResponder() } else { view.resignFirstResponder() }
        if #available(iOS 14.0, *), let picker = toolPicker as? PKToolPicker {
            picker.setVisible(visible, forFirstResponder: view)
        }
    }

    func hide() {
        flush()
        setVisible(false)
        canvas?.removeFromSuperview()
        pageId = ""
        map = nil
    }

    func undo() { canvas?.undoManager?.undo() }
    func redo() { canvas?.undoManager?.redo() }
    func clear() { canvas?.drawing = PKDrawing() }

    /// The page's size on screen at this zoom: the scroll area, and the background under the strokes.
    private func layoutUnderlay() {
        guard let view = canvas else { return }
        let size = CGSize(width: page.width * view.zoomScale, height: page.height * view.zoomScale)
        view.contentSize = size
        underlay.frame = CGRect(origin: .zero, size: size)
        view.sendSubviewToBack(underlay)
    }

    // the background follows the strokes as they zoom and scroll
    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        layoutUnderlay()
        reportViewport()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { reportViewport() }

    // a map page's picture is the view on screen: send it once the map settles
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settled() }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { if !decelerate { settled() } }
    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) { settled() }

    private func settled() {
        guard map != nil else { return }
        schedule(after: 0.8)
    }

    private func viewport() -> [String: Any]? {
        guard let view = canvas, map != nil else { return nil }
        return ["pageId": pageId, "x": Double(view.contentOffset.x), "y": Double(view.contentOffset.y),
                "scale": Double(view.zoomScale), "width": Double(view.bounds.width), "height": Double(view.bounds.height)]
    }

    private func reportViewport() {
        if let v = viewport() { plugin?.sketchViewport(v) }
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !loading else { return }
        schedule(after: 0.6)
    }

    private func schedule(after seconds: Double) {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.send() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func flush() {
        guard let work = pending else { return }
        work.cancel()
        pending = nil
        send()
    }

    private func send() {
        pending = nil
        guard let view = canvas, !pageId.isEmpty else { return }
        let drawing = view.drawing
        var image = UIImage()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        if map != nil {
            // the ink on screen, at screen size, with where the screen is
            let z = max(view.zoomScale, 0.0001)
            let visible = CGRect(x: view.contentOffset.x / z, y: view.contentOffset.y / z,
                                 width: view.bounds.width / z, height: view.bounds.height / z)
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                image = UIGraphicsImageRenderer(size: view.bounds.size, format: format).image { _ in
                    drawing.image(from: visible, scale: z).draw(in: CGRect(origin: .zero, size: view.bounds.size))
                }
            }
            let ink = drawing.strokes.isEmpty ? "" : "data:image/png;base64," + (image.pngData()?.base64EncodedString() ?? "")
            plugin?.sketchChanged(pageId: pageId, drawing: drawing.strokes.isEmpty ? "" : drawing.dataRepresentation().base64EncodedString(),
                                  ink: ink, viewport: viewport())
            return
        }
        // rendered in light mode, so black ink stays black in the PDF
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            image = UIGraphicsImageRenderer(size: page, format: format).image { _ in
                drawing.image(from: CGRect(origin: .zero, size: page), scale: 1).draw(in: CGRect(origin: .zero, size: page))
            }
        }
        let ink = drawing.strokes.isEmpty ? "" : "data:image/png;base64," + (image.pngData()?.base64EncodedString() ?? "")
        plugin?.sketchChanged(pageId: pageId, drawing: drawing.strokes.isEmpty ? "" : drawing.dataRepresentation().base64EncodedString(), ink: ink)
    }
}

/// Speech to text for the notes: on-device recognition where the iPad
/// supports it, partial results as the crew speaks.
final class Dictation {
    static let shared = Dictation()
    weak var plugin: MissionLogPlugin?
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))

    func start(done: @escaping (String?) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            guard status == .authorized else { DispatchQueue.main.async { done("Speech recognition is off for Mission Log in Settings") }; return }
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                DispatchQueue.main.async {
                    guard granted else { done("The microphone is off for Mission Log in Settings"); return }
                    do { try self.begin(); done(nil) } catch {
                        NSLog("[dictation] could not start: %@", error.localizedDescription)
                        done(error.localizedDescription)
                    }
                }
            }
        }
    }

    /// Whether the words are worked out on the iPad (works with no signal).
    private(set) var onDevice = false

    private func begin() throws {
        stop()
        guard let recognizer = recognizer, recognizer.isAvailable else { throw NSError(domain: "Dictation", code: 1, userInfo: [NSLocalizedDescriptionKey: "Dictation is not available right now"]) }
        NSLog("[dictation] start, on-device supported: %@", recognizer.supportsOnDeviceRecognition ? "yes" : "no")
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        onDevice = recognizer.supportsOnDeviceRecognition
        if onDevice { request.requiresOnDeviceRecognition = true }
        if #available(iOS 16.0, *) { request.addsPunctuation = true }
        self.request = request
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
            request.append(buffer)
        }
        engine.prepare()
        try engine.start()
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            if let result = result {
                self?.plugin?.dictation(text: result.bestTranscription.formattedString, final: result.isFinal)
            }
            if let error = error as NSError? {
                // 1110: no speech heard; 203/301: cancelled by Stop. Anything else is worth saying.
                let quiet = [1110, 203, 301, 216].contains(error.code)
                if !quiet { self?.plugin?.dictationError(error.localizedDescription + " (" + error.domain + " " + String(error.code) + ")") }
                else { self?.plugin?.dictation(text: result?.bestTranscription.formattedString ?? "", final: true) }
            }
            if error != nil || (result?.isFinal ?? false) {
                DispatchQueue.main.async { self?.stop() }
            }
        }
    }

    func stop() {
        if engine.isRunning {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        request = nil
        task?.finish()
        task = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// The document camera's pages, read with Vision's accurate text recognition.
final class DocumentScan: NSObject, VNDocumentCameraViewControllerDelegate {
    static var current: DocumentScan?
    let call: CAPPluginCall
    init(call: CAPPluginCall) { self.call = call }

    func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
        controller.dismiss(animated: true)
        let images = (0..<scan.pageCount).map { scan.imageOfPage(at: $0) }
        DispatchQueue.global(qos: .userInitiated).async {
            var pages: [String] = []
            for image in images {
                guard let cg = image.cgImage else { continue }
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
                let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                pages.append(lines.joined(separator: "\n"))
            }
            self.call.resolve(["text": pages.joined(separator: "\n\n"), "pages": images.count])
            DocumentScan.current = nil
        }
    }

    func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
        controller.dismiss(animated: true)
        call.resolve(["text": "", "pages": 0])
        DocumentScan.current = nil
    }

    func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
        controller.dismiss(animated: true)
        call.reject(error.localizedDescription)
        DocumentScan.current = nil
    }
}

/// Mission Log's own form sheet, in the app's colours: the navy header bar
/// with a filled Add, a heading with an icon, and a white card of fields with
/// small uppercase labels over rounded input boxes, as in the web forms.
/// Light or dark follows the app's own theme setting.
final class NativeForm: UIViewController, UITextFieldDelegate {
    struct Field { let key, label, placeholder, value, kind, capitalize: String; let required, half: Bool; let options: [String] }
    struct Spec { let title, subtitle, icon, saveLabel, note: String; let dark: Bool; let fields: [Field] }

    private let spec: Spec
    private let done: ([String: String]?) -> Void
    private var finished = false
    private var textFields: [String: UITextField] = [:]
    private var datePickers: [String: UIDatePicker] = [:]
    private var selectValues: [String: String] = [:]
    private let scroll = UIScrollView()
    private var addButton: UIButton?          // the capsule, before iPadOS 26
    private var addItem: UIBarButtonItem?     // the bar's own button

    // the app's tokens (styles.css), light and dark
    private struct Palette {
        let bg, card, input, text, muted, line, lineStrong, blue, blueBtn: UIColor
    }
    private static func hex(_ v: UInt32) -> UIColor {
        UIColor(red: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }
    private lazy var c: Palette = spec.dark
        ? Palette(bg: Self.hex(0x0c1218), card: Self.hex(0x18212b), input: Self.hex(0x10181f), text: Self.hex(0xe8eef4),
                  muted: Self.hex(0x93a3b3), line: Self.hex(0x2a3644), lineStrong: Self.hex(0x3d4c5c), blue: Self.hex(0x58adf6), blueBtn: Self.hex(0x1f7fd4))
        : Palette(bg: Self.hex(0xdde2e8), card: .white, input: .white, text: Self.hex(0x17212b),
                  muted: Self.hex(0x5b6977), line: Self.hex(0xd2d9e1), lineStrong: Self.hex(0xb1bdc9), blue: Self.hex(0x1270c0), blueBtn: Self.hex(0x1877cc))
    private let chrome = NativeForm.hex(0x1c2632)
    private let chromeActive = NativeForm.hex(0x4ea8f5)

    init(spec: Spec, done: @escaping ([String: String]?) -> Void) {
        self.spec = spec
        self.done = done
        super.init(nibName: nil, bundle: nil)
        overrideUserInterfaceStyle = spec.dark ? .dark : .light
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    // "24 NOV 26", as the mission date is written elsewhere in the app
    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "dd MMM yy"
        return f
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = c.bg
        // the heading below carries the title; the bar holds only Cancel and Add

        // the header bar: the app's navy, white title, blue Cancel, a filled Add
        let bar = UINavigationBarAppearance()
        bar.configureWithOpaqueBackground()
        bar.backgroundColor = chrome
        bar.shadowColor = .clear
        bar.titleTextAttributes = [.foregroundColor: UIColor.white, .font: UIFont.systemFont(ofSize: 17, weight: .semibold)]
        navigationItem.standardAppearance = bar
        navigationItem.scrollEdgeAppearance = bar
        navigationItem.compactAppearance = bar
        navigationController?.navigationBar.tintColor = chromeActive
        navigationController?.overrideUserInterfaceStyle = .dark   // the bar is always navy
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancel))

        if #available(iOS 26.0, *) {
            // iPadOS 26 puts bar buttons in glass: the prominent style is one blue glass pill
            let item = UIBarButtonItem(title: spec.saveLabel, style: .prominent, target: self, action: #selector(saveFromBar))
            item.tintColor = c.blueBtn
            addItem = item
        } else {
            var add = UIButton.Configuration.filled()
            add.title = spec.saveLabel
            add.baseBackgroundColor = c.blueBtn
            add.baseForegroundColor = .white
            add.cornerStyle = .capsule
            add.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16)
            add.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { a in
                var a = a; a.font = UIFont.systemFont(ofSize: 15, weight: .bold); return a
            }
            let button = UIButton(configuration: add, primaryAction: UIAction { [weak self] _ in self?.saveTapped() })
            addButton = button
            addItem = UIBarButtonItem(customView: button)
        }
        navigationItem.rightBarButtonItem = addItem

        // the page: heading, card of fields, note
        scroll.alwaysBounceVertical = true
        scroll.keyboardDismissMode = .interactive
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        let page = UIStackView()
        page.axis = .vertical
        page.spacing = 14
        page.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(page)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            page.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            page.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20),
            page.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 20),
            page.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24)
        ])

        page.addArrangedSubview(heading())
        let card = UIStackView()
        card.axis = .vertical
        card.spacing = 16
        card.isLayoutMarginsRelativeArrangement = true
        card.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 18, leading: 18, bottom: 18, trailing: 18)
        card.backgroundColor = c.card
        card.layer.cornerRadius = 14
        card.layer.borderWidth = 1
        card.layer.borderColor = c.line.cgColor
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = spec.dark ? 0 : 0.06
        card.layer.shadowRadius = 6
        card.layer.shadowOffset = CGSize(width: 0, height: 2)
        // fields marked half go two to a line; the rest take a line each
        var pair: [UIView] = []
        for field in spec.fields {
            let view = fieldView(field)
            if field.half {
                pair.append(view)
                if pair.count == 2 { card.addArrangedSubview(row(pair)); pair = [] }
            } else {
                if !pair.isEmpty { card.addArrangedSubview(row(pair)); pair = [] }
                card.addArrangedSubview(view)
            }
        }
        if !pair.isEmpty { card.addArrangedSubview(row(pair)) }
        page.addArrangedSubview(card)

        if !spec.note.isEmpty {
            let note = UILabel()
            note.text = spec.note
            note.numberOfLines = 0
            note.font = .systemFont(ofSize: 13)
            note.textColor = c.muted
            page.addArrangedSubview(note)
        }
        updateSave()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let first = spec.fields.first(where: { $0.kind == "text" }) { textFields[first.key]?.becomeFirstResponder() }
    }

    private func heading() -> UIView {
        let badge = UIView()
        badge.backgroundColor = chrome
        badge.layer.cornerRadius = 12
        badge.translatesAutoresizingMaskIntoConstraints = false
        let symbol = UIImageView(image: UIImage(systemName: spec.icon.isEmpty ? "text.book.closed" : spec.icon) ?? UIImage(systemName: "doc.text"))
        symbol.tintColor = chromeActive
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
        symbol.translatesAutoresizingMaskIntoConstraints = false
        badge.addSubview(symbol)
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: 46), badge.heightAnchor.constraint(equalToConstant: 46),
            symbol.centerXAnchor.constraint(equalTo: badge.centerXAnchor), symbol.centerYAnchor.constraint(equalTo: badge.centerYAnchor)
        ])
        let title = UILabel()
        title.text = spec.title
        title.font = .systemFont(ofSize: 22, weight: .bold)
        title.textColor = c.text
        let sub = UILabel()
        sub.text = spec.subtitle
        sub.font = .systemFont(ofSize: 14)
        sub.textColor = c.muted
        let words = UIStackView(arrangedSubviews: [title, sub])
        words.axis = .vertical
        words.spacing = 1
        let row = UIStackView(arrangedSubviews: [badge, words])
        row.spacing = 14
        row.alignment = .center
        return row
    }

    private func row(_ views: [UIView]) -> UIView {
        let r = UIStackView(arrangedSubviews: views)
        r.axis = .horizontal
        r.spacing = 14
        r.distribution = .fillEqually
        r.alignment = .top
        return r
    }

    // a small uppercase label above a rounded, bordered box, as in the app
    private func fieldView(_ field: Field) -> UIView {
        let label = UILabel()
        label.attributedText = NSAttributedString(string: field.label.uppercased(), attributes: [
            .kern: 0.9, .font: UIFont.systemFont(ofSize: 11.5, weight: .bold), .foregroundColor: c.muted])
        let box = UIView()
        box.backgroundColor = c.input
        box.layer.cornerRadius = 10
        box.layer.borderWidth = 1
        box.layer.borderColor = c.lineStrong.cgColor
        box.translatesAutoresizingMaskIntoConstraints = false
        box.heightAnchor.constraint(equalToConstant: 46).isActive = true
        let control: UIView
        if field.kind == "select" {
            selectValues[field.key] = field.value
            var config = UIButton.Configuration.plain()
            config.baseForegroundColor = c.text
            config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)
            config.imagePlacement = .trailing
            config.imagePadding = 8
            config.image = UIImage(systemName: "chevron.up.chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
            let button = UIButton(configuration: config)
            button.tintColor = c.muted
            button.contentHorizontalAlignment = .leading
            let setTitle: (String) -> Void = { [weak button, c] value in
                guard let button = button else { return }
                var cfg = button.configuration
                cfg?.attributedTitle = AttributedString(value.isEmpty ? (field.placeholder.isEmpty ? "Select" : field.placeholder) : value,
                    attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 17), .foregroundColor: value.isEmpty ? c.muted : c.text]))
                button.configuration = cfg
            }
            // the menu ticks the current choice; the button shows it (or the placeholder)
            func menu(_ current: String) -> UIMenu {
                UIMenu(children: ([""] + field.options).map { option in
                    UIAction(title: option.isEmpty ? "No type" : option, state: option == current ? .on : .off) { [weak self, weak button] _ in
                        self?.selectValues[field.key] = option
                        setTitle(option)
                        button?.menu = menu(option)
                    }
                })
            }
            button.menu = menu(field.value)
            button.showsMenuAsPrimaryAction = true
            setTitle(field.value)
            control = button
        } else if field.kind == "date" {
            let picker = UIDatePicker()
            picker.datePickerMode = .date
            picker.preferredDatePickerStyle = .compact
            picker.tintColor = c.blue
            picker.contentHorizontalAlignment = .leading
            if let d = NativeForm.dateFormat.date(from: field.value.capitalized) { picker.date = d }
            datePickers[field.key] = picker
            control = picker
        } else {
            let text = UITextField()
            text.text = field.value
            text.font = .systemFont(ofSize: 17)
            text.textColor = c.text
            text.tintColor = c.blue
            text.attributedPlaceholder = NSAttributedString(string: field.placeholder, attributes: [.foregroundColor: c.muted.withAlphaComponent(0.7)])
            text.clearButtonMode = .whileEditing
            text.autocorrectionType = .no
            text.spellCheckingType = .no
            text.autocapitalizationType = field.capitalize == "characters" ? .allCharacters : field.capitalize == "words" ? .words : field.capitalize == "none" ? .none : .sentences
            text.delegate = self
            text.addTarget(self, action: #selector(changed), for: .editingChanged)
            text.addTarget(self, action: #selector(focusChanged(_:)), for: [.editingDidBegin, .editingDidEnd])
            textFields[field.key] = text
            control = text
        }
        control.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(control)
        NSLayoutConstraint.activate([
            control.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 12),
            control.trailingAnchor.constraint(lessThanOrEqualTo: box.trailingAnchor, constant: -8),
            control.centerYAnchor.constraint(equalTo: box.centerYAnchor)
        ])
        if field.kind != "date" { control.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: field.kind == "select" ? -12 : -8).isActive = true }
        let stack = UIStackView(arrangedSubviews: [label, box])
        stack.axis = .vertical
        stack.spacing = 6
        return stack
    }

    // the focused box takes the app's blue ring
    @objc private func focusChanged(_ field: UITextField) {
        guard let box = field.superview else { return }
        let on = field.isFirstResponder
        box.layer.borderColor = (on ? c.blue : c.lineStrong).cgColor
        box.layer.borderWidth = on ? 2 : 1
    }

    @objc private func changed() { updateSave() }

    private func updateSave() {
        let ready = spec.fields.filter { $0.required && $0.kind == "text" }.allSatisfy {
            !(textFields[$0.key]?.text ?? $0.value).trimmingCharacters(in: .whitespaces).isEmpty
        }
        addItem?.isEnabled = ready
        addButton?.isEnabled = ready
        addButton?.alpha = ready ? 1 : 0.45
    }

    // Return moves to the next field; on the last one it saves.
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        let texts = spec.fields.filter { $0.kind == "text" }.compactMap { textFields[$0.key] }
        if let i = texts.firstIndex(of: textField), i + 1 < texts.count { texts[i + 1].becomeFirstResponder() }
        else if addItem?.isEnabled == true { saveTapped() }
        return false
    }

    @objc private func cancel() { finish(nil) }
    @objc private func saveFromBar() { saveTapped() }

    private func saveTapped() {
        var values: [String: String] = [:]
        for field in spec.fields {
            if field.kind == "date", let picker = datePickers[field.key] {
                values[field.key] = NativeForm.dateFormat.string(from: picker.date).uppercased()
            } else if field.kind == "select" {
                values[field.key] = selectValues[field.key] ?? field.value
            } else {
                values[field.key] = (textFields[field.key]?.text ?? field.value).trimmingCharacters(in: .whitespaces)
            }
        }
        finish(values)
    }

    private func finish(_ values: [String: String]?) {
        guard !finished else { return }
        finished = true
        view.endEditing(true)
        dismiss(animated: true) { self.done(values) }
    }

    // swiping the sheet away is a cancel
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if !finished { finished = true; done(nil) }
    }
}

// MARK: - Missions list

struct MissionsData: Decodable {
    struct Sortie: Decodable, Identifiable, Hashable {
        let id, label, type, aircraft, times, crew, status, next: String
        let logged: Int
        let current: Bool
    }
    struct Mission: Decodable, Identifiable, Hashable {
        let id, number, name, symbol, date, hobbs: String
        let closed, current: Bool
        let sorties: [Sortie]
        var detail: String { [name, symbol, date].filter { !$0.isEmpty }.joined(separator: " · ") }
    }
    let dark: Bool
    let missions: [Mission]
}

final class MissionsModel: ObservableObject {
    @Published var data = MissionsData(dark: false, missions: [])
    @Published var expanded: Set<String> = []
    @Published var toast: String?
    var send: (String, String) -> Void = { _, _ in }
    private var lastCurrent: String?
    private var toastWork: DispatchWorkItem?

    func apply(_ new: MissionsData) {
        // the current mission opens when it becomes current; the rest stay as the user left them
        let current = new.missions.first(where: { $0.current })?.id
        if let current = current, current != lastCurrent { expanded.insert(current) }
        lastCurrent = current
        data = new
    }

    func flash(_ text: String) {
        toastWork?.cancel()
        withAnimation(.spring(response: 0.3)) { toast = text }
        let work = DispatchWorkItem { [weak self] in withAnimation(.easeOut(duration: 0.25)) { self?.toast = nil } }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6, execute: work)
    }
}

/// The app's colours, as in the web theme and the native forms.
private struct MissionsPalette {
    let bg, card, text, muted, line, blue, blueSoft, green, greenSoft, navy, navy2: Color
    static func hex(_ v: UInt32, _ a: Double = 1) -> Color {
        Color(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255, opacity: a)
    }
    static func of(_ dark: Bool) -> MissionsPalette {
        dark
            ? MissionsPalette(bg: hex(0x0c1218), card: hex(0x161f29), text: hex(0xe8eef4), muted: hex(0x8d9cad), line: hex(0x263241),
                              blue: hex(0x58adf6), blueSoft: hex(0x58adf6, 0.15), green: hex(0x5fd08a), greenSoft: hex(0x5fd08a, 0.15),
                              navy: hex(0x15202c), navy2: hex(0x174a7c))
            : MissionsPalette(bg: hex(0xe6eaef), card: .white, text: hex(0x17212b), muted: hex(0x5b6977), line: hex(0xd8dfe7),
                              blue: hex(0x1270c0), blueSoft: hex(0x1270c0, 0.10), green: hex(0x1d8a4c), greenSoft: hex(0x1d8a4c, 0.11),
                              navy: hex(0x1c2632), navy2: hex(0x1d5d9c))
    }
}

struct MissionsScreen: View {
    @ObservedObject var model: MissionsModel
    @State private var deleting: MissionsData.Sortie?

    private var c: MissionsPalette { .of(model.data.dark) }

    private var open: [MissionsData.Mission] { model.data.missions.filter { !$0.closed } }
    private var closed: [MissionsData.Mission] { model.data.missions.filter { $0.closed } }
    private var current: MissionsData.Mission? { model.data.missions.first { $0.current } }

    var body: some View {
        VStack(spacing: 0) {
            // the current mission stays put; the missions scroll under it
            if let m = current {
                hero(m)
                    .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 6)
                    .zIndex(1)
            }
            List {
                if model.data.missions.isEmpty {
                    emptyState
                }
                if !open.isEmpty {
                    Section { ForEach(open) { missionGroup($0) } } header: { header("Open", open.count) }
                }
                if !closed.isEmpty {
                    Section { ForEach(closed) { missionGroup($0) } } header: { header("Closed", closed.count) }
                }
                if !model.data.missions.isEmpty {
                    Section {} footer: {
                        Text("Missions and their air sorties are created in WMIRS. Add each here with the numbers WMIRS gave it. Everything stays on this iPad.")
                            .frame(maxWidth: .infinity, alignment: .center).multilineTextAlignment(.center)
                            .padding(.bottom, 72)   // clear of the add button
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            // rows fade out as they scroll up under the card, rather than stop at a hard line
            .mask(
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 28)
                    Rectangle()
                }
            )
        }
        .background(c.bg)
        .tint(c.blue)
        .overlay(alignment: .bottomTrailing) { addButton.padding(24) }
        .overlay(alignment: .bottom) {
            if let text = model.toast {
                Label(text, systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16).padding(.vertical, 11)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.18), radius: 12, y: 5)
                    .padding(.bottom, 34)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .confirmationDialog(deleting.map { "Delete \($0.label)?" } ?? "", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete sortie", role: .destructive) { if let s = deleting { model.send("deleteSortie", s.id) }; deleting = nil }
        } message: {
            Text("Its checkpoints, times, observations, notes, sketches and debrief are deleted too. This cannot be undone.")
        }
    }

    // MARK: pieces

    /// The floating add button: a mission, or a sortie of the current mission.
    private var addButton: some View {
        Menu {
            Button { model.send("addMission", "") } label: { Label("Add mission", systemImage: "text.book.closed") }
            if let m = current, !m.closed {
                Button { model.send("addSortie", m.id) } label: { Label("Add sortie to \(m.number)", systemImage: "list.bullet.clipboard") }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 62, height: 62)
                .background(Circle().fill(LinearGradient(colors: [c.blue, c.navy2], startPoint: .top, endPoint: .bottom)))
                .shadow(color: .black.opacity(0.28), radius: 12, y: 6)
        }
        .accessibilityLabel("Add")
    }

    private var emptyState: some View {
        Section {
            VStack(spacing: 12) {
                ZStack {
                    Circle().fill(c.blueSoft).frame(width: 84, height: 84)
                    Image(systemName: "text.book.closed.fill").font(.system(size: 36)).foregroundStyle(c.blue)
                }
                Text("No missions yet").font(.title3.weight(.bold))
                Text("Add each mission from WMIRS, then its air sorties.").font(.subheadline).foregroundStyle(c.muted)
                Button { model.send("addMission", "") } label: {
                    Label("Add mission", systemImage: "plus").font(.headline).padding(.horizontal, 8).padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).padding(.top, 4)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 36)
        }
        .listRowBackground(c.card)
    }

    /// The current sortie: its mission, and the sortie with the way into it.
    private func hero(_ m: MissionsData.Mission) -> some View {
        let sortie = m.sorties.first { $0.current } ?? m.sorties.last { $0.status != "Closed" } ?? m.sorties.last
        return Group {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(m.closed ? "CURRENT SORTIE · MISSION CLOSED" : "CURRENT SORTIE")
                            .font(.caption.weight(.heavy)).tracking(1.2).foregroundStyle(.white.opacity(0.65))
                        Text(m.number).font(.system(size: 30, weight: .bold, design: .rounded)).foregroundStyle(.white)
                        if !m.name.isEmpty {
                            Text(m.name).font(.headline).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                        }
                    }
                    Spacer()
                    Button { model.send("missionDetails", m.id) } label: {
                        Image(systemName: "ellipsis").font(.headline).foregroundStyle(.white)
                            .frame(width: 38, height: 38).background(.white.opacity(0.14), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Mission details")
                }
                HStack(spacing: 8) {
                    if !m.symbol.isEmpty { chip(m.symbol, "number") }
                    if !m.date.isEmpty { chip(m.date, "calendar") }
                    chip("\(m.sorties.count) sortie\(m.sorties.count == 1 ? "" : "s")", "airplane")
                    if !m.hobbs.isEmpty { chip(m.hobbs + " Hobbs", "clock") }
                }
                if let s = sortie {
                    HStack(spacing: 12) {
                        statusIcon(s.status, size: 40, onDark: true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.label).font(.headline).foregroundStyle(.white)
                            Text(sortieLine(s).isEmpty ? "Not flown yet" : sortieLine(s))
                                .font(.subheadline).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        // where the sortie stands: Brief, Fly, Debrief or Close
                        Button { model.send("openSortie", s.id) } label: {
                            HStack(spacing: 6) { Image(systemName: stageIcon(s.next)); Text(s.next) }
                                .font(.headline).foregroundStyle(c.navy)
                                .padding(.horizontal, 18).padding(.vertical, 10)
                                .background(.white, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(12)
                    .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else if !m.closed {
                    Button { model.send("addSortie", m.id) } label: {
                        Label("Add the first sortie", systemImage: "plus")
                            .font(.headline).foregroundStyle(c.navy)
                            .padding(.horizontal, 18).padding(.vertical, 10)
                            .background(.white, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                ZStack(alignment: .bottomTrailing) {
                    LinearGradient(colors: [c.navy, c.navy2], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "airplane").font(.system(size: 170, weight: .bold))
                        .foregroundStyle(.white.opacity(0.05)).rotationEffect(.degrees(-30)).offset(x: 30, y: 40)
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: c.navy.opacity(0.25), radius: 14, y: 6)
        }
    }

    private func stageIcon(_ stage: String) -> String {
        switch stage {
        case "Fly": return "airplane"
        case "Debrief": return "checkmark.circle"
        case "Close": return "lock"
        default: return "list.bullet.clipboard"
        }
    }

    private func chip(_ text: String, _ icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.9))
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(.white.opacity(0.13), in: Capsule())
            .lineLimit(1)
    }

    private func header(_ title: String, _ count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.subheadline.weight(.bold)).textCase(nil).foregroundStyle(c.text)
            Text("\(count)").font(.caption.weight(.bold)).monospacedDigit()
                .padding(.horizontal, 7).padding(.vertical, 1)
                .background(Capsule().fill(c.blueSoft)).foregroundStyle(c.blue)
        }
    }

    private func currentTag() -> some View {
        Text("Current").font(.caption2.weight(.heavy)).tracking(0.3)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(Capsule().fill(c.blue)).foregroundStyle(.white)
    }

    private func sortieLine(_ s: MissionsData.Sortie) -> String {
        [s.type, s.aircraft, s.times].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Flying, Signed, Closed or not flown yet, as an icon in a circle.
    private func statusIcon(_ status: String, size: CGFloat, onDark: Bool = false) -> some View {
        let (icon, fg, bg): (String, Color, Color) = {
            switch status {
            case "Flying": return ("airplane", .white, c.blue)
            case "Signed": return ("checkmark.seal.fill", c.green, onDark ? .white.opacity(0.9) : c.greenSoft)
            case "Closed": return ("lock.fill", onDark ? .white : c.muted, onDark ? .white.opacity(0.16) : c.line)
            default: return ("airplane.departure", onDark ? .white : c.blue, onDark ? .white.opacity(0.16) : c.blueSoft)
            }
        }()
        return Image(systemName: icon).font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(fg).frame(width: size, height: size).background(bg, in: Circle())
    }

    private func expandedBinding(_ m: MissionsData.Mission) -> Binding<Bool> {
        Binding(
            get: { model.expanded.contains(m.id) },
            set: { open in
                // opening a mission only shows its sorties; picking one makes it current
                if open { model.expanded.insert(m.id) } else { model.expanded.remove(m.id) }
            })
    }

    @ViewBuilder private func missionGroup(_ m: MissionsData.Mission) -> some View {
        DisclosureGroup(isExpanded: expandedBinding(m)) {
            ForEach(m.sorties) { sortieRow($0, in: m) }
            if !m.closed {
                Button { model.send("addSortie", m.id) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus").font(.system(size: 15, weight: .bold))
                            .frame(width: 34, height: 34).background(c.blueSoft, in: Circle())
                        Text("Add sortie").font(.body.weight(.semibold))
                    }
                }
                .listRowBackground(c.card)
            } else if m.sorties.isEmpty {
                Text("No sorties").foregroundStyle(c.muted).listRowBackground(c.card)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: m.closed ? "lock.fill" : "text.book.closed.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(m.closed ? c.muted : (m.current ? .white : c.blue))
                    .frame(width: 42, height: 42)
                    .background(m.closed ? c.line : (m.current ? c.blue : c.blueSoft), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(m.number).font(.headline).foregroundStyle(c.text)
                        if m.current { currentTag() }
                    }
                    Text(m.detail.isEmpty ? "No details yet" : m.detail)
                        .font(.subheadline).foregroundStyle(c.muted).lineLimit(1)
                }
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Image(systemName: "airplane").font(.caption2.weight(.bold))
                    Text("\(m.sorties.count)").font(.subheadline.weight(.semibold)).monospacedDigit()
                }
                .foregroundStyle(c.muted)
            }
            .padding(.vertical, 6)
            .contextMenu {
                Button { model.send("missionDetails", m.id) } label: { Label("Mission details", systemImage: "info.circle") }
                if !m.closed {
                    Button { model.send("addSortie", m.id) } label: { Label("Add sortie", systemImage: "plus") }
                }
                Divider()
                Button { model.send("toggleClosed", m.id) } label: {
                    m.closed ? Label("Reopen mission", systemImage: "lock.open") : Label("Close mission", systemImage: "lock")
                }
            }
        }
        .listRowBackground(c.card)
    }

    @ViewBuilder private func sortieRow(_ s: MissionsData.Sortie, in m: MissionsData.Mission) -> some View {
        // a tap makes the sortie current; Open (on the card, or long-press) goes into it
        Button { if !s.current { model.send("selectSortie", s.id) } } label: {
            HStack(spacing: 12) {
                statusIcon(s.status, size: 34)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(s.label).font(.body.weight(.semibold)).foregroundStyle(c.text)
                        if s.current { currentTag() }
                        if !s.status.isEmpty {
                            Text(s.status).font(.caption2.weight(.bold))
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Capsule().fill(s.status == "Flying" ? c.blueSoft : c.greenSoft))
                                .foregroundStyle(s.status == "Flying" ? c.blue : c.green)
                        }
                    }
                    Text(sortieLine(s).isEmpty ? "Not flown yet" : sortieLine(s))
                        .font(.subheadline).foregroundStyle(c.muted).lineLimit(1)
                    let more = [s.logged > 0 ? "\(s.logged) logged" : "", s.crew].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !more.isEmpty {
                        Text(more).font(.caption).foregroundStyle(c.muted.opacity(0.85)).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(s.current ? c.blueSoft : c.card)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { deleting = s } label: { Label("Delete", systemImage: "trash") }
            if !m.closed {
                Button { model.send("copySortie", s.id) } label: { Label("Copy", systemImage: "doc.on.doc") }.tint(c.blue)
            }
        }
        .contextMenu {
            Button { model.send("openSortie", s.id) } label: { Label("Open", systemImage: "arrow.right.circle") }
            if !m.closed {
                Button { model.send("copySortie", s.id) } label: { Label("Copy sortie", systemImage: "doc.on.doc") }
            }
            Divider()
            Button(role: .destructive) { deleting = s } label: { Label("Delete sortie", systemImage: "trash") }
        }
    }
}

// MARK: - Header sortie switcher

struct SortiePickerData: Decodable {
    struct Sortie: Decodable, Identifiable {
        let id, label, meta, status: String
        let current: Bool
    }
    let dark: Bool
    let title, subtitle: String
    let sorties: [Sortie]
}

final class SortiePickerDelegate: NSObject, UIPopoverPresentationControllerDelegate {
    let dismissed: () -> Void
    init(dismissed: @escaping () -> Void) { self.dismissed = dismissed }
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { dismissed() }
    // a popover on the iPad, never a sheet
    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle { .none }
}

struct SortiePickerView: View {
    static let headerHeight: CGFloat = 70
    static let rowHeight: CGFloat = 66
    let data: SortiePickerData
    let choose: (String) -> Void
    private var c: MissionsPalette { .of(data.dark) }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(data.title).font(.headline).foregroundStyle(c.text)
                Text(data.subtitle).font(.subheadline).foregroundStyle(c.muted)
            }
            .frame(maxWidth: .infinity, minHeight: Self.headerHeight, maxHeight: Self.headerHeight, alignment: .leading)
            .padding(.horizontal, 18)
            Divider()
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(data.sorties) { s in
                        Button { choose(s.id) } label: {
                            HStack(spacing: 12) {
                                icon(s.status)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(s.label).font(.body.weight(.semibold)).foregroundStyle(c.text)
                                        if !s.status.isEmpty {
                                            Text(s.status).font(.caption2.weight(.bold))
                                                .padding(.horizontal, 7).padding(.vertical, 2)
                                                .background(Capsule().fill(s.status == "Flying" ? c.blueSoft : c.greenSoft))
                                                .foregroundStyle(s.status == "Flying" ? c.blue : c.green)
                                        }
                                    }
                                    Text(s.meta).font(.footnote).foregroundStyle(c.muted).lineLimit(1)
                                }
                                Spacer(minLength: 6)
                                if s.current {
                                    Image(systemName: "checkmark").font(.body.weight(.bold)).foregroundStyle(c.blue)
                                }
                            }
                            .padding(.horizontal, 18)
                            .frame(height: Self.rowHeight)
                            .background(s.current ? c.blueSoft : Color.clear)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .background(c.card)
        .tint(c.blue)
    }

    private func icon(_ status: String) -> some View {
        let (name, fg, bg): (String, Color, Color) = {
            switch status {
            case "Flying": return ("airplane", .white, c.blue)
            case "Signed": return ("checkmark.seal.fill", c.green, c.greenSoft)
            case "Closed": return ("lock.fill", c.muted, c.line)
            default: return ("airplane.departure", c.blue, c.blueSoft)
            }
        }()
        return Image(systemName: name).font(.system(size: 14, weight: .semibold))
            .foregroundStyle(fg).frame(width: 34, height: 34).background(bg, in: Circle())
    }
}

// MARK: - Mission details

struct MissionDetailsData: Decodable {
    let dark, closed: Bool
    let number, symbol, name, date, hobbs: String
    let sorties: Int
}

struct MissionDetailsView: View {
    let data: MissionDetailsData
    let finish: ([String: Any]) -> Void
    @State private var number: String
    @State private var symbol: String
    @State private var name: String
    @State private var date: Date?
    @State private var confirmDelete = false
    private var c: MissionsPalette { .of(data.dark) }

    // "24 NOV 26", as mission dates are written in the app and on the CAPF 104
    private static let format: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "dd MMM yy"
        return f
    }()

    init(data: MissionDetailsData, finish: @escaping ([String: Any]) -> Void) {
        self.data = data
        self.finish = finish
        _number = State(initialValue: data.number)
        _symbol = State(initialValue: data.symbol)
        _name = State(initialValue: data.name)
        _date = State(initialValue: Self.format.date(from: data.date.capitalized))
    }

    private var values: [String: String] {
        ["number": number.trimmingCharacters(in: .whitespaces).uppercased(),
         "symbol": symbol.trimmingCharacters(in: .whitespaces).uppercased(),
         "name": name.trimmingCharacters(in: .whitespaces),
         "date": date.map { Self.format.string(from: $0).uppercased() } ?? (data.date.isEmpty ? "" : data.date)]
    }
    private var valid: Bool { !number.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: data.closed ? "lock.fill" : "text.book.closed.fill")
                            .font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 52, height: 52)
                            .background(LinearGradient(colors: [c.navy, c.navy2], startPoint: .topLeading, endPoint: .bottomTrailing),
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(number.isEmpty ? "Mission" : number.uppercased())
                                    .font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(c.text)
                                Text(data.closed ? "Closed" : "Open").font(.caption.weight(.bold))
                                    .padding(.horizontal, 8).padding(.vertical, 2)
                                    .background(Capsule().fill(data.closed ? c.line : c.greenSoft))
                                    .foregroundStyle(data.closed ? c.muted : c.green)
                            }
                            Text("\(data.sorties) sortie\(data.sorties == 1 ? "" : "s")" + (data.hobbs.isEmpty ? "" : " · \(data.hobbs) Hobbs"))
                                .font(.subheadline).foregroundStyle(c.muted)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .listRowBackground(c.card)

                Section {
                    field("Mission No.", text: $number, placeholder: "27-T-3852", caps: .characters)
                    field("Mission Symbol", text: $symbol, placeholder: "A31", caps: .characters)
                    field("Mission Name", text: $name, placeholder: "As in WMIRS", caps: .words)
                    if let current = date {
                        HStack {
                            DatePicker("Mission Date", selection: Binding(get: { current }, set: { date = $0 }), displayedComponents: .date)
                                .foregroundStyle(c.text)
                            Button { date = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(c.muted) }
                                .buttonStyle(.plain).accessibilityLabel("Clear date")
                        }
                    } else {
                        HStack {
                            Text("Mission Date").foregroundStyle(c.text)
                            Spacer()
                            Button("Add date") { date = Date() }
                        }
                    }
                } header: { Text("From WMIRS") } footer: {
                    Text("Shared by every sortie of this mission.")
                }
                .listRowBackground(c.card)

                Section {
                    Button { finish(["act": "toggleClosed", "values": values]) } label: {
                        Label(data.closed ? "Reopen mission" : "Close mission", systemImage: data.closed ? "lock.open" : "lock")
                    }
                    .disabled(!valid)
                } footer: {
                    Text(data.closed ? "Reopen it to keep adding sorties."
                                     : "Close the mission once it is closed in WMIRS. Its sorties stay on this iPad.")
                }
                .listRowBackground(c.card)

                Section {
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Label("Delete mission", systemImage: "trash")
                    }
                }
                .listRowBackground(c.card)
            }
            .scrollContentBackground(.hidden)
            .background(c.bg)
            .navigationTitle("Mission details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(c.bg, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { finish([:]) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { finish(["act": "save", "values": values]) }
                        .fontWeight(.bold)
                        .disabled(!valid)
                }
            }
            .confirmationDialog("Delete mission \(data.number)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete mission and \(data.sorties) sortie\(data.sorties == 1 ? "" : "s")", role: .destructive) {
                    finish(["act": "delete"])
                }
            } message: {
                Text("Its sorties, with their checkpoints, notes, sketches and debriefs, are deleted from this iPad. This cannot be undone.")
            }
        }
        .tint(c.blue)
    }

    private func field(_ label: String, text: Binding<String>, placeholder: String, caps: TextInputAutocapitalization) -> some View {
        HStack {
            Text(label).foregroundStyle(c.text)
            Spacer(minLength: 16)
            TextField(placeholder, text: text)
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(caps)
                .autocorrectionDisabled()
                .foregroundStyle(c.blue)
        }
    }
}

// MARK: - Brief section form

struct BriefFormData: Decodable {
    struct Option: Decodable, Hashable { let key, label: String }
    struct Row: Decodable, Identifiable {
        let kind, path, label: String
        let placeholder, caps, keyboard, unit, value: String?
        let on: Bool?
        let options: [Option]?
        let values: [String: Bool]?
        let limit: Int?
        var id: String { kind + ":" + path }
    }
    struct Group: Decodable, Identifiable {
        let title, footer: String?
        let rows: [Row]
        var id: String { (title ?? "") + rows.map(\.path).joined(separator: ",") }
    }
    let dark: Bool
    let key, title, subtitle: String
    let prev, prevTitle, next, nextTitle: String?
    let groups: [Group]
}

final class BriefModel: ObservableObject {
    @Published var data: BriefFormData?
    @Published var text: [String: String] = [:]
    @Published var flags: [String: Bool] = [:]
    var send: ([String: Any]) -> Void = { _ in }

    func apply(_ new: BriefFormData) {
        var t: [String: String] = [:], f: [String: Bool] = [:]
        for g in new.groups {
            for r in g.rows {
                if let v = r.value { t[r.path] = v }
                if let on = r.on { f[r.path] = on }
                for (k, v) in r.values ?? [:] { f[r.path + "." + k] = v }
            }
        }
        text = t
        flags = f
        data = new
    }

    func textBinding(_ path: String) -> Binding<String> {
        Binding(get: { self.text[path] ?? "" }, set: { v in
            self.text[path] = v
            self.send(["act": "set", "path": path, "value": v])
        })
    }
    func flagBinding(_ path: String) -> Binding<Bool> {
        Binding(get: { self.flags[path] ?? false }, set: { v in
            self.flags[path] = v
            self.send(["act": "set", "path": path, "value": v])
        })
    }
    func choose(_ path: String, _ value: String) {
        let next = text[path] == value ? "" : value   // tapping the chosen one clears it
        text[path] = next
        send(["act": "set", "path": path, "value": next])
    }
}

/// Lays out views left to right, wrapping onto new lines (tick chips).
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let size = v.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { y += line + spacing; x = 0; line = 0 }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + line)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for v in subviews {
            let size = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { y += line + spacing; x = bounds.minX; line = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}

struct BriefFormView: View {
    @ObservedObject var model: BriefModel
    private var c: MissionsPalette { .of(model.data?.dark ?? false) }

    var body: some View {
        if let d = model.data {
            Form {
                ForEach(d.groups) { g in
                    Section {
                        ForEach(g.rows) { row($0) }
                    } header: {
                        if let t = g.title { Text(t) }
                    } footer: {
                        if let f = g.footer { Text(f) }
                    }
                    .listRowBackground(c.card)
                }
                Section {
                    HStack(spacing: 12) {
                        if let p = d.prev, let pt = d.prevTitle {
                            Button { model.send(["act": "goto", "key": p]) } label: {
                                Label(pt, systemImage: "chevron.left").lineLimit(1)
                            }
                            .buttonStyle(.bordered).buttonBorderShape(.capsule)
                        }
                        Spacer(minLength: 0)
                        if let n = d.next, let nt = d.nextTitle {
                            Button { model.send(["act": "goto", "key": n]) } label: {
                                HStack(spacing: 6) { Text("Next: " + nt).lineLimit(1); Image(systemName: "chevron.right") }
                            }
                            .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                        }
                    }
                    .font(.body.weight(.semibold))
                    .controlSize(.large)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(c.bg)
            .tint(c.blue)
            .id(d.key)   // a new section starts at the top
        }
    }

    @ViewBuilder private func row(_ r: BriefFormData.Row) -> some View {
        switch r.kind {
        case "textarea":
            VStack(alignment: .leading, spacing: 6) {
                Text(r.label).font(.subheadline.weight(.semibold)).foregroundStyle(c.muted)
                TextField(r.placeholder ?? "", text: model.textBinding(r.path), axis: .vertical)
                    .lineLimit(2...8)
                    .foregroundStyle(c.text)
                if let limit = r.limit {
                    let n = (model.text[r.path] ?? "").count
                    Text("\(n) / \(limit)").font(.caption2.monospacedDigit())
                        .foregroundStyle(n > limit ? .red : c.muted)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(.vertical, 4)
        case "choice":
            HStack {
                Text(r.label).foregroundStyle(c.text)
                Spacer()
                HStack(spacing: 6) {
                    ForEach(r.options ?? [], id: \.self) { o in
                        let on = model.text[r.path] == o.key
                        Button { model.choose(r.path, o.key) } label: {
                            Text(o.label).font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(Capsule().fill(on ? c.blue : c.blueSoft))
                                .foregroundStyle(on ? .white : c.blue)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        case "toggle":
            Toggle(r.label, isOn: model.flagBinding(r.path)).foregroundStyle(c.text)
        case "chips":
            VStack(alignment: .leading, spacing: 8) {
                if !r.label.isEmpty { Text(r.label).font(.subheadline.weight(.semibold)).foregroundStyle(c.muted) }
                FlowLayout(spacing: 8) {
                    ForEach(r.options ?? [], id: \.self) { o in
                        let binding = model.flagBinding(r.path + "." + o.key)
                        Button { binding.wrappedValue.toggle() } label: {
                            HStack(spacing: 5) {
                                if binding.wrappedValue { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
                                Text(o.label)
                            }
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Capsule().fill(binding.wrappedValue ? c.blue : c.blueSoft))
                            .foregroundStyle(binding.wrappedValue ? .white : c.blue)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.vertical, 4)
        default:
            HStack {
                Text(r.label).foregroundStyle(c.text)
                Spacer(minLength: 16)
                TextField(r.placeholder ?? "", text: model.textBinding(r.path))
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(r.caps == "characters" ? .characters : r.caps == "words" ? .words : .sentences)
                    .autocorrectionDisabled(r.caps == "characters")
                    .keyboardType(r.keyboard == "number" ? .numberPad : r.keyboard == "decimal" ? .decimalPad : .default)
                    .foregroundStyle(c.blue)
                    .monospacedDigit()
                if let unit = r.unit { Text(unit).foregroundStyle(c.muted) }
            }
        }
    }
}

final class BriefPanel {
    static let shared = BriefPanel()
    weak var plugin: MissionLogPlugin?
    let model = BriefModel()
    private var host: UIHostingController<BriefFormView>?

    init() {
        model.send = { [weak self] data in self?.plugin?.briefAction(data) }
    }

    func show(in web: UIView, parent: UIViewController?, frame: CGRect, data: BriefFormData) {
        model.apply(data)
        let hosting: UIHostingController<BriefFormView>
        if let existing = host {
            hosting = existing
        } else {
            hosting = UIHostingController(rootView: BriefFormView(model: model))
            hosting.view.backgroundColor = .clear
            parent?.addChild(hosting)
            web.addSubview(hosting.view)
            hosting.didMove(toParent: parent)
            host = hosting
        }
        if hosting.view.superview !== web { web.addSubview(hosting.view) }
        hosting.overrideUserInterfaceStyle = data.dark ? .dark : .light
        hosting.view.frame = frame
        hosting.view.isHidden = false
    }

    func setFrame(_ frame: CGRect) { host?.view.frame = frame }
    func setVisible(_ visible: Bool) { host?.view.isHidden = !visible }

    func hide() {
        guard let hosting = host else { return }
        hosting.willMove(toParent: nil)
        hosting.view.removeFromSuperview()
        hosting.removeFromParent()
        host = nil
    }
}

final class MissionsPanel {
    static let shared = MissionsPanel()
    weak var plugin: MissionLogPlugin?
    let model = MissionsModel()
    private var host: UIHostingController<MissionsScreen>?

    init() {
        model.send = { [weak self] act, id in self?.plugin?.missionsAction(act, id: id) }
    }

    func show(in web: UIView, parent: UIViewController?, frame: CGRect, data: MissionsData) {
        model.apply(data)
        let hosting: UIHostingController<MissionsScreen>
        if let existing = host {
            hosting = existing
        } else {
            hosting = UIHostingController(rootView: MissionsScreen(model: model))
            hosting.view.backgroundColor = .clear
            parent?.addChild(hosting)
            web.addSubview(hosting.view)
            hosting.didMove(toParent: parent)
            host = hosting
        }
        if hosting.view.superview !== web { web.addSubview(hosting.view) }
        hosting.overrideUserInterfaceStyle = data.dark ? .dark : .light
        hosting.view.frame = frame
        hosting.view.isHidden = false
    }

    func setFrame(_ frame: CGRect) { host?.view.frame = frame }
    func setVisible(_ visible: Bool) { host?.view.isHidden = !visible }

    func hide() {
        guard let hosting = host else { return }
        hosting.willMove(toParent: nil)
        hosting.view.removeFromSuperview()
        hosting.removeFromParent()
        host = nil
    }
}

// MARK: - Native data store

extension Notification.Name {
    /// Posted on the main queue after the store has written a new document.
    static let missionStoreChanged = Notification.Name("MissionStoreChanged")
}

/// The missions and sorties, kept as one JSON document in Application
/// Support: written atomically on a serial queue, protected while the iPad is
/// locked, included in iPad backups, with a snapshot per day for the last
/// seven days. The page is its only writer for now; native screens read it.
final class MissionStore {
    static let shared = MissionStore()
    private let queue = DispatchQueue(label: "io.missionlog.store")
    private let fm = FileManager.default
    private var lastSnapshotDay = ""

    private var folder: URL {
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("MissionLog", isDirectory: true)
    }
    private var file: URL { folder.appendingPathComponent("state.json") }
    private var snapshots: URL { folder.appendingPathComponent("snapshots", isDirectory: true) }

    private func ensureFolders() throws {
        try fm.createDirectory(at: snapshots, withIntermediateDirectories: true)
    }

    func load() throws -> String? {
        try queue.sync {
            guard fm.fileExists(atPath: file.path) else { return nil }
            let data = try Data(contentsOf: file)
            return String(data: data, encoding: .utf8)
        }
    }

    /// The document as Foundation objects, for native screens.
    func document() -> [String: Any]? {
        guard let text = try? load(), let data = text.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    func save(_ json: String, done: @escaping (Error?) -> Void) {
        queue.async {
            do {
                try self.ensureFolders()
                let data = Data(json.utf8)
                try data.write(to: self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                self.snapshotIfNewDay(data)
                DispatchQueue.main.async { NotificationCenter.default.post(name: .missionStoreChanged, object: nil) }
                done(nil)
            } catch {
                done(error)
            }
        }
    }

    // One copy per day, the last seven kept: a way back if a day's work goes wrong.
    private func snapshotIfNewDay(_ data: Data) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        let day = f.string(from: Date())
        guard day != lastSnapshotDay else { return }
        let target = snapshots.appendingPathComponent("state-\(day).json")
        if !fm.fileExists(atPath: target.path) {
            try? data.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        lastSnapshotDay = day
        let old = ((try? fm.contentsOfDirectory(atPath: snapshots.path)) ?? [])
            .filter { $0.hasPrefix("state-") }.sorted()
        for name in old.dropLast(7) { try? fm.removeItem(at: snapshots.appendingPathComponent(name)) }
    }

    func info() -> [String: Any] {
        queue.sync {
            let size = (try? fm.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
            let days = ((try? fm.contentsOfDirectory(atPath: snapshots.path)) ?? []).filter { $0.hasPrefix("state-") }.count
            return ["path": file.path, "bytes": size, "snapshots": days]
        }
    }
}

/// The app's web view controller, with Mission Log's own plugin registered.
class MainViewController: CAPBridgeViewController {
    override open func capacitorDidLoad() {
        bridge?.registerPluginInstance(MissionLogPlugin())
    }
}
