import UIKit
import SwiftUI

/* Files in and out: backups, a sortie sent to the crew, the CSV and GPX,
   ForeFlight flight plans, and files handed over by other apps. */

enum Share {
    /// A file to the share sheet (AirDrop, Mail, Messages, Save to Files, Print).
    static func file(_ name: String, _ data: Data, completion: ((Bool) -> Void)? = nil) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try? data.write(to: url, options: .atomic)
        guard let top = Present.top else { return }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, completed, _, _ in completion?(completed) }
        sheet.popoverPresentationController?.sourceView = top.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.maxX - 80, y: 60, width: 1, height: 1)
        top.present(sheet, animated: true)
    }

    static func slug(_ v: String) -> String {
        let s = v.lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return s.isEmpty ? "mission" : String(s.prefix(42))
    }

    /// mission-log_27-t-3852_sa0009_20261125.pdf
    static func name(_ ext: String, log: Sortie? = AppState.shared.activeSortie) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd"
        let mission = log.flatMap { AppState.shared.mission($0.missionId) }
        return "mission-log_" + slug(Util.str(mission?["number"])) + "_s" + slug(log?.s("sortie") ?? "") + "_" + f.string(from: Date()) + "." + ext
    }
}

enum TextDecode {
    /// Whatever a file uses: UTF-8 or UTF-16 with or without a byte order mark, else Windows-1252.
    static func string(_ d: Data) -> String {
        let b = [UInt8](d.prefix(4))
        if b.starts(with: [0xFF, 0xFE]) { return String(data: d.dropFirst(2), encoding: .utf16LittleEndian) ?? "" }
        if b.starts(with: [0xFE, 0xFF]) { return String(data: d.dropFirst(2), encoding: .utf16BigEndian) ?? "" }
        if b.starts(with: [0xEF, 0xBB, 0xBF]) { return String(data: d.dropFirst(3), encoding: .utf8) ?? "" }
        if b.count > 3, b[0] != 0, b[1] == 0, b[3] == 0 { return String(data: d, encoding: .utf16LittleEndian) ?? "" }
        if b.count > 3, b[0] == 0, b[2] == 0, b[1] != 0 { return String(data: d, encoding: .utf16BigEndian) ?? "" }
        return String(data: d, encoding: .utf8) ?? String(data: d, encoding: .windowsCP1252) ?? ""
    }
}

// MARK: - Bringing older records up to date

enum Normalize {
    /// Fills what a record is missing from a blank one, keeping every value it has.
    static func merge(_ blank: Any, _ raw: Any?) -> Any {
        guard let raw, !(raw is NSNull) else { return blank }
        if let b = blank as? JSON, let r = raw as? JSON {
            var out = b
            for (k, v) in r { out[k] = b[k].map { merge($0, v) } ?? v }
            return out
        }
        if blank is [Any] { return raw is [Any] ? raw : blank }
        if blank is Bool { return raw is Bool ? raw : blank }
        if blank is String { return raw is String ? raw : String(describing: raw) }
        return raw
    }

    static func log(_ raw: JSON) -> JSON {
        var log = merge(Blank.log(missionId: Util.str(raw["missionId"])), raw) as! JSON
        // before 1.11.0, one named seat per role
        if !(raw["crew"] is [Any]) {
            let old = (raw["crew"] as? JSON) ?? [:]
            var list: [JSON] = []
            for (role, key) in [("MP", "pilot"), ("MO", "observer"), ("MS", "scanner"), ("AP", "ap")] {
                let name = Util.str(old[key])
                if !name.isEmpty || role == "MP" || role == "MO" { var m = Blank.crewMember(role); m["name"] = name; list.append(m) }
            }
            log["crew"] = list
        } else {
            log["crew"] = (raw["crew"] as! [Any]).compactMap { $0 as? JSON }.map { m -> JSON in
                var x = merge(Blank.crewMember(), m) as! JSON
                if !Lists.crewRoles.contains(where: { $0.0 == Util.str(x["role"]) }) { x["role"] = "MS" }
                return x
            }
        }
        if (log["sketches"] as? [Any])?.isEmpty ?? true { log["sketches"] = [Blank.sketchPage()] }
        else { log["sketches"] = (log["sketches"] as! [Any]).compactMap { $0 as? JSON }.map { merge(Blank.sketchPage(), $0) } }
        return log
    }

