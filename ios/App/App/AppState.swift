import Foundation
import SwiftUI

/// The whole app's data, owned natively: missions, sorties and settings as
/// one JSON document, loaded from and saved to MissionStore.
final class AppState: ObservableObject {
    static let shared = AppState()

    @Published private(set) var doc: JSON = Blank.state()
    @Published var saveStatus = "On this device"
    private var saveWork: DispatchWorkItem?

    /// A save failure is a persistent state, not a colour on a status dot.
    var saveTrouble: Bool { saveStatus.hasPrefix("Save trouble") }
    var saveSummary: String {
        if saveTrouble { return "Not saved" }
        if saveStatus == "Saving…" { return "Saving…" }
        if saveStatus.hasPrefix("Saved") { return saveStatus }
        return "Saved on this iPad"
    }
    var lastBackupAt: Double? { Util.num(setting("lastBackupAt")) }

    func retrySave() { save() }
    func markBackupExported() { setSetting("lastBackupAt", Util.now()) }

    // MARK: loading and saving

    func load() {
        if let text = try? MissionStore.shared.load(), let data = text.data(using: .utf8),
           let parsed = (try? JSONSerialization.jsonObject(with: data)) as? JSON, parsed["logs"] is [Any] {
            doc = parsed
            fixActive()
            saveStatus = "Saved"
        } else {
            doc = Blank.state()
        }
    }

