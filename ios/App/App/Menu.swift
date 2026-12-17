import UIKit
import SwiftUI

/* The menu behind ☰ (export, share, offline maps, settings, help, terms),
   and what it opens. */

enum MenuSheet {
    static func present() {
        guard let top = Present.top else { return }
        let host = UIHostingController(rootView: MenuView())
        host.modalPresentationStyle = .formSheet
        host.preferredContentSize = CGSize(width: 560, height: 760)
        top.present(host, animated: true)
    }
}

struct MenuView: View {
    @ObservedObject var app = AppState.shared
    @Environment(\.dismiss) private var dismiss
    enum Page: String, Hashable { case settings, help, terms, maps, crew }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row("Print / Save PDF", "Two-page mission log, ready for signature", "printer") { then { Actions.print() } }
                    row("CAPF 104 (PDF)", "The sortie on the CAP's own Mission Flight Plan/Briefing form", "doc.richtext") { then { Actions.capf104() } }
                    row("Send sortie to crew", "This sortie only, by AirDrop, Messages or Mail", "paperplane") { then { Backup.sendSortie() } }
                    row("Sortie log CSV", "Time, Hobbs, position and remarks", "tablecells") { then { Exports.csv() } }
                }
                Section {
                    row("Export backup", "All logs as a .json file", "square.and.arrow.up") { then { Backup.export() } }
                    row("Import backup", "Merge a .json backup into this iPad", "square.and.arrow.down") { then { Backup.pickAndImport() } }
                }
                Section {
                    NavigationLink(value: Page.crew) { label("Crew sync", "Share this sortie live with your crew's iPads nearby", "person.2.wave.2") }
                    NavigationLink(value: Page.maps) { label("Offline maps", "Save the charts around this sortie's area to use with no signal", "map") }
                    NavigationLink(value: Page.settings) { label("Settings", "Theme, GPS, screen awake", "gearshape") }
                    NavigationLink(value: Page.help) { label("Help", "In the air, after the sortie, privacy", "questionmark.circle") }
                    NavigationLink(value: Page.terms) { label("Disclaimer & terms", "Not for navigation, no warranty", "doc.text") }
                    Link(destination: URL(string: "https://forms.gle/EBEkXN8LNWNPL8VG7")!) {
                        label("Send feedback", "Report an issue, comment or idea (opens a form, needs a connection)", "envelope")
                    }
                } footer: {
                    let entries = app.logs.reduce(0) { $0 + $1.entries.count }
                    Text("Mission Log v\(AppInfo.version) · \(entries) entries across \(app.logs.count) log\(app.logs.count == 1 ? "" : "s"). Data never leaves this iPad unless you export it.")
                }
            }
            .navigationTitle("Menu")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .navigationDestination(for: Page.self) { p in
                switch p {
                case .settings: SettingsView()
                case .help: HelpView()
                case .terms: TermsView(gate: false)
                case .maps: OfflineMapsView()
                case .crew: CrewPanel()
                }
            }
        }
    }

    /// Closes the menu, then acts (the share sheet needs the screen).
    private func then(_ run: @escaping () -> Void) {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: run)
    }

    private func row(_ title: String, _ sub: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { label(title, sub, icon) }.foregroundStyle(.primary)
    }

    private func label(_ title: String, _ sub: String, _ icon: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title3).foregroundStyle(.blue).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(sub).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Settings

