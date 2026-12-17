import UIKit
import SwiftUI

/* The app's native shell: the navy header (logo, mission and sortie, save
   state, print and menu), the screen for the tab, and the tab bar. Screens
   read and write AppState directly. */

// MARK: - Presenting UIKit screens from SwiftUI

enum Present {
    static var top: UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var vc = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let next = vc?.presentedViewController { vc = next }
        return vc
    }

    static func form(_ spec: NativeForm.Spec, size: CGSize = CGSize(width: 560, height: 440), done: @escaping ([String: String]?) -> Void) {
        let nav = UINavigationController(rootViewController: NativeForm(spec: spec, done: done))
        nav.modalPresentationStyle = .formSheet
        nav.preferredContentSize = size
        top?.present(nav, animated: true)
    }
}

// MARK: - Theme

extension AppState {
    /// Dark is the app's default. "Auto" is only ever the explicit choice to
    /// follow the iPad's appearance.
    var themeChoice: String {
        let theme = Util.str(setting("theme"))
        return theme.isEmpty ? "dark" : theme
    }

    var dark: Bool {
        if themeChoice == "dark" { return true }
        if themeChoice == "light" { return false }
        return UITraitCollection.current.userInterfaceStyle == .dark
    }
}

// MARK: - Root

struct RootView: View {
    @ObservedObject var app = AppState.shared
    @ObservedObject var gps = LocationService.shared
    @ObservedObject var crew = CrewSync.shared
    @State private var showCrew = false
    @Namespace private var tabSpace
    @Environment(\.colorScheme) private var scheme
    @State private var tab: AppTab = .missions
    @State private var showSorties = false
    @State private var showSaveTrouble = false
    @StateObject private var missionsModel = MissionsModel()
    @StateObject private var brief = BriefModel()
    @StateObject private var debrief = BriefModel()
    @StateObject private var toast = Toaster.shared

    private var isDark: Bool {
        let theme = app.themeChoice
        return theme == "dark" || (theme == "auto" && scheme == .dark)
    }
    private var themeScheme: ColorScheme? {
        switch app.themeChoice {
        case "dark": return .dark
        case "light": return .light
        default: return nil
        }
    }
    private var c: MissionsPalette { .of(isDark) }