    /// Saves shortly after the last change (several edits in a row save once).
    func save() {
        doc["savedAt"] = Util.now()
        doc["updatedAt"] = Util.now()
        saveStatus = "Saving…"
        Services.changed()
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.writeNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// Writes at once (the app is going to the background).
    func flush() {
        guard let work = saveWork else { return }
        work.cancel()
        saveWork = nil
        writeNow()
    }

    private func writeNow() {
        saveWork = nil
        guard let data = try? JSONSerialization.data(withJSONObject: doc), let text = String(data: data, encoding: .utf8) else {
            saveStatus = "Save trouble — export a backup"
            return
        }
        MissionStore.shared.save(text) { [weak self] error in
            DispatchQueue.main.async {
                self?.saveStatus = error == nil ? "Saved " + AppState.clock() : "Save trouble — export a backup"
            }
        }
    }

    static func clock() -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: Date())
    }

    /// A whole new document (an import, erasing everything).
    func replaceDoc(_ d: JSON) {
        if CrewSync.shared.role != .off { CrewSync.shared.stop(); Toaster.shared.show("Crew sync stopped") }
        doc = d
        fixActive()
        save()
    }

    // MARK: reading

    var settings: JSON { (doc["settings"] as? JSON) ?? [:] }
    func setting(_ key: String) -> Any? { settings[key] }
    func setSetting(_ key: String, _ value: Any) {
        var s = settings
        s[key] = value
        doc["settings"] = s
        save()
    }

    var missions: [JSON] { (doc["missions"] as? [JSON]) ?? [] }
    var logs: [Sortie] { ((doc["logs"] as? [JSON]) ?? []).map { Sortie(json: $0) } }

    var activeMissionId: String { Util.str(doc["activeMissionId"]) }
    var activeId: String { Util.str(doc["activeId"]) }

    /// Set by the shell so a completed Add flow can offer to open the new sortie.
    var openSortieInTab: ((String) -> Void)?

    func mission(_ id: String) -> JSON? { missions.first { Util.str($0["id"]) == id } }
    var activeMission: JSON? { mission(activeMissionId) }

    /// The open sortie: the active one, when it belongs to the active mission.
    var activeSortie: Sortie? {
        guard let log = logs.first(where: { $0.id == activeId }), log.missionId == activeMissionId else { return nil }
        return log
    }

    /// A mission's sorties, oldest first.
    func sorties(of missionId: String) -> [Sortie] {
        logs.filter { $0.missionId == missionId }.sorted { $0.createdAt < $1.createdAt }
    }

    /// Missions, newest first.
    var missionsInOrder: [JSON] {
        missions.sorted { (Util.num($0["createdAt"]) ?? 0) > (Util.num($1["createdAt"]) ?? 0) }
    }

    static func title(_ mission: JSON?) -> String {
        let n = Util.trimmed(mission?["number"])
        return n.isEmpty ? "Mission" : n
    }

    func label(_ log: Sortie) -> String {
        log.label(index: sorties(of: log.missionId).firstIndex { $0.id == log.id } ?? 0)
    }

    // MARK: writing

    private func setActive(mission: String, sortie: String) {
        doc["activeMissionId"] = mission
        doc["activeId"] = sortie
    }

    /// Keeps the active ids pointing at records that exist.
    private func fixActive() {
        if mission(activeMissionId) == nil {
            let open = missionsInOrder.first { !(($0["closed"] as? Bool) ?? false) }
            doc["activeMissionId"] = Util.str(open?["id"])
        }
        if activeSortie == nil { doc["activeId"] = "" }
    }

    /// Edits one sortie in place.
    func updateLog(_ id: String, _ change: (inout JSON) -> Void) {
        guard var list = doc["logs"] as? [JSON], let i = list.firstIndex(where: { Util.str($0["id"]) == id }) else { return }
        change(&list[i])
        list[i]["updatedAt"] = Util.now()
        doc["logs"] = list
        // every edit of a sortie comes here: one shared with the crew goes to them too
        let sync = CrewSync.shared
        if sync.isSharing(id), !sync.applyingRemote { sync.localChange(after: list[i]) }
        save()
    }

    // MARK: crew sync

    /// The shared sortie as merged from the crew (missions are matched here, so its mission stays this iPad's).
    func applyShared(sortieId: String, json: JSON, strokePages: Set<String> = []) {
        updateLog(sortieId) { log in
            let mission = log["missionId"], track = log["track"]
            let before = Dictionary(((log["sketches"] as? [JSON]) ?? []).map { (Util.str($0["id"]), $0) }, uniquingKeysWith: { a, _ in a })
            log = json
            log["missionId"] = mission
            log["track"] = track
            // what each iPad renders from a page's strokes stays its own; a page whose strokes changed is redrawn
            log["sketches"] = ((json["sketches"] as? [JSON]) ?? []).map { p -> JSON in
                var q = p
                let id = Util.str(p["id"])
                for k in SyncCore.sketchLocal { q[k] = before[id]?[k] ?? "" }
                if strokePages.contains(id) {
                    let d = Sketches.drawing(from: (p["pkStrokes"] as? [JSON]) ?? [])
                    q["pk"] = d.strokes.isEmpty ? "" : d.dataRepresentation().base64EncodedString()
                }
                return q
            }
        }
    }

    /// A sortie joined from the crew: filed under the same mission here (by id, then number) and opened.
    func adoptShared(sortie: JSON, mission: JSON?) {
        var log = Normalize.log(sortie)
        var missionId = Util.str(mission?["id"])
        if let m = mission, !missionId.isEmpty {
            let key = Util.trimmed(m["number"]).uppercased()
            if let here = missions.first(where: { Util.str($0["id"]) == missionId || (!key.isEmpty && Util.trimmed($0["number"]).uppercased() == key) }) {
                missionId = Util.str(here["id"])
            } else {
                doc["missions"] = ((doc["missions"] as? [JSON]) ?? []) + [Normalize.merge(Blank.mission(), m) as! JSON]
            }
        }
        if missionId.isEmpty {
            var m = Blank.mission()
            m["number"] = "Shared"
            missionId = Util.str(m["id"])
            doc["missions"] = ((doc["missions"] as? [JSON]) ?? []) + [m]
        }
        log["missionId"] = missionId
        log["track"] = logs.first { $0.id == Util.str(sortie["id"]) }?.json["track"] ?? [Any]()
        var list = ((doc["logs"] as? [JSON]) ?? []).filter { Util.str($0["id"]) != Util.str(log["id"]) }
        list.append(log)
        doc["logs"] = list
        save()
        selectSortie(Util.str(log["id"]))
    }

    func setLog(_ id: String, _ path: String, _ value: Any) {
        updateLog(id) { json in
            var d = SortieDoc(root: json)
            d.set(path, value)
            json = d.root
        }
    }

    /// Like setLog; a checkpoint time or Hobbs also updates its entry on the timeline.
    func setLogField(_ id: String, _ path: String, _ value: Any) {
        updateLog(id) { json in
            var d = SortieDoc(root: json)
            d.set(path, value)
            let parts = path.split(separator: ".").map(String.init)
            if parts.count == 3, parts[0] == "times", ["time", "hobbs"].contains(parts[2]),
               let kind = Lists.timeDefs.first(where: { $0.key == parts[1] })?.kind,
               let i = d.list("entries").firstIndex(where: { Util.str($0["kind"]) == kind }) {
                d.set("entries.\(i).\(parts[2])", value)
            }
            json = d.root
        }
    }

    func updateMission(_ id: String, _ change: (inout JSON) -> Void) {
        guard var list = doc["missions"] as? [JSON], let i = list.firstIndex(where: { Util.str($0["id"]) == id }) else { return }
        change(&list[i])
        list[i]["updatedAt"] = Util.now()
        doc["missions"] = list
        save()
    }

    func selectSortie(_ id: String) {
        guard let log = logs.first(where: { $0.id == id }) else { return }
        setActive(mission: log.missionId, sortie: log.id)
        save()
    }

    @discardableResult
    func addMission(number: String, symbol: String, name: String, date: String) -> JSON? {
        let n = number.trimmingCharacters(in: .whitespaces).uppercased()
        guard !n.isEmpty else { return nil }
        var m = Blank.mission()
        m["number"] = n
        m["symbol"] = symbol.trimmingCharacters(in: .whitespaces).uppercased()
        m["name"] = name.trimmingCharacters(in: .whitespaces)
        m["date"] = date.trimmingCharacters(in: .whitespaces).uppercased()
        doc["missions"] = missions + [m]
        setActive(mission: Util.str(m["id"]), sortie: "")
        save()
        return m
    }

    func setMissionClosed(_ id: String, _ closed: Bool) {
        updateMission(id) { $0["closed"] = closed }
        if closed && activeMissionId == id { setActive(mission: "", sortie: "") }
        save()
    }

    struct DeletedMission {
        let mission: JSON
        let logs: [JSON]
        let activeMissionId: String
        let activeSortieId: String
    }

    struct DeletedSortie {
        let log: JSON
        let wasActive: Bool
    }

    /// Removes a mission and its sorties, returning everything needed for Undo.
    @discardableResult
    func deleteMission(_ id: String) -> DeletedMission? {
        guard let mission = mission(id) else { return nil }
        let removed = DeletedMission(mission: mission,
                                     logs: ((doc["logs"] as? [JSON]) ?? []).filter { Util.str($0["missionId"]) == id },
                                     activeMissionId: activeMissionId,
                                     activeSortieId: activeId)
        doc["logs"] = ((doc["logs"] as? [JSON]) ?? []).filter { Util.str($0["missionId"]) != id }
        doc["missions"] = missions.filter { Util.str($0["id"]) != id }
        if activeMissionId == id {
            let next = missionsInOrder.first { !(($0["closed"] as? Bool) ?? false) }
            let rest = next.map { sorties(of: Util.str($0["id"])) } ?? []
            setActive(mission: Util.str(next?["id"]), sortie: rest.last?.id ?? "")
        }
        save()
        return removed
    }

    func restore(_ deleted: DeletedMission) {
        var list = (doc["missions"] as? [JSON]) ?? []
        let id = Util.str(deleted.mission["id"])
        if !list.contains(where: { Util.str($0["id"]) == id }) { list.append(deleted.mission) }
        doc["missions"] = list
        var logs = (doc["logs"] as? [JSON]) ?? []
        let known = Set(logs.map { Util.str($0["id"]) })
        logs.append(contentsOf: deleted.logs.filter { !known.contains(Util.str($0["id"])) })
        doc["logs"] = logs
        setActive(mission: deleted.activeMissionId, sortie: deleted.activeSortieId)
        save()
    }

    /// Removes one sortie, returning it for Undo.
    @discardableResult
    func deleteLog(_ id: String) -> DeletedSortie? {
        guard let log = logs.first(where: { $0.id == id }) else { return nil }
        let removed = DeletedSortie(log: log.json, wasActive: activeId == id)
        if CrewSync.shared.isSharing(id) { CrewSync.shared.stop(); Toaster.shared.show("Crew sync stopped") }
        let rest = sorties(of: log.missionId).filter { $0.id != id }
        doc["logs"] = ((doc["logs"] as? [JSON]) ?? []).filter { Util.str($0["id"]) != id }
        if activeId == id { doc["activeId"] = rest.last?.id ?? "" }
        save()
        return removed
    }

    func restore(_ deleted: DeletedSortie) {
        var list = (doc["logs"] as? [JSON]) ?? []
        let id = Util.str(deleted.log["id"])
        if !list.contains(where: { Util.str($0["id"]) == id }) { list.append(deleted.log) }
        doc["logs"] = list
        if deleted.wasActive { setActive(mission: Util.str(deleted.log["missionId"]), sortie: id) }
        save()
    }

    /// A new sortie: from the mission's last one, or a copy of `source` (its
    /// brief, crew and search area; everything flown starts empty).
    @discardableResult
    func createSortie(missionId: String, values: [String: String], source: Sortie? = nil, makeCurrent: Bool = true) -> Sortie? {
        guard mission(missionId) != nil else { return nil }
        let siblings = sorties(of: missionId)
        let prev = siblings.last
        var log: JSON
        let fresh = Blank.log(missionId: missionId)
        if let source {
            log = source.json
            for key in ["id", "createdAt", "updatedAt", "closed", "closedAt", "entries", "times", "ops", "notes",
                        "sketches", "observations", "debrief", "track"] { log[key] = fresh[key] }
            log["missionId"] = missionId
            log["crew"] = source.list("crew").map { m -> JSON in var m = m; m["id"] = Util.uid(); return m }
            var signoff = fresh["signoff"] as! JSON
            signoff["name"] = source.s("signoff.name")
            signoff["capid"] = source.s("signoff.capid")
            log["signoff"] = signoff
            var sar = (log["sar"] as? JSON) ?? Blank.sar()
            sar["actual"] = Blank.sarColumn()
            for key in ["tracking", "effectiveness", "effectivenessScore", "visibility", "visibilityScore", "comments"] { sar[key] = "" }
            log["sar"] = sar
        } else {
            log = fresh
            if let prev {
                for key in ["sectional", "grid", "altitude", "airspeed", "radio", "navAids", "entry", "exit", "fpl", "crewContact"] {
                    log[key] = prev.json[key] ?? log[key]
                }
                log["crew"] = prev.list("crew").map { m -> JSON in var m = m; m["id"] = Util.uid(); return m }
                var sar = log["sar"] as! JSON
                for key in ["reporter", "reporterCapid", "areaName"] { sar[key] = prev.s("sar." + key) }
                sar["corners"] = prev.doc.value("sar.corners") ?? sar["corners"]
                log["sar"] = sar
                var signoff = log["signoff"] as! JSON
                signoff["name"] = prev.s("signoff.name")
                signoff["capid"] = prev.s("signoff.capid")
                log["signoff"] = signoff
                var brief = log["brief"] as! JSON
                for key in ["basePhone", "radioChecks", "separation", "alternates", "mtrs", "hazards", "areaOfOps"] {
                    brief[key] = prev.s("brief." + key)
                }
                log["brief"] = brief
            }
        }
        let up = { (k: String) in (values[k] ?? "").trimmingCharacters(in: .whitespaces).uppercased() }
        log["sortie"] = up("number")
        let type = (values["type"] ?? "").trimmingCharacters(in: .whitespaces)
        log["sortieType"] = BriefCatalog.sortieTypes.contains(type) ? type : ""
        log["aircraft"] = up("tail")
        log["callsign"] = up("callsign")
        log["depAirport"] = up("dep")
        log["destAirport"] = up("dest")
        let tail = Util.str(log["aircraft"])
        if source == nil, let prev, tail.isEmpty || tail == prev.s("aircraft") { log["aircraftInfo"] = prev.json["aircraftInfo"] }
        if let source, tail != source.s("aircraft") { log["aircraftInfo"] = Blank.aircraftInfo() }
        doc["logs"] = ((doc["logs"] as? [JSON]) ?? []) + [log]
        if makeCurrent { setActive(mission: missionId, sortie: Util.str(log["id"])) }
        save()
        return Sortie(json: log)
    }

    // MARK: where a sortie stands

    /// Brief until a brief is entered, Fly until the flight log has entries,
    /// Debrief until the debrief has entries, then Close.
    func stage(_ log: Sortie) -> (label: String, tab: AppTab) {
        let d = log.doc
        let debriefed = Self.filled(d.value("debrief"), Blank.debrief()) || Self.filled(d.value("sar.actual"), Blank.sarColumn())
            || ["effectiveness", "effectivenessScore", "visibility", "visibilityScore", "comments"].contains { !d.string("sar." + $0).isEmpty }
        if debriefed { return ("Close", .close) }
        if !log.entries.isEmpty || !log.observations.isEmpty { return ("Debrief", .debrief) }
        if Self.filled(d.value("brief"), Blank.brief()) || !d.string("objectives").trimmingCharacters(in: .whitespaces).isEmpty { return ("Fly", .fly) }
        return ("Brief", .brief)
    }

    /// Whether anything differs from a blank form: a filled text, a ticked box.
    static func filled(_ value: Any?, _ blank: Any?) -> Bool {
        if let dict = value as? JSON {
            let b = blank as? JSON
            return dict.contains { filled($0.value, b?[$0.key]) }
        }
        if let s = value as? String { return !s.trimmingCharacters(in: .whitespaces).isEmpty && s != (blank as? String) }
        if let flag = value as? Bool { return flag != ((blank as? Bool) ?? false) }
        return false
    }
}

enum AppTab: String, CaseIterable, Identifiable {
    case missions, brief, fly, debrief, close, notes, sketch
    var id: String { rawValue }
    var title: String {
        switch self {
        case .missions: return "Missions"
        case .brief: return "Brief"
        case .fly: return "Fly"
        case .notes: return "Notes"
        case .sketch: return "Sketch"
        case .debrief: return "Debrief"
        case .close: return "Close"
        }
    }
    var icon: String {
        switch self {
        case .missions: return "text.book.closed"
        case .brief: return "list.bullet.clipboard"
        case .fly: return "airplane"
        case .notes: return "doc.text"
        case .sketch: return "pencil.tip"
        case .debrief: return "checkmark.circle"
        case .close: return "signature"
        }
    }
}