struct SettingsView: View {
    @ObservedObject var app = AppState.shared
    @State private var confirmErase = false
    @State private var eraseText = ""

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: Binding(get: { app.themeChoice },
                                                        set: { app.setSetting("theme", $0) })) {
                    Text("Auto").tag("auto"); Text("Light").tag("light"); Text("Dark").tag("dark")
                }
                .pickerStyle(.segmented)
            } footer: { Text("Auto follows the iPad.") }
            Section {
                Stepper("OPS interval: \(Int(Util.num(app.setting("opsInterval")) ?? 30)) min",
                        value: Binding(get: { Int(Util.num(app.setting("opsInterval")) ?? 30) }, set: { app.setSetting("opsInterval", min(180, max(5, $0))) }),
                        in: 5...180, step: 5)
                toggle("Keep screen awake", "While the app is open", "keepAwake", false)
                toggle("Live GPS", "Shows GPS status in the header and starts entries at the current position", "gpsLive", true)
                toggle("Record flight track", "From Engine Start to Shut Down, also in the background", "recordTrack", true)
                toggle("Hobbs keypad", "Ask for Hobbs after each checkpoint", "hobbsPrompt", true)
            }
            Section {
                Button { Backup.export() } label: { Label("Export backup", systemImage: "square.and.arrow.up") }
            } footer: {
                if let at = app.lastBackupAt, at > 0 {
                    Text("Last backup: \(Date(timeIntervalSince1970: at / 1000).formatted(date: .abbreviated, time: .shortened))")
                } else {
                    Text("No backup exported yet. Logs are stored on this iPad only; deleting the app deletes them.")
                }
            }
            Section {
                Button(role: .destructive) { eraseText = ""; confirmErase = true } label: { Label("Erase all logs on this iPad", systemImage: "trash") }
            } footer: { Text("Erase is permanent. Export a backup first if you need one.") }
        }
        .navigationTitle("Settings")
        .alert("Erase every log on this iPad?", isPresented: $confirmErase) {
            TextField("Type ERASE", text: $eraseText)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
            Button("Export backup first") { Backup.export() }
            Button("Erase all logs", role: .destructive) {
                app.eraseAll()
                Toaster.shared.show("All logs erased")
            }
            .disabled(eraseText != "ERASE")
            Button("Cancel", role: .cancel) { eraseText = "" }
        } message: {
            Text("This cannot be undone. Type ERASE to confirm, or export a backup first.")
        }
    }

    private func toggle(_ title: String, _ sub: String, _ key: String, _ standard: Bool) -> some View {
        Toggle(isOn: Binding(get: { (app.setting(key) as? Bool) ?? standard }, set: { on in
            app.setSetting(key, on)
            if key == "gpsLive" { on ? LocationService.shared.start() : LocationService.shared.stop() }
            Services.syncAll()
        })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(sub).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Help

struct HelpView: View {
    var body: some View {
        List {
            Section("In the air") {
                item("Checkpoint buttons", "Tap the next flight action, or a Flight or Search checkpoint. Flight phases follow the furthest one reached; search events can repeat. Long-press a checkpoint to edit the latest, log another, or mark it Not used. The time and position source are shown, and a keypad asks for Hobbs, starting from the last reading. Engine Start and Shut Down also set the times on Debrief.")
                item("OPS rhythm", "Tap OPS check for a normal check, or the flag button for an issue. Fuel and altimeter carry forward; Fly warns you when the next one is due.")
                item("Positions", "Stored as degrees and decimal minutes (N 35° 30.00′). Type them that way, as decimal degrees (35.5) or as degrees, minutes and seconds (35 30 00); the line under each field shows the other forms.")
                item("GPS positions", "The header shows the GPS status and accuracy. Checkpoints, new entries and observations start at the current position; with no fix they start at the last one logged.")
                item("Observation photos", "Use the camera or the photo library. Up to six per observation; photos appear in the PDF.")
                item("Sketch pad", "Draw with a finger or Apple Pencil. Pick a background (grid, plain, or the sectional, topographic or terrain map around the search area), and add pages.")
                item("Offline maps", "Before you leave, open Menu › Offline maps and tap Save. The charts around the search area, entry and exit points and ForeFlight route are kept on the iPad, so Fly and the sketch pad show them with no signal.")
            }
            Section {
                Text("GPS accuracy depends on the iPad model. Cellular iPads have a real GPS receiver; Wi-Fi-only models use Wi-Fi positioning and may be much less accurate away from coverage.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Crew sync") {
                item("Share a sortie", "Open the sortie, then Menu › Crew sync › Share. Crew nearby open Crew sync on their iPads and tap Join; you accept each one. Everyone's checkpoints, observations, notes, brief and sketches then appear on every iPad as they are made.")
                item("No internet needed", "The iPads link directly over Bluetooth and Wi-Fi, up to about 10 m apart (more on Wi-Fi). In airplane mode, turn Bluetooth or Wi-Fi back on.")
                item("Out of range", "Each iPad keeps working on its own. When you are back together, what each missed is caught up. If two people change the same field, the later change is kept; entries added on different iPads are all kept.")
                item("Only this sortie", "Your other missions and sorties stay on your iPad. Each iPad keeps its own GPS track. Stop sharing at any time; the sortie stays on every iPad.")
            }
            Section("After the sortie") {
                Text("Tap Print / Save PDF, then choose Save to Files or Print in the share sheet. That gives you a PDF of the log with notes, sketches, observations and signature. Export backup writes a .json copy of everything.")
            }
            Section("Privacy") {
                Text("There is no account and no server. Logs live in the app's storage on this iPad. Nothing is uploaded. Deleting the app, or “Erase all logs”, removes them permanently — keep backups.")
            }
            Section { Text("Mission Log v\(AppInfo.version)").frame(maxWidth: .infinity).foregroundStyle(.secondary) }
        }
        .navigationTitle("Help")
    }

    private func item(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.body.weight(.semibold))
            Text(text).font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Disclaimer and terms (accepted once, again when they change)

enum Terms {
    /// Raise when the text changes in substance: everyone is asked again.
    static let version = 1
    static var needed: Bool { Int(Util.num(AppState.shared.setting("termsAccepted")) ?? 0) != version }

    static func gateIfNeeded() {
        guard needed, !WebMigration.isRunning, let top = Present.top else { return }   // after the old logs come over
        let host = UIHostingController(rootView: NavigationStack { TermsView(gate: true) })
        host.modalPresentationStyle = .formSheet
        host.isModalInPresentation = true
        top.present(host, animated: true)
    }
}

struct TermsView: View {
    @ObservedObject var app = AppState.shared
    @Environment(\.dismiss) private var dismiss
    let gate: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Disclaimer").font(.title3.weight(.bold))
                para("Not an official Civil Air Patrol product.", "Mission Log is a personal tool made by a CAP member. It is not affiliated with, endorsed by, or supported by Civil Air Patrol, Inc. or the United States Air Force.")
                para("Not for navigation.", "This app is not a certified electronic flight bag and must not be used as a source of navigation, position, time, fuel or aircraft performance information. GPS positions, times, totals and imported search-area coordinates may be wrong, out of date or missing. Check everything against the aircraft's instruments and official sources.")
                para("Fly the aircraft first.", "Using this app must never distract from crew duties or from the safe conduct of the flight. The pilot in command and the crew remain solely responsible for the safety of the flight and for every decision made during it.")
                para("Not a replacement for required records.", "The log and the PDF it produces do not replace any form, system or report that Civil Air Patrol or your wing requires. You are responsible for checking that what you submit is complete and correct.")
                Text("Terms of use").font(.title3.weight(.bold)).padding(.top, 8)
                para("1. No warranty.", "The app is provided “as is” and “as available”, without warranty of any kind, express or implied, including fitness for a particular purpose, accuracy and uninterrupted or error-free operation.")
                para("2. Limitation of liability.", "To the fullest extent the law allows, the developer is not liable for any loss, damage, injury or claim arising from the use of, or the inability to use, this app, including lost or incorrect data and decisions made in reliance on it. You use it at your own risk.")
                para("3. Your data.", "Everything you enter is stored only on this device. Nothing is sent to a server. Data can be lost if the app is removed or the device fails. Keeping backups is your responsibility.")
                para("4. Mission information.", "You are responsible for handling mission information, photos and exported files in line with Civil Air Patrol regulations and any restrictions on the mission.")
                para("5. Third parties.", "Civil Air Patrol names and emblems are the property of Civil Air Patrol, Inc. ForeFlight is a trademark of its owner. The ForeFlight import feature is not affiliated with or endorsed by ForeFlight.")
                para("6. Changes.", "These terms may change as the app changes. When they do, you will be asked to accept them again before continuing.")
                Text("If you do not accept these terms, do not use the app.")
                if !gate, let at = Util.num(app.setting("termsAcceptedAt")), at > 0 {
                    Text("Accepted on this iPad on \(Date(timeIntervalSince1970: at / 1000).formatted(date: .abbreviated, time: .omitted)).").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(20)
        }
        .navigationTitle("Disclaimer & terms")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if gate {
                Button {
                    app.setSetting("termsAccepted", Terms.version)
                    app.setSetting("termsAcceptedAt", Util.now())
                    dismiss()
                } label: { Text("I have read and accept").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6) }
                .glassButton(prominent: true).padding()
                .background(.regularMaterial)
            }
        }
    }

    private func para(_ bold: String, _ text: String) -> some View {
        (Text(bold).bold() + Text(" " + text)).font(.subheadline)
    }
}

// MARK: - Offline maps

/// The area a sortie's maps cover: the search area, the entry and exit points
/// and the ForeFlight route, 10 nm around each; with none, 25 nm around the iPad.
struct MapArea {
    var boxes: [(n: Double, s: Double, e: Double, w: Double)] = []
    var points: [(Double, Double)] = []
    var route: [(Double, Double)] = []
    var margin = 10.0
    var label = ""

    static func of(_ log: Sortie) -> MapArea? {
        var a = MapArea()
        let corners = ["nw", "ne", "sw", "se"].compactMap { k -> (Double, Double)? in
            guard let la = Coord.parse(log.s("sar.corners.\(k).lat"), isLat: true), let lo = Coord.parse(log.s("sar.corners.\(k).lon"), isLat: false) else { return nil }
            return (la, lo)
        }
        if corners.count >= 2 {
            a.boxes.append((corners.map(\.0).max()!, corners.map(\.0).min()!, corners.map(\.1).max()!, corners.map(\.1).min()!))
        }
        for p in ["entry", "exit"] {
            if let la = Coord.parse(log.s(p + ".lat"), isLat: true), let lo = Coord.parse(log.s(p + ".lon"), isLat: false) { a.points.append((la, lo)) }
        }
        if let fpl = log.json["fpl"] as? JSON, let pts = fpl["points"] as? [[Any]] {
            a.route = pts.compactMap { p in p.count >= 2 ? Util.num(p[0]).flatMap { la in Util.num(p[1]).map { (la, $0) } } : nil }
        }
        var parts: [String] = []
        if !a.boxes.isEmpty { parts.append("the search area") }
        if !a.points.isEmpty { parts.append(a.points.count > 1 ? "the entry and exit points" : "the entry or exit point") }
        if !a.route.isEmpty { parts.append("the ForeFlight route") }
        if !parts.isEmpty {
            a.label = ListFormatter.localizedString(byJoining: parts) + ", plus 10 nm around"
            return a
        }
        if let f = LocationService.shared.last {
            a.points = [(f.lat, f.lon)]; a.margin = 25; a.label = "25 nm around your position"
            return a
        }
        return nil
    }

    /// The tiles at zoom z covering the area.
    func tiles(_ z: Int) -> [(Int, Int)] {
        let n = Double(1 << z)
        var seen = Set<Int>()
        var out: [(Int, Int)] = []
        let tileOf = { (lat: Double, lon: Double) in (Mercator.x(lon, z), Mercator.y(max(-85, min(85, lat)), z)) }
        let marginTiles = { (lat: Double) in margin * 1852 / cos(lat * .pi / 180) / (2 * .pi * 6378137 / n) }
        func addRect(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) {
            for x in max(0, Int(x0.rounded(.down)))...min(Int(n) - 1, Int(x1.rounded(.down))) {
                for y in max(0, Int(y0.rounded(.down)))...min(Int(n) - 1, Int(y1.rounded(.down))) {
                    if seen.insert(x * 1_000_000 + y).inserted { out.append((x, y)) }
                }
            }
        }
        func around(_ lat: Double, _ lon: Double) {
            let (x, y) = tileOf(lat, lon), m = marginTiles(lat)
            addRect(x - m, y - m, x + m, y + m)
        }
        for b in boxes {
            let (x0, y0) = tileOf(b.n, b.w), (x1, y1) = tileOf(b.s, b.e), m = marginTiles(max(abs(b.n), abs(b.s)))
            addRect(x0 - m, y0 - m, x1 + m, y1 + m)
        }
        for p in points { around(p.0, p.1) }
        for (i, p) in route.enumerated() {
            around(p.0, p.1)
            guard i + 1 < route.count else { continue }
            let q = route[i + 1]
            let (ax, ay) = tileOf(p.0, p.1), (bx, by) = tileOf(q.0, q.1)
            let len = hypot(bx - ax, by - ay), step = max(0.25, marginTiles(p.0) / 4)
            let count = min(5000, Int((len / step).rounded(.up)))
            if count > 1 { for s in 1..<count { let f = Double(s) / Double(count); around(p.0 + (q.0 - p.0) * f, p.1 + (q.1 - p.1) * f) } }
        }
        return out
    }
}

/// What each sortie saved, kept beside the tiles.
final class OfflineMaps: ObservableObject {
    static let shared = OfflineMaps()
    struct Saved: Codable { var tiles: Int; var bytes: Int; var savedAt: Double }
    @Published var index: [String: [String: Saved]] = [:]
    @Published var job: (layer: ChartLayer, done: Int, total: Int)?
    private var stop = false
    private var file: URL { TileStore.shared.savedRoot.appendingPathComponent("index.json") }

    init() {
        if let d = try? Data(contentsOf: file), let i = try? JSONDecoder().decode([String: [String: Saved]].self, from: d) { index = i }
    }
    private func write() {
        try? FileManager.default.createDirectory(at: TileStore.shared.savedRoot, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(index) { try? d.write(to: file, options: .atomic) }
    }

    func save(_ log: Sortie, _ layer: ChartLayer) {
        guard job == nil, let area = MapArea.of(log) else { Toaster.shared.show("Fill in the search area, an entry point or a route first"); return }
        var tiles: [(Int, Int, Int)] = []
        for z in layer.saveZooms { for (x, y) in area.tiles(z) { tiles.append((z, x, y)) } }
        stop = false
        job = (layer, 0, tiles.count)
        if layer != .sectional { Aviation.save(area) }   // the airspace, airports and navaids drawn over it
        let id = log.id
        DispatchQueue.global(qos: .userInitiated).async {
            var bytes = 0, missing = 0
            let group = DispatchGroup()
            let gate = DispatchSemaphore(value: 6)
            let lock = NSLock()
            for (z, x, y) in tiles {
                if self.stop { break }
                gate.wait()
                group.enter()
                let finish = { (data: Data?) in
                    lock.lock(); if let data { bytes += data.count } else { missing += 1 }; lock.unlock()
                    DispatchQueue.main.async { if let j = self.job { self.job = (j.layer, j.done + 1, j.total) } }
                    gate.signal(); group.leave()
                }
                if let d = try? Data(contentsOf: TileStore.shared.savedFile(layer, z, x, y)) { finish(d); continue }
                TileStore.shared.fetch(layer, z, x, y, save: true, finish)
            }
            group.wait()
            DispatchQueue.main.async {
                self.job = nil
                var mine = self.index[id] ?? [:]
                mine[layer.rawValue] = Saved(tiles: tiles.count - missing, bytes: bytes, savedAt: Util.now())
                self.index[id] = mine
                self.write()
                Toaster.shared.show(self.stop ? "Stopped · what was saved is kept" : "\(layer.label) saved for offline use" + (missing > 0 ? " · \(missing) tiles missing" : ""))
            }
        }
    }

    func cancel() { stop = true }

    func delete(_ log: Sortie, _ layer: ChartLayer) {
        // tiles are shared between sorties: the files go only when no other sortie saved this chart
        index[log.id]?[layer.rawValue] = nil
        if !index.values.contains(where: { $0[layer.rawValue] != nil }) {
            try? FileManager.default.removeItem(at: TileStore.shared.savedRoot.appendingPathComponent(layer.rawValue))
        }
        write()
    }
}

struct OfflineMapsView: View {
    @ObservedObject var app = AppState.shared
    @ObservedObject var maps = OfflineMaps.shared

    var body: some View {
        Form {
            if let log = app.activeSortie {
                Section {
                    ForEach(ChartLayer.allCases) { layer in
                        let saved = maps.index[log.id]?[layer.rawValue]
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(layer.label).font(.body.weight(.semibold))
                                Text(saved.map { "Saved · \($0.tiles) tiles · \(ByteCountFormatter.string(fromByteCount: Int64($0.bytes), countStyle: .file)) · \(Date(timeIntervalSince1970: $0.savedAt / 1000).formatted(date: .abbreviated, time: .omitted))" } ?? "Not saved")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let job = maps.job, job.layer == layer {
                                ProgressView(value: Double(job.done), total: Double(max(job.total, 1))).frame(width: 90)
                                Button("Stop") { maps.cancel() }.glassButton()
                            } else {
                                if saved != nil { Button("Delete", role: .destructive) { maps.delete(log, layer) }.glassButton() }
                                Button("Save") { maps.save(log, layer) }.glassButton(prominent: true).disabled(maps.job != nil)
                            }
                        }
                    }
                } header: { Text(app.label(log) + " · " + AppState.title(app.mission(log.missionId))) } footer: {
                    Text("Save the maps for this sortie before you leave, so Fly and the sketch pad show them with no signal" +
                         (MapArea.of(log).map { ": " + $0.label + "." } ?? ". Fill in the search area, the entry or exit point, or share the flight plan from ForeFlight to choose what to save.") +
                         " Saved maps stay on this iPad and are not in backups. Not for navigation.")
                }
            } else {
                Text("Open a sortie first · its search area decides the maps").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Offline maps")
    }
}