    var body: some View {
        VStack(spacing: 0) {
            header.zIndex(1)   // its fade lies over the page
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // the tab bar floats over the page, which runs on beneath it
                .environment(\.tabBarInset, 74)
                .overlay(alignment: .bottom) { tabBar }
        }
        .background(c.bg.ignoresSafeArea())
        .overlay(alignment: .bottom) { toast.view.padding(.bottom, 86) }
        .preferredColorScheme(themeScheme)
        .onAppear(perform: wire)
        .confirmationDialog("Couldn’t save the latest changes", isPresented: $showSaveTrouble, titleVisibility: .visible) {
            Button("Retry save") { app.retrySave() }
            Button("Export backup") { Backup.export() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Mission Log could not write to its local store. Retry, or export a backup before leaving this screen.")
        }
        .onChange(of: app.activeId) { _ in if app.activeSortie == nil && tab != .missions { tab = .missions } }
        // the crew's edits show at once on the screens that hold a copy of the sortie
        .onReceive(NotificationCenter.default.publisher(for: .crewSyncApplied)) { _ in
            if tab == .brief { loadBrief() }
            if tab == .debrief { loadDebrief() }
        }
    }

    // MARK: header

    private let chrome = MissionsPalette.hex(0x1c2632)

    private var header: some View {
        GeometryReader { geo in
            headerRow(compact: geo.size.width < 980)
        }
        .frame(height: 68)
    }

    private func headerRow(compact: Bool) -> some View {
        let mission = app.activeMission
        let log = app.activeSortie
        return HStack(spacing: compact ? 8 : 12) {
            Button { tab = .missions } label: {
                Image("Logo").resizable().scaledToFit().frame(height: compact ? 36 : 42)
            }
            .accessibilityLabel("All missions")
            Rectangle().fill(.white.opacity(0.18)).frame(width: 1, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                // the mission and the sortie are one control: the current mission's sorties.
                // Missions are changed on the Missions tab, never here.
                if let log, let mission {
                    Button { showSorties = true } label: {
                        HStack(spacing: 10) {
                            Text(AppState.title(mission)).font(.headline.weight(.bold)).foregroundStyle(.white)
                                .lineLimit(1).truncationMode(.tail)
                            HStack(spacing: 4) {
                                Text(app.label(log)).font(.headline).lineLimit(1).fixedSize()
                                Image(systemName: "chevron.down").font(.caption.weight(.bold))
                            }
                            .foregroundStyle(.white.opacity(0.9))
                        }
                        .frame(maxWidth: compact ? 250 : 430, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Switch sortie: " + AppState.title(mission) + ", " + app.label(log))
                    .popover(isPresented: $showSorties, arrowEdge: .top) { sortiePicker }
                } else if let mission {
                    Text(AppState.title(mission)).font(.headline.weight(.bold)).foregroundStyle(.white)
                        .lineLimit(1).truncationMode(.tail)
                } else {
                    Button { Forms.addMission() } label: {
                        Label(app.missions.isEmpty ? "Start Here" : "Add a mission", systemImage: "plus.circle.fill")
                            .font(.headline).foregroundStyle(.white)
                    }
                }
                if let log, !compact {
                    let rest = ([log.s("callsign")] + log.crewInOrder.map { Util.trimmed($0["name"]) }).filter { !$0.isEmpty }
                    if !rest.isEmpty {
                        Text(rest.joined(separator: "  ·  ")).font(.caption).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 8)
            if crew.role != .off { crewChip }
            if let log, !log.entries.isEmpty { gpsChip(log, compact: compact) }
            saveIndicator(log)
            HStack(spacing: 4) {
                headerShare
                headerButton("gearshape", "Settings and more") { Actions.menu() }
            }
        }
        .padding(.horizontal, compact ? 12 : 18)
        .padding(.vertical, compact ? 8 : 10)
        // decoration only: the texture is taller than the bar, and a clipped view still takes taps
        .background(headerBackground.allowsHitTesting(false).ignoresSafeArea(edges: .top))
        // no hard line under the bar: it fades into the page
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [chrome, chrome.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: 18).opacity(0.75).offset(y: 18).allowsHitTesting(false)
        }
    }

    /// Saving is quiet while it works and impossible to miss when it fails.
    private func saveIndicator(_ log: Sortie?) -> some View {
        let showText = app.saveTrouble || log == nil || log!.entries.isEmpty
        return Button {
            if app.saveTrouble { showSaveTrouble = true }
        } label: {
            HStack(spacing: 6) {
                if app.saveTrouble {
                    Image(systemName: "exclamationmark.triangle.fill").font(.caption)
                } else {
                    Circle().fill(Color.green).frame(width: 7, height: 7)
                }
                if showText {
                    Text(app.saveTrouble ? "Not saved" : app.saveSummary)
                        .font(.caption2)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(app.saveTrouble ? Color.orange : .white.opacity(0.6))
        }
        .buttonStyle(.plain)
        .disabled(!app.saveTrouble)
        .accessibilityLabel(app.saveTrouble ? "Save failed. Retry or export a backup." : "Save status: " + app.saveSummary)
    }

    /// The two exports the header offers, on every page. The Close page no longer
    /// repeats them: this is the one place they live.
    private var headerShare: some View {
        Menu {
            Button { Actions.print() } label: { Label("Share signed log (PDF)", systemImage: "square.and.arrow.up") }
            Button { Actions.capf104() } label: { Label("CAPF 104 (PDF)", systemImage: "doc.richtext") }
        } label: {
            headerIcon("square.and.arrow.up")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Share")
    }

    private func headerButton(_ icon: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { headerIcon(icon) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }

    private func headerIcon(_ icon: String) -> some View {
        // plain white on the navy bar: glass reads as a grey blob there.
        // Both glyphs are drawn at one height: the share's up-arrow stretches its
        // symbol taller than the gear, which left the two sitting at different
        // visual heights across the header's middle.
        Image(systemName: icon)
            .resizable()
            .fontWeight(.semibold)
            .scaledToFit()
            .frame(height: 19)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .foregroundStyle(.white)
    }

    /// Navy with a faint chart texture (contours, a river, a graticule) that thins out towards the bottom edge.
    private var headerBackground: some View {
        ZStack(alignment: .topLeading) {
            chrome
            GeometryReader { _ in   // takes the header's size; the texture is cut to it
                Image("HeaderMap").resizable(resizingMode: .tile).frame(height: 160)
            }
            LinearGradient(stops: [.init(color: chrome.opacity(0), location: 0.35), .init(color: chrome, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    /// While the sortie is shared: how many crew are linked, amber when someone is out of range.
    private var crewChip: some View {
        Button { showCrew = true } label: {
            HStack(spacing: 5) {
                Image(systemName: "person.2.fill").font(.caption.weight(.bold))
                Text("\(crew.connected.count)").font(.caption.weight(.bold).monospacedDigit())
            }
            .foregroundStyle(crew.lost.isEmpty ? Color.white : Color.orange)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Capsule().fill(.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Crew sync: \(crew.connected.count) linked")
        .popover(isPresented: $showCrew, arrowEdge: .top) { NavigationStack { CrewPanel() }.frame(width: 380, height: 460) }
    }

    /// Position, CAP grid and fix quality, once the sortie has its first checkpoint; REC while recording.
    private func gpsChip(_ log: Sortie, compact: Bool) -> some View {
        let st = gps.status
        let level: Color = st.level == "ok" ? .green : st.level == "warn" ? .orange : st.level == "bad" ? .red : .gray
        let fix = gps.fresh
        return HStack(spacing: 8) {
            // On a narrow bar the coordinates move to Fly; the grid and status stay.
            if !compact, let f = fix {
                VStack(alignment: .leading, spacing: 0) {
                    Text(Coord.format(f.lat, isLat: true)).font(.caption.monospacedDigit().weight(.semibold)).lineLimit(1).fixedSize()
                    Text(Coord.format(f.lon, isLat: false)).font(.caption.monospacedDigit().weight(.semibold)).lineLimit(1).fixedSize()
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                if let f = fix, !CapGrid.name(f.lat, f.lon).isEmpty {
                    Text(CapGrid.name(f.lat, f.lon)).font(.caption2).opacity(0.75).lineLimit(1).fixedSize()
                }
                HStack(spacing: 4) { Circle().fill(level).frame(width: 7, height: 7); Text(st.text).font(.caption.weight(.semibold)).lineLimit(1).fixedSize() }
            }
            if TrackRecorder.shared.activeSortieId == log.id {
                Text("REC").font(.caption2.weight(.heavy)).lineLimit(1).fixedSize().padding(.horizontal, 5).padding(.vertical, 1).background(Capsule().fill(Color.red))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Capsule().fill(.white.opacity(0.08)))   // flat on the navy bar, no glass
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("GPS " + st.text + (fix.map { ", " + CapGrid.name($0.lat, $0.lon) + ", plus or minus \(Int($0.accuracy.rounded())) metres" } ?? "")
            + (TrackRecorder.shared.activeSortieId == log.id ? ", recording track" : ""))
    }

    private var sortiePicker: some View {
        let log = app.activeSortie
        let list = log.map { app.sorties(of: $0.missionId) } ?? []
        let data = SortiePickerData(dark: isDark, title: "Sorties",
            subtitle: AppState.title(app.activeMission) + " · \(list.count) sortie" + (list.count == 1 ? "" : "s"),
            sorties: list.enumerated().map { i, s in
                .init(id: s.id, label: s.label(index: i), meta: Meta.line(s), status: s.status, current: s.id == log?.id)
            })
        return SortiePickerView(data: data) { id in
            showSorties = false
            app.selectSortie(id)
        }
        .frame(width: 400, height: SortiePickerView.headerHeight + CGFloat(min(list.count, 7)) * SortiePickerView.rowHeight + 8)
    }

    // MARK: content

    @ViewBuilder private var content: some View {
        switch tab {
        case .missions:
            MissionsScreen(model: missionsModel)
                .onAppear { missionsModel.apply(Adapters.missions(app, dark: isDark)) }
                .onReceive(app.$doc) { _ in missionsModel.apply(Adapters.missions(app, dark: isDark)) }
        case .brief:
            BriefScreen(model: brief)
                .onAppear(perform: loadBrief)
                .onChange(of: app.activeId) { _ in loadBrief() }
        case .debrief:
            BriefScreen(model: debrief)
                .onAppear(perform: loadDebrief)
                .onChange(of: app.activeId) { _ in loadDebrief() }
        case .close:
            CloseScreen(dark: isDark, open: { tab = $0 })
        case .notes:
            NotesScreen(dark: isDark)
        case .fly:
            FlyScreen(dark: isDark)
        case .sketch:
            SketchScreen(dark: isDark)
        }
    }

    private func loadDebrief() {
        guard let log = app.activeSortie else { return }
        debrief.readOnly = log.closed
        debrief.apply(doc: log.json, dark: isDark, current: debrief.current, hasPlan: false)
    }

    private func loadBrief() {
        guard let log = app.activeSortie else { return }
        brief.readOnly = log.closed
        brief.apply(doc: log.json, dark: isDark, current: brief.current, hasPlan: !(log.json["fpl"] is NSNull) && log.json["fpl"] != nil)
    }

    // MARK: tab bar

    private var tabBar: some View {
        let locked = app.activeSortie == nil
        return HStack(spacing: 0) {
            ForEach(AppTab.allCases) { t in
                let disabled = locked && t != .missions
                Button { tab = t } label: {
                    VStack(spacing: 2) {
                        Image(systemName: t.icon).font(.system(size: 19, weight: .medium)).frame(height: 24)
                        Text(t.title).font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(tab == t ? c.blue : c.text.opacity(disabled ? 0.3 : 0.75))
                    .frame(maxWidth: .infinity).padding(.vertical, 7)
                    .background {
                        if tab == t { Capsule().fill(Color.primary.opacity(0.09)).matchedGeometryEffect(id: "tab", in: tabSpace) }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(disabled)
                .accessibilityLabel(t.title)
                .accessibilityAddTraits(tab == t ? .isSelected : [])
                if t == .missions || t == .close {
                    Rectangle().fill(.primary.opacity(0.12)).frame(width: 1, height: 28).padding(.horizontal, 2)
                }
            }
        }
        .padding(5)
        // the sketch paper is light even in dark mode: without a tint the glass turns white
        // and the bar loses the header's navy. Light mode already reads dark text on light glass.
        .glass(in: Capsule(), tint: isDark ? chrome.opacity(0.85) : nil)
        .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
        .frame(maxWidth: 760)
        .padding(.horizontal, 24)
        .padding(.bottom, 6)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: tab)
    }

    // MARK: wiring the reused screens to the data

    private func wire() {
        if (app.setting("gpsLive") as? Bool) ?? true { LocationService.shared.start() }
        Services.syncAll()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { Terms.gateIfNeeded() }
        #if DEBUG
        // "-tab debrief" opens a tab at launch (for checking screens on the simulator)
        if let start = UserDefaults.standard.string(forKey: "tab"), let t = AppTab(rawValue: start) { tab = t }
        // "-simulate YES" opens the active sortie's practice replay
        if UserDefaults.standard.bool(forKey: "simulate"), let log = app.activeSortie, !log.track.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { SimulationLauncher.present(log, practice: true) }
        }
        #endif
        missionsModel.send = { act, id in Actions.missions(act, id, open: { tab = $0 }) }
        app.openSortieInTab = { id in
            guard let log = app.logs.first(where: { $0.id == id }) else { return }
            app.selectSortie(id)
            tab = app.stage(log).tab
        }
        brief.send = { data in
            guard let log = app.activeSortie else { return }
            switch Util.str(data["act"]) {
            case "set": app.setLog(log.id, Util.str(data["path"]), data["value"] ?? "")
            case "action": Actions.brief(Util.str(data["name"]), log: log)
            default: break
            }
        }
        debrief.title = "Debrief"
        debrief.current = "times"
        debrief.catalog = DebriefCatalog.sections
        debrief.donePath = "debrief.done"
        debrief.send = { data in
            guard let log = app.activeSortie else { return }
            switch Util.str(data["act"]) {
            case "set":
                app.setLogField(log.id, Util.str(data["path"]), data["value"] ?? "")
                loadDebrief()   // the totals follow the times and meters
            case "action":
                let name = Util.str(data["name"])
                if name == "track-map" { tab = .fly } else { Actions.brief(name, log: log) }
            default: break
            }
        }
    }
}

// MARK: - From the data to the reused screens

enum Meta {
    /// One line about a sortie: type, aircraft, times, entries logged, crew.
    static func line(_ s: Sortie) -> String {
        let tail = s.s("aircraft").isEmpty ? "no tail" : s.s("aircraft")
        let aircraft = tail + (s.s("callsign").isEmpty ? "" : " · " + s.s("callsign"))
        let times = s.time("engineStart").isEmpty ? "not flown yet"
            : Zulu.fmt(s.time("engineStart")) + (s.time("shutDown").isEmpty ? " →" : "–" + Zulu.fmt(s.time("shutDown")))
        let crew = s.crewInOrder.map { Util.trimmed($0["name"]) }.filter { !$0.isEmpty }.joined(separator: ", ")
        return [s.s("sortieType"), aircraft, times, "\(s.entries.count + s.observations.count) logged", crew]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

enum Adapters {
    static func missions(_ app: AppState, dark: Bool) -> MissionsData {
        MissionsData(dark: dark, missions: app.missionsInOrder.map { m in
            let id = Util.str(m["id"])
            let list = app.sorties(of: id)
            let hobbs = list.reduce(0.0) { $0 + ($1.totals.hobbs ?? 0) }
            let indexed = Array(list.enumerated())
            let ordered = indexed.filter { !$0.element.closed } + indexed.filter { $0.element.closed }
            return MissionsData.Mission(
                id: id, number: AppState.title(m), name: Util.trimmed(m["name"]), symbol: Util.trimmed(m["symbol"]),
                date: Util.trimmed(m["date"]), hobbs: hobbs > 0 ? Util.decimal(hobbs) : "",
                closed: (m["closed"] as? Bool) ?? false, current: id == app.activeMissionId,
                sorties: ordered.map { i, s in
                    let times = s.time("engineStart").isEmpty ? "" : Zulu.fmt(s.time("engineStart"))
                        + (s.time("shutDown").isEmpty ? " →" : " – " + Zulu.fmt(s.time("shutDown")))
                    return MissionsData.Sortie(
                        id: s.id, label: s.label(index: i), type: s.s("sortieType"),
                        aircraft: [s.s("aircraft"), s.s("callsign")].filter { !$0.isEmpty }.joined(separator: " · "),
                        times: times, crew: s.crewInOrder.map { Util.trimmed($0["name"]) }.filter { !$0.isEmpty }.joined(separator: ", "),
                        status: s.status, next: app.stage(s).label, logged: s.entries.count + s.observations.count,
                        current: s.id == app.activeId && id == app.activeMissionId, hasTrack: !s.track.isEmpty)
                })
        })
    }
}

// MARK: - Messages

/// A short message at the bottom of the screen, with an optional button (Undo).
final class Toaster: ObservableObject {
    static let shared = Toaster()
    @Published var text: String?
    @Published var actionLabel: String?
    private var action: (() -> Void)?
    private var work: DispatchWorkItem?

    func show(_ text: String, action label: String? = nil, _ run: (() -> Void)? = nil) {
        work?.cancel()
        withAnimation(.spring(response: 0.3)) { self.text = text; actionLabel = label }
        action = run
        let w = DispatchWorkItem { [weak self] in withAnimation { self?.text = nil }; self?.action = nil }
        work = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (label == nil ? 2.6 : 6), execute: w)
    }

    @ViewBuilder var view: some View {
        if let text {
            HStack(spacing: 14) {
                Text(text).font(.subheadline.weight(.semibold))
                if let label = actionLabel {
                    Button(label) { self.action?(); self.action = nil; withAnimation { self.text = nil } }.font(.subheadline.weight(.bold))
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 11)
            .glass(in: Capsule())
            .shadow(color: .black.opacity(0.14), radius: 12, y: 5)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

// MARK: - Forms

enum Forms {
    static var dark: Bool { AppState.shared.dark }

    static func addMission() {
        Present.form(.init(title: "Add mission", subtitle: "From WMIRS", icon: "text.book.closed", saveLabel: "Add",
            note: "Only the mission number is required. The rest can be added later.", dark: dark, fields: [
                .init(key: "number", label: "Mission No.", placeholder: "27-T-3852", value: "", kind: "text", capitalize: "characters", required: true, half: true, options: []),
                .init(key: "symbol", label: "Mission Symbol", placeholder: "A31", value: "", kind: "text", capitalize: "characters", required: false, half: true, options: []),
                .init(key: "name", label: "Mission Name", placeholder: "As in WMIRS", value: "", kind: "text", capitalize: "words", required: false, half: false, options: []),
                .init(key: "date", label: "Mission Date", placeholder: "", value: Zulu.missionDate(), kind: "date", capitalize: "characters", required: false, half: false, options: [])
            ])) { values in
            guard let v = values, let m = AppState.shared.addMission(number: v["number"] ?? "", symbol: v["symbol"] ?? "",
                                                                 name: v["name"] ?? "", date: v["date"] ?? "") else { return }
            let id = Util.str(m["id"])
            Toaster.shared.show("Mission \(AppState.title(m)) added", action: "Add sortie") { Forms.addSortie(id) }
        }
    }

    /// Add a sortie to a mission (the current one unless named); it becomes current.
    static func addSortie(_ missionId: String? = nil) {
        let app = AppState.shared
        guard let mission = app.mission(missionId ?? app.activeMissionId) else { addMission(); return }
        if (mission["closed"] as? Bool) == true { Toaster.shared.show("Mission closed · reopen it to add a sortie"); return }
        let id = Util.str(mission["id"])
        let list = app.sorties(of: id)
        let prev = list.last
        let from = prev.map { $0.label(index: list.count - 1) } ?? ""
        let sub = AppState.title(mission) + (Util.trimmed(mission["symbol"]).isEmpty ? "" : " / " + Util.trimmed(mission["symbol"]))
        let f = { (key: String, label: String, ph: String, value: String) in
            NativeForm.Field(key: key, label: label, placeholder: ph, value: value, kind: "text", capitalize: "characters", required: key == "number", half: true, options: [])
        }
        Present.form(.init(title: "Add sortie", subtitle: sub, icon: "list.bullet.clipboard", saveLabel: "Add",
            note: "As in WMIRS. " + (prev == nil ? "Crew, frequencies and the search area are set up on Brief." : "Crew, frequencies, nav aids and the search area are copied from \(from)."),
            dark: dark, fields: [
                f("number", "Sortie No.", "A0001", Numbering.nextSortie(list)),
                .init(key: "type", label: "Sortie Type", placeholder: "Select", value: prev?.s("sortieType") ?? "", kind: "select", capitalize: "", required: false, half: true, options: BriefCatalog.sortieTypes),
                f("tail", "Tail No.", "N123CP", prev?.s("aircraft") ?? ""),
                f("callsign", "Call Sign", "CAP1234", prev?.s("callsign") ?? ""),
                f("dep", "Dep. Airport", "KBED", prev?.s("destAirport") ?? ""),
                f("dest", "Dest. Airport", "KBED", prev?.s("destAirport") ?? "")
            ])) { values in
            guard let v = values, let log = app.createSortie(missionId: id, values: v) else { return }
            Toaster.shared.show(app.label(log) + " added" + (prev == nil ? " · set up its crew and search area" : " · crew and search area copied"),
                                 action: "Open Brief") { app.openSortieInTab?(log.id) }
        }
    }

    static func missionDetails(_ missionId: String?) {
        let app = AppState.shared
        guard let m = app.mission(missionId ?? app.activeMissionId) else { addMission(); return }
        let id = Util.str(m["id"])
        let list = app.sorties(of: id)
        let hobbs = list.reduce(0.0) { $0 + ($1.totals.hobbs ?? 0) }
        let data = MissionDetailsData(dark: dark, closed: (m["closed"] as? Bool) ?? false, number: Util.str(m["number"]),
            symbol: Util.str(m["symbol"]), name: Util.str(m["name"]), date: Util.str(m["date"]),
            hobbs: hobbs > 0 ? Util.decimal(hobbs) : "", sorties: list.count)
        guard let top = Present.top else { return }
        let host = UIHostingController(rootView: MissionDetailsView(data: data) { result in
            top.dismiss(animated: true)
            let act = Util.str(result["act"])
            if act == "delete" {
                let title = AppState.title(app.mission(id))
                if let deleted = app.deleteMission(id) {
                    Toaster.shared.show("Mission \(title) deleted", action: "Undo") { app.restore(deleted) }
                }
                return
            }
            guard !act.isEmpty, let v = result["values"] as? [String: String] else { return }
            app.updateMission(id) { m in
                let n = (v["number"] ?? "").trimmingCharacters(in: .whitespaces).uppercased()
                if !n.isEmpty { m["number"] = n }
                m["symbol"] = (v["symbol"] ?? "").uppercased()
                m["name"] = v["name"] ?? ""
                m["date"] = (v["date"] ?? "").uppercased()
            }
            if act == "toggleClosed" {
                let closed = !((app.mission(id)?["closed"] as? Bool) ?? false)
                app.setMissionClosed(id, closed)
                if closed {
                    Toaster.shared.show("Mission \(AppState.title(app.mission(id))) closed · moved to Closed", action: "Export backup") { Backup.export() }
                } else {
                    Toaster.shared.show("Mission \(AppState.title(app.mission(id))) reopened")
                }
            } else {
                Toaster.shared.show("Mission \(AppState.title(app.mission(id))) saved")
            }
        })
        host.modalPresentationStyle = .formSheet
        host.preferredContentSize = CGSize(width: 560, height: 720)
        top.present(host, animated: true)
    }
}

// MARK: - Actions

enum Actions {
    static func missions(_ act: String, _ id: String, open: (AppTab) -> Void) {
        let app = AppState.shared
        switch act {
        case "openSortie":
            guard let log = app.logs.first(where: { $0.id == id }) else { return }
            app.selectSortie(id)
            open(app.stage(log).tab)
        case "selectSortie": app.selectSortie(id)
        case "copySortie": copySortie(id)
        case "deleteSortie":
            if let deleted = app.deleteLog(id) {
                Toaster.shared.show("Sortie deleted", action: "Undo") { app.restore(deleted) }
            }
        case "addMission": Forms.addMission()
        case "addSortie": Forms.addSortie(id)
        case "missionDetails": Forms.missionDetails(id)
        case "saveGpx":
            guard let log = app.logs.first(where: { $0.id == id }) else { return }
            Exports.gpx(log)
        case "replaySortie":
            guard let log = app.logs.first(where: { $0.id == id }) else { return }
            SimulationLauncher.present(log, practice: false)
        case "simulateSortie":
            guard let log = app.logs.first(where: { $0.id == id }) else { return }
            SimulationLauncher.present(log, practice: true)
        case "toggleClosed":
            let closed = !((app.mission(id)?["closed"] as? Bool) ?? false)
            app.setMissionClosed(id, closed)
            if closed {
                Toaster.shared.show("Mission \(AppState.title(app.mission(id))) closed · moved to Closed", action: "Export backup") { Backup.export() }
            } else {
                Toaster.shared.show("Mission \(AppState.title(app.mission(id))) reopened")
            }
        default: break
        }
    }

    static func copySortie(_ id: String) {
        let app = AppState.shared
        guard let src = app.logs.first(where: { $0.id == id }), let m = app.mission(src.missionId) else { return }
        if (m["closed"] as? Bool) == true { Toaster.shared.show("Mission closed · reopen it to add a sortie"); return }
        let list = app.sorties(of: src.missionId)
        guard let copy = app.createSortie(missionId: src.missionId, values: [
            "number": Numbering.nextSortie(list), "type": src.s("sortieType"), "tail": src.s("aircraft"),
            "callsign": src.s("callsign"), "dep": src.s("depAirport"), "dest": src.s("destAirport")], source: src, makeCurrent: false) else { return }
        let id = copy.id
        Toaster.shared.show(app.label(copy) + " added · a copy of " + app.label(src), action: "Undo") { app.deleteLog(id) }
    }

    static func brief(_ name: String, log: Sortie) {
        let app = AppState.shared
        switch name {
        case "sar-clear-corners":
            let before = log.doc.value("sar.corners")
            let plan = log.json["fpl"]
            app.updateLog(log.id) { j in
                var d = SortieDoc(root: j)
                d.set("sar.corners", Blank.sar()["corners"]!)
                d.set("fpl", NSNull())
                j = d.root
            }
            Toaster.shared.show("Search area corners cleared", action: "Undo") {
                app.updateLog(log.id) { j in
                    var d = SortieDoc(root: j)
                    if let before { d.set("sar.corners", before) }
                    d.set("fpl", plan ?? NSNull())
                    j = d.root
                }
            }
        case "sar-import-fpl": Fpl.pickAndImport()
        case "track-gpx": Exports.gpx()
        default: break
        }
    }

    static func print() { confirmExport { MissionPdf.share() } }
    static func capf104() { confirmExport { Capf104.share() } }
    static func menu() { MenuSheet.present() }

    /// An invalid time or over-limit field should be a choice, not a surprise on paper.
    private static func confirmExport(_ run: @escaping () -> Void) {
        guard let log = AppState.shared.activeSortie else { run(); return }
        let hasPlan = log.json["fpl"] != nil && !(log.json["fpl"] is NSNull)
        let brief = BriefCatalog.sections(log.doc, hasPlan: hasPlan)
        let debrief = DebriefCatalog.sections(log.doc, hasPlan)
        let issues = BriefCatalog.issues(log.doc, sections: brief) + BriefCatalog.issues(log.doc, sections: debrief)
        guard !issues.isEmpty else { run(); return }
        let sections = brief + debrief
        let listed = issues.prefix(5).map { issue in
            "• \(sections.first { $0.key == issue.section }?.title ?? issue.section): \(issue.message)"
        }.joined(separator: "\n")
        let alert = UIAlertController(title: "Review before export",
                                      message: listed + (issues.count > 5 ? "\n• \(issues.count - 5) more" : ""),
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Export anyway", style: .default) { _ in run() })
        Present.top?.present(alert, animated: true)
    }
}