    /// Backups from before 1.22.0 carry the mission on each sortie: missions are made from them.
    static func split(_ logs: [JSON]) -> (missions: [JSON], logs: [JSON]) {
        var missions: [JSON] = []
        var byNumber: [String: String] = [:]
        var out: [JSON] = []
        for var l in logs {
            let number = Util.trimmed(l["mission"]).uppercased()
            if !number.isEmpty, let id = byNumber[number] {
                l["missionId"] = id
            } else {
                var m = Blank.mission()
                m["number"] = number
                m["name"] = Util.str(l["missionName"])
                missions.append(m)
                if !number.isEmpty { byNumber[number] = Util.str(m["id"]) }
                l["missionId"] = m["id"]
            }
            out.append(l)
        }
        return (missions, out)
    }
}

// MARK: - Backups and sending a sortie

enum Backup {
    static func payload(kind: String? = nil, missions: [JSON], logs: [JSON], settings: JSON? = nil, from: String? = nil) -> Data {
        var p: JSON = ["app": "Mission Log", "version": AppInfo.version, "exportedAt": ISO8601DateFormatter().string(from: Date()),
                       "missions": missions, "logs": logs]
        if let kind { p["kind"] = kind }
        if let settings { p["settings"] = settings }
        if let from { p["from"] = from }
        return (try? JSONSerialization.data(withJSONObject: p, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }

    static func export() {
        let app = AppState.shared
        let name = app.activeSortie == nil ? "mission-log_backup_" + Share.name("json").suffix(13) : Share.name("json")
        Share.file(String(name), payload(missions: app.missions, logs: app.logs.map(\.json), settings: app.settings)) { completed in
            if completed { app.markBackupExported() }
        }
        Toaster.shared.show("Backup ready")
    }

    /// This sortie only, for a crew member's iPad.
    static func sendSortie() {
        let app = AppState.shared
        guard let log = app.activeSortie else { Toaster.shared.show("Open a sortie first"); return }
        let from = log.s("signoff.name").isEmpty ? (log.crewInOrder.first { Util.str($0["role"]) == "MO" }.map { Util.trimmed($0["name"]) } ?? "") : log.s("signoff.name")
        Share.file(Share.name("sortie.json"), payload(kind: "sortie", missions: [app.mission(log.missionId) ?? [:]], logs: [log.json], from: from))
        Toaster.shared.show("Sortie ready to send · choose AirDrop in the share sheet")
    }

    static func pickAndImport() {
        guard let top = Present.top else { return }
        let picker = FilePicker { result in
            guard let b64 = result["data"] as? String, let data = Data(base64Encoded: b64) else { return }
            importData(data)
        }
        Backup.picker = picker
        picker.present(from: top)
    }
    static var picker: FilePicker?

    static func importData(_ data: Data) {
        do { try importText(TextDecode.string(data)) }
        catch { Toaster.shared.show("Could not import that file · " + error.localizedDescription) }
    }

    /// Merges a backup or a shared sortie: each mission joins the same one here
    /// (by id, then number) or is added; sorties already here are replaced.
    static func importText(_ text: String) throws {
        guard let parsed = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? JSON else {
            throw NSError(domain: "Import", code: 1, userInfo: [NSLocalizedDescriptionKey: "Not a Mission Log file"])
        }
        var incoming: [JSON] = (parsed["logs"] as? [Any])?.compactMap { $0 as? JSON } ?? []
        if incoming.isEmpty, parsed["entries"] is [Any] { incoming = [parsed] }
        guard !incoming.isEmpty else { throw NSError(domain: "Import", code: 2, userInfo: [NSLocalizedDescriptionKey: "No logs found in that file"]) }
        let shared = Util.str(parsed["kind"]) == "sortie"
        let app = AppState.shared
        let replacing = incoming.filter { raw in app.logs.contains { $0.id == Util.str(raw["id"]) } }.count
        let apply = { merge(parsed: parsed, incoming: incoming, shared: shared) }
        guard replacing > 0 else { apply(); return }
        let message = replacing == 1 && shared
            ? "This sortie is already on this iPad. Replace it with the copy in the file? Changes made here since it was shared will be lost."
            : "\(replacing) of these sorties are already on this iPad and will be replaced by the copies in the file. Continue?"
        let alert = UIAlertController(title: "Replace sorties?", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Replace", style: .destructive) { _ in apply() })
        Present.top?.present(alert, animated: true)
    }

    private static func merge(parsed: JSON, incoming: [JSON], shared: Bool) {
        let app = AppState.shared
        let fromFile: (missions: [JSON], logs: [JSON]) = parsed["missions"] is [Any]
            ? ((parsed["missions"] as! [Any]).compactMap { $0 as? JSON }.map { Normalize.merge(Blank.mission(), $0) as! JSON }, incoming)
            : Normalize.split(incoming)
        var missions = app.missions
        var map: [String: String] = [:]
        for m in fromFile.missions {
            let id = Util.str(m["id"]), key = Util.trimmed(m["number"]).uppercased()
            if let i = missions.firstIndex(where: { Util.str($0["id"]) == id || (!key.isEmpty && Util.trimmed($0["number"]).uppercased() == key) }) {
                map[id] = Util.str(missions[i]["id"])
                if !shared && Util.str(missions[i]["id"]) == id { missions[i] = m }   // a backup restores the mission's details
            } else {
                missions.append(m)
                map[id] = id
            }
        }
        var logs = app.logs.map(\.json)
        var added = 0
        var lastId = ""
        for raw in fromFile.logs {
            var log = Normalize.log(raw)
            log["missionId"] = map[Util.str(log["missionId"])] ?? log["missionId"]
            if !missions.contains(where: { Util.str($0["id"]) == Util.str(log["missionId"]) }) {
                var m = Blank.mission()
                if !Util.str(log["missionId"]).isEmpty { m["id"] = log["missionId"] } else { log["missionId"] = m["id"] }
                missions.append(m)
            }
            if shared && !logs.contains(where: { Util.str($0["id"]) == Util.str(log["id"]) }) {
                // a crew member's sortie: theirs to read, yours to sign
                log["receivedFrom"] = Util.str(parsed["from"]).isEmpty ? "a crew member" : Util.str(parsed["from"])
                let mine = logs.first { Util.str($0["missionId"]) == Util.str(log["missionId"]) }.map { Sortie(json: $0) }
                log["signoff"] = ["name": mine?.s("signoff.name") ?? "", "capid": mine?.s("signoff.capid") ?? "", "dateTime": "", "signature": ""]
            }
            lastId = Util.str(log["id"])
            if let i = logs.firstIndex(where: { Util.str($0["id"]) == lastId }) { logs[i] = log } else { logs.append(log); added += 1 }
        }
        app.replace(missions: missions, logs: logs, settings: parsed["settings"] as? JSON, select: shared ? lastId : nil)
        Toaster.shared.show("Imported \(fromFile.logs.count) sortie\(fromFile.logs.count == 1 ? "" : "s")" + (added > 0 ? " (\(added) new)" : ""))
    }
}

enum AppInfo {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
}

extension AppState {
    /// After an import: the new lists, settings merged (terms stay accepted), a sortie opened.
    func replace(missions: [JSON], logs: [JSON], settings incoming: JSON?, select: String?) {
        var d = doc
        d["missions"] = missions
        d["logs"] = logs
        if let incoming {
            var s = settings
            let terms = (s["termsAccepted"], s["termsAcceptedAt"])
            for (k, v) in incoming { s[k] = v }
            s["termsAccepted"] = terms.0; s["termsAcceptedAt"] = terms.1
            d["settings"] = s
        }
        replaceDoc(d)
        if let select, !select.isEmpty { selectSortie(select) }
    }

    /// Erases every log (the terms stay accepted).
    func eraseAll() {
        var d = Blank.state()
        var s = d["settings"] as! JSON
        s["termsAccepted"] = setting("termsAccepted") ?? 0
        s["termsAcceptedAt"] = setting("termsAcceptedAt") ?? 0
        s["lastBackupAt"] = setting("lastBackupAt") ?? 0
        d["settings"] = s
        replaceDoc(d)
    }
}

// MARK: - CSV and GPX

enum Exports {
    static func csv() {
        guard let log = AppState.shared.activeSortie else { Toaster.shared.show("Open a sortie first"); return }
        let cell = { (v: String) -> String in v.range(of: "[\",\n\r]", options: .regularExpression) == nil ? v : "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var rows = [["Mission", "Sortie", "Tail No.", "Call Sign", "Time (Z)", "Hobbs", "Latitude (DD)", "Longitude (DD)", "Event", "Remarks", "GPS accuracy (m)"]]
        let mission = AppState.title(AppState.shared.mission(log.missionId))
        for e in log.entries {
            let lat = Coord.parse(Util.str(e["lat"]), isLat: true), lon = Coord.parse(Util.str(e["lon"]), isLat: false)
            rows.append([mission, log.s("sortie"), log.s("aircraft"), log.s("callsign"),
                         Util.str(e["time"]).isEmpty ? "" : Util.str(e["time"]) + "Z", Util.str(e["hobbs"]),
                         lat.map { String(format: "%.6f", $0) } ?? "", lon.map { String(format: "%.6f", $0) } ?? "",
                         Util.str(e["event"]), Util.str(e["note"]), e["gpsAccuracy"].map { Util.str($0) } ?? ""])
        }
        let text = "\u{FEFF}" + rows.map { $0.map(cell).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
        Share.file(Share.name("csv"), Data(text.utf8))
        Toaster.shared.show("CSV ready")
    }

    static func gpx(_ log: Sortie? = nil) {
        guard let log = log ?? AppState.shared.activeSortie else { Toaster.shared.show("Open a sortie first"); return }
        guard !log.track.isEmpty else { Toaster.shared.show("This sortie has no flight track to save"); return }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let pts = log.track.filter { $0.count >= 3 }.map { p -> String in
            "      <trkpt lat=\"\(String(format: "%.6f", p[1]))\" lon=\"\(String(format: "%.6f", p[2]))\">"
                + (p.count > 3 && p[3] > -9000 ? "<ele>\(String(format: "%.1f", p[3]))</ele>" : "")
                + "<time>\(iso.string(from: Date(timeIntervalSince1970: p[0] / 1000)))</time></trkpt>"
        }.joined(separator: "\n")
        let name = AppState.title(AppState.shared.mission(log.missionId)) + " sortie " + log.s("sortie")
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="Mission Log" xmlns="http://www.topografix.com/GPX/1/1">
          <trk>
            <name>\(name.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;"))</name>
            <trkseg>
        \(pts)
            </trkseg>
          </trk>
        </gpx>

        """
        Share.file(Share.name("gpx", log: log), Data(xml.utf8))
        Toaster.shared.show("GPX ready · choose Save to Files")
    }
}

// MARK: - ForeFlight flight plans

struct FplPlan {
    struct Point: Identifiable { let id = UUID(); let ident, type: String; let lat, lon: Double; var on: Bool }
    var name: String
    var points: [Point]
    var rule: String

    /// The waypoints of a Garmin flight plan (what ForeFlight shares), the
    /// search-pattern ones picked: SAR-01…, else coordinate waypoints, else
    /// everything that is not an airport.
    static func parse(_ text: String, name: String) -> FplPlan? {
        final class P: NSObject, XMLParserDelegate {
            var pts: [(String, String, Double, Double)] = []
            var cur: [String: String]?
            var key = ""
            var buf = ""
            func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName q: String?, attributes a: [String: String] = [:]) {
                let local = e.split(separator: ":").last.map(String.init) ?? e
                if local == "waypoint" { cur = [:] }
                key = local; buf = ""
            }
            func parser(_ p: XMLParser, foundCharacters s: String) { buf += s }
            func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName q: String?) {
                let local = e.split(separator: ":").last.map(String.init) ?? e
                if local == "waypoint", let c = cur {
                    if let la = Double(c["lat"] ?? ""), let lo = Double(c["lon"] ?? ""), abs(la) <= 90, abs(lo) <= 180 {
                        pts.append((c["identifier"] ?? "", (c["type"] ?? "").uppercased(), la, lo))
                    }
                    cur = nil
                } else if cur != nil { cur?[local] = buf.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
        }
        let parser = XMLParser(data: Data(text.utf8))
        let d = P()
        parser.delegate = d
        guard parser.parse(), !d.pts.isEmpty else { return nil }
        let isSar = { (p: (String, String, Double, Double)) in p.0.range(of: "^SAR[-_ ]?\\d+", options: [.regularExpression, .caseInsensitive]) != nil }
        let isUser = { (p: (String, String, Double, Double)) in p.1.contains("USER") }
        var pick: ((String, String, Double, Double)) -> Bool = isSar
        var rule = "search-pattern waypoints (SAR-01, SAR-02, …)"
        if d.pts.filter(isSar).count < 2 {
            pick = isUser; rule = "coordinate waypoints"
            if d.pts.filter(isUser).count < 2 { pick = { $0.1 != "AIRPORT" }; rule = "all waypoints except airports" }
        }
        return FplPlan(name: name, points: d.pts.map { Point(ident: $0.0, type: $0.1, lat: $0.2, lon: $0.3, on: pick($0)) }, rule: rule)
    }

    /// The box around the selected waypoints.
    var corners: [String: (Double, Double)]? {
        let used = points.filter(\.on)
        guard used.count >= 2 else { return nil }
        let n = used.map(\.lat).max()!, s = used.map(\.lat).min()!, e = used.map(\.lon).max()!, w = used.map(\.lon).min()!
        guard n != s, e != w else { return nil }
        return ["nw": (n, w), "ne": (n, e), "sw": (s, w), "se": (s, e)]
    }
}

enum Fpl {
    static func pickAndImport() {
        guard let top = Present.top else { return }
        let picker = FilePicker { result in
            guard let b64 = result["data"] as? String, let data = Data(base64Encoded: b64) else { return }
            open(TextDecode.string(data), name: Util.str(result["name"]))
        }
        Backup.picker = picker
        picker.present(from: top)
    }

    static func open(_ text: String, name: String) {
        guard AppState.shared.activeSortie != nil else { Toaster.shared.show("Add the mission and a sortie first, then open the flight plan again"); return }
        guard let plan = FplPlan.parse(text, name: name) else { Toaster.shared.show("That file is not a ForeFlight FPL flight plan"); return }
        let host = UIHostingController(rootView: FplImportView(plan: plan))
        host.modalPresentationStyle = .formSheet
        Present.top?.present(host, animated: true)
    }
}

struct FplImportView: View {
    @State var plan: FplPlan
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let c = plan.corners {
                        ForEach([("nw", "Northwest"), ("ne", "Northeast"), ("sw", "Southwest"), ("se", "Southeast")], id: \.0) { k, label in
                            HStack {
                                Text(label)
                                Spacer()
                                Text(Coord.format(c[k]!.0, isLat: true) + " · " + Coord.format(c[k]!.1, isLat: false)).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        Text("Select at least two waypoints that are not in line.").foregroundStyle(.secondary)
                    }
                } header: { Text("Corners") } footer: {
                    Text("The box around the \(plan.points.filter(\.on).count) selected waypoints. These are the pattern's turn points, so the box is the area flown.")
                }
                Section {
                    ForEach($plan.points) { $p in
                        Toggle(isOn: $p.on) {
                            HStack {
                                Text(p.ident.isEmpty ? "Waypoint" : p.ident).monospacedDigit()
                                Spacer()
                                Text(Coord.format(p.lat, isLat: true) + " · " + Coord.format(p.lon, isLat: false)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: { Text("Waypoints in the plan") } footer: { Text("Selected: \(plan.rule). Tap a waypoint to include or leave it out.") }
            }
            .navigationTitle("Search area from ForeFlight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Fill corners") { apply() }.disabled(plan.corners == nil).fontWeight(.bold) }
            }
        }
    }

    private func apply() {
        guard let c = plan.corners, let log = AppState.shared.activeSortie else { return }
        AppState.shared.updateLog(log.id) { j in
            var d = SortieDoc(root: j)
            for (k, v) in c { d.set("sar.corners.\(k)", ["lat": Coord.format(v.0, isLat: true), "lon": Coord.format(v.1, isLat: false)]) }
            // the whole plan, in order, to draw on the chart with the track
            d.set("fpl", ["name": plan.name, "points": plan.points.map { [$0.lat, $0.lon, $0.ident] as [Any] }])
            j = d.root
        }
        dismiss()
        Toaster.shared.show("Search area corners filled from ForeFlight")
    }
}

// MARK: - Files handed over by other apps (ForeFlight's Send To, AirDrop)

enum Incoming {
    static func open(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { Toaster.shared.show("Could not open that file"); return }
        let text = TextDecode.string(data)
        let name = url.lastPathComponent
        if name.lowercased().hasSuffix(".fpl") || text.prefix(600).range(of: "<flight-plan", options: .caseInsensitive) != nil {
            Fpl.open(text, name: name)
        } else {
            do { try Backup.importText(text) } catch { Toaster.shared.show("Could not open that file") }
        }
    }
}
