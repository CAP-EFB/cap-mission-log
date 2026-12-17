import Foundation

/* The data as the app has always kept it: one JSON document with missions,
   sorties ("logs") and settings. Kept as JSON dictionaries read and written by
   path, so the saved file, backups and the CAPF 104 stay exactly compatible. */

typealias JSON = [String: Any]

// MARK: - Small helpers

enum Util {
    /// Short unique ids, as the page made them.
    static func uid() -> String {
        let chars = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<12).map { _ in chars[Int.random(in: 0..<chars.count)] })
    }
    static func now() -> Double { (Date().timeIntervalSince1970 * 1000).rounded() }
    static func pad2(_ n: Int) -> String { String(format: "%02d", n) }
    static let months = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]

    /// A number typed with a dot or a comma; nil when it is not one.
    static func num(_ value: Any?) -> Double? {
        guard let value else { return nil }
        if let d = value as? Double { return d.isFinite ? d : nil }
        if let i = value as? Int { return Double(i) }
        let s = String(describing: value).replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        let lead = s.prefix { "0123456789.-+".contains($0) }
        return Double(lead)
    }
    static func decimal(_ value: Double?, _ places: Int = 1) -> String {
        guard let value, value.isFinite else { return "" }
        return String(format: "%.\(places)f", value)
    }
    static func str(_ v: Any?) -> String { (v as? String) ?? (v.map { "\($0)" } ?? "") }
    static func trimmed(_ v: Any?) -> String { str(v).trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Metres between two points on the Earth.
    static func distance(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = 6371000.0, rad = Double.pi / 180
        let a = pow(sin((lat2 - lat1) * rad / 2), 2) + cos(lat1 * rad) * cos(lat2 * rad) * pow(sin((lon2 - lon1) * rad / 2), 2)
        return 2 * r * asin(sqrt(a))
    }
}

// MARK: - Times (HHMM, UTC)

extension Zulu {
    static func now() -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.hour, .minute], from: Date())
        return Util.pad2(c.hour ?? 0) + Util.pad2(c.minute ?? 0)
    }
    static func minutes(_ v: String) -> Int? {
        guard valid(v) else { return nil }
        return Int(v.prefix(2))! * 60 + Int(v.suffix(2))!
    }
    static func diff(_ from: String, _ to: String) -> Int? {
        guard let a = minutes(from), let b = minutes(to) else { return nil }
        return (b - a + 1440) % 1440
    }
    static func add(_ v: String, _ minutes: Int) -> String {
        guard let base = self.minutes(v) else { return "" }
        let t = ((base + minutes) % 1440 + 1440) % 1440
        return Util.pad2(t / 60) + Util.pad2(t % 60)
    }
    /// "1405Z", or "—" when not a time.
    static func fmt(_ v: String) -> String { valid(v) ? v + "Z" : "—" }
    static func duration(_ minutes: Int?) -> String {
        guard let m = minutes else { return "—" }
        return m < 60 ? "\(m)m" : "\(m / 60)h \(Util.pad2(m % 60))m"
    }
    /// "251405Z NOV 26": day, time and month, as the forms write it.
    static func dateTime(_ date: Date = Date()) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return Util.pad2(c.day!) + Util.pad2(c.hour!) + Util.pad2(c.minute!) + "Z " + Util.months[c.month! - 1] + " " + String(String(c.year!).suffix(2))
    }
    /// "25 NOV 26", local calendar date, as on the paper form.
    static func missionDate(_ date: Date = Date()) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return Util.pad2(c.day!) + " " + Util.months[c.month! - 1] + " " + String(String(c.year!).suffix(2))
    }
}

// MARK: - Option lists (as on WMIRS and the CAPF 104)

enum Lists {
    static let timeDefs: [(key: String, label: String, kind: String)] = [
        ("engineStart", "Engine Start", "engine-start"), ("wheelsUp", "Wheels Up", "wheels-up"),
        ("inArea", "In Area", "in-area"), ("outOfArea", "Out of Area", "out-of-area"),
        ("wheelsDown", "Wheels Down", "wheels-down"), ("shutDown", "Shut Down", "shut-down")]
    static let crewRoles: [(String, String)] = [("MP", "Mission pilot"), ("MO", "Mission observer"), ("MS", "Mission scanner"),
        ("AP", "Airborne photographer"), ("RO", "Radio operator"), ("PAX", "Passenger")]
    static let sortieEffectiveness = ["Successful", "Marginal", "Unsuccessful", "Not Flown", "Not Required"]
    static let notSuccessfulReasons = ["Weather", "Aircraft Maintenance", "Equipment Failure", "Crew Unavailable", "Customer Cancellation", "Other"]
    static let debriefText: [(String, String, Int)] = [("summary", "Summary", 500), ("results", "Results/Deliverables", 800),
        ("weather", "Weather Conditions", 200), ("remarks", "Remarks", 400)]
    static let debriefAttachments: [(String, String)] = [("orm", "AIF ORM Matrix"), ("recon104b", "CAPF 104b Recon Summary"),
        ("ics214", "ICSF 214 Unit Log"), ("receipts", "Receipts"), ("sar104a", "CAPF 104a SAR Results Worksheet"), ("other", "Other")]
    static let sarRatings = ["Excellent", "Good", "Fair", "Poor"]
    static let sarScores = ["1", "2", "3", "4", "5"]
    static let sarColumnKeys = ["pattern", "visibility", "altitude", "speed", "spacing", "terrain", "cover", "turbulence",
        "pod", "toArea", "started", "ended", "inArea", "fromArea", "total"]
    static let briefWeatherKeys = ["currentLocal", "currentEnroute", "currentArea", "forecastLocal", "forecastEnroute", "forecastArea"]
    static let equipmentKeys = ["aeronet", "capFm", "camera", "survivalKit", "satPhone", "vor", "dme", "autopilot", "gps", "flir",
        "becker", "ltronics", "repeater", "lifeRaft", "other"]
    static let qualsPilot = ["MP", "TMP", "MCP", "MFC", "WS", "COM", "IFR", "Night", "LES", "Trainee"]
    static let qualsCrew = ["MO", "MS", "AP", "ADIS", "HRO", "WS", "LES", "Trainee", "Other"]
}

// MARK: - Blank records

enum Blank {
    static func crewMember(_ role: String = "MS") -> JSON {
        ["id": Util.uid(), "role": role, "name": "", "capid": "", "quals": JSON()]
    }
    static func times() -> JSON {
        var t: JSON = ["tachStart": "", "tachEnd": ""]
        for d in Lists.timeDefs { t[d.key] = ["time": "", "hobbs": ""] }
        return t
    }
    static func sarColumn() -> JSON { Dictionary(uniqueKeysWithValues: Lists.sarColumnKeys.map { ($0, "" as Any) }) }
    static func sar() -> JSON {
        var corners = JSON()
        for k in ["nw", "ne", "sw", "se"] { corners[k] = ["lat": "", "lon": ""] }
        return ["tracking": "", "reporter": "", "reporterCapid": "", "areaName": "", "corners": corners,
                "planned": sarColumn(), "actual": sarColumn(), "effectiveness": "", "effectivenessScore": "",
                "visibility": "", "visibilityScore": "", "comments": ""]
    }
    static func brief() -> JSON {
        var weather = JSON()
        for k in Lists.briefWeatherKeys { weather[k] = "" }
        return ["objective": "", "areaOfOps": "", "etd": "", "ete": "", "basePhone": "", "radioChecks": "",
                "otherAircraft": "", "groundTeams": "", "actions": "", "altitudeRestrictions": "", "airspeedRestrictions": "",
                "separation": "", "alternates": "", "mtrs": "", "hazards": "", "weather": weather,
                "fpRequired": false, "fpFiled": false, "fpOpened": false, "ormComplete": false, "riskApproval": false,
                "riskLevel": "", "specialInstructions": "", "briefer": "", "brieferCapid": "", "fro": "", "froCapid": "",
                "phoneBriefing": false]
    }
    static func aircraftInfo() -> JSON {
        var eq = JSON()
        for k in Lists.equipmentKeys { eq[k] = false }
        return ["type": "", "tas": "", "color": "", "owner": "", "fuelHours": "", "homeBase": "", "equipment": eq, "equipmentOther": ""]
    }
    static func radio() -> JSON {
        Dictionary(uniqueKeysWithValues: ["main", "guard", "airGround", "airAir", "baseCallsign", "baseFreq", "atis", "ctaf", "unicom", "other"].map { ($0, "" as Any) })
    }
    static func debrief() -> JSON {
        ["flightPlanClosed": false, "fuelGal": "", "oilQt": "", "fuelCost": "", "receipt": "", "summary": "", "results": "",
         "weather": "", "remarks": "", "effectiveness": "", "reason": "", "reasonOther": "", "wingPaid": false,
         "attachments": Dictionary(uniqueKeysWithValues: Lists.debriefAttachments.map { ($0.0, false as Any) }),
         "attachmentsOther": "", "debriefer": "", "debrieferCapid": "", "debriefedAt": "", "phoneDebrief": false]
    }
    static func sketchPage(_ bg: String = "grid") -> JSON {
        ["id": Util.uid(), "w": 1000, "h": 1250, "bg": bg, "bgImage": "", "map": NSNull(), "ink": "", "image": "",
         "pk": "", "inkBase": "", "strokes": [Any](), "region": NSNull()]
    }
    static func mission() -> JSON {
        ["id": Util.uid(), "number": "", "name": "", "symbol": "", "date": "", "closed": false,
         "createdAt": Util.now(), "updatedAt": Util.now()]
    }
    static func log(missionId: String) -> JSON {
        ["id": Util.uid(), "missionId": missionId, "createdAt": Util.now(), "updatedAt": Util.now(),
         "closed": false, "closedAt": 0, "sortie": "", "sortieType": "", "aircraft": "", "callsign": "",
         "depAirport": "", "destAirport": "", "objectives": "", "deliverables": "", "route": "", "sectional": "",
         "grid": "", "altitude": "", "airspeed": "", "entry": ["lat": "", "lon": ""], "exit": ["lat": "", "lon": ""],
         "crew": [crewMember("MP"), crewMember("MO"), crewMember("MS")], "crewContact": "",
         "brief": brief(), "aircraftInfo": aircraftInfo(), "radio": radio(),
         "navAids": [["ident": "", "freq": "", "radial": ""], ["ident": "", "freq": "", "radial": ""], ["ident": "", "freq": "", "radial": ""]],
         "entries": [Any](), "times": times(), "ops": [Any](), "notes": "", "sketches": [sketchPage()],
         "observations": [Any](), "signoff": ["name": "", "capid": "", "dateTime": "", "signature": ""],
         "debrief": debrief(), "sar": sar(), "track": [Any](), "fpl": NSNull()]
    }
    static func state() -> JSON {
        ["version": 2, "savedAt": 0, "activeMissionId": "", "activeId": "",
         "settings": ["theme": "dark", "keepAwake": false, "gpsLive": true, "opsInterval": 30, "hobbsPrompt": true,
                      "recordTrack": true, "chartLayer": "sectional", "termsAccepted": 0, "termsAcceptedAt": 0],
         "missions": [Any](), "logs": [Any]()]
    }
}

// MARK: - Reading a sortie

/// A sortie record with typed reads; values come from its JSON.
struct Sortie {
    var json: JSON
    var doc: SortieDoc { SortieDoc(root: json) }
    var id: String { Util.str(json["id"]) }
    var missionId: String { Util.str(json["missionId"]) }
    var number: String { Util.trimmed(json["sortie"]) }
    var closed: Bool { (json["closed"] as? Bool) ?? false }
    var createdAt: Double { Util.num(json["createdAt"]) ?? 0 }
    func s(_ path: String) -> String { doc.string(path) }
    func list(_ path: String) -> [JSON] { doc.list(path) }
    var entries: [JSON] { list("entries") }
    var observations: [JSON] { list("observations") }
    var track: [[Double]] { ((json["track"] as? [[Any]]) ?? []).map { $0.compactMap { Util.num($0) } } }
    func time(_ key: String) -> String { s("times.\(key).time") }
    func hobbs(_ key: String) -> String { s("times.\(key).hobbs") }

    func label(index: Int) -> String { "Sortie " + (number.isEmpty ? String(index + 1) : number) }

    /// Closed, Signed or Flying: what a sortie row says about the sortie.
    var status: String {
        if closed { return "Closed" }
        if !s("signoff.signature").isEmpty { return "Signed" }
        if !time("engineStart").isEmpty && time("shutDown").isEmpty { return "Flying" }
        return ""
    }

    struct Totals { var engine, flight: Int?; var tach, hobbs, hobbsArea, hobbsToFrom: Double? }

    /// Hobbs across repeated In Area / Out of Area pairs, in entry order.
    private var searchAreaHobbs: Double? {
        var total = 0.0, open: Double?, paired = false
        for e in entries {
            let kind = Util.str(e["kind"])
            if kind == "in-area", let h = Util.num(e["hobbs"]) { open = h }
            if kind == "out-of-area", let end = Util.num(e["hobbs"]), let start = open {
                total += end - start
                paired = true
                open = nil
            }
        }
        return paired ? total : nil
    }

    var totals: Totals {
        let engine = Zulu.diff(time("engineStart"), time("shutDown"))
        let flight = Zulu.diff(time("wheelsUp"), time("wheelsDown"))
        let ta = Util.num(s("times.tachStart")), tb = Util.num(s("times.tachEnd"))
        let ha = Util.num(hobbs("engineStart")), hb = Util.num(hobbs("shutDown"))
        let hobbs = ha != nil && hb != nil ? hb! - ha! : nil
        let ai = Util.num(self.hobbs("inArea")), ao = Util.num(self.hobbs("outOfArea"))
        let area = searchAreaHobbs ?? (ai != nil && ao != nil ? ao! - ai! : nil)
        return Totals(engine: engine, flight: flight, tach: ta != nil && tb != nil ? tb! - ta! : nil, hobbs: hobbs,
                      hobbsArea: area, hobbsToFrom: hobbs != nil && area != nil ? hobbs! - area! : nil)
    }

    struct TrackStats { var points: Int; var nm: Double; var minutes: Int; var maxAltFt: Int? }
    var trackStats: TrackStats? {
        let t = track.filter { $0.count >= 3 }
        guard let first = t.first, let last = t.last else { return nil }
        var metres = 0.0
        for i in 1..<max(t.count, 1) where i < t.count { metres += Util.distance(t[i - 1][1], t[i - 1][2], t[i][1], t[i][2]) }
        let alts = t.compactMap { $0.count > 3 && $0[3] > -9000 ? $0[3] : nil }
        return TrackStats(points: t.count, nm: metres / 1852, minutes: Int(((last[0] - first[0]) / 60000).rounded()),
                          maxAltFt: alts.max().map { Int(($0 * 3.28084).rounded()) })
    }

    /// The last Hobbs reading: the newest entry with one, else Shut Down or Engine Start.
    var lastHobbs: String {
        for e in entries.reversed() where !Util.trimmed(e["hobbs"]).isEmpty { return Util.trimmed(e["hobbs"]) }
        if !hobbs("shutDown").isEmpty { return hobbs("shutDown") }
        return hobbs("engineStart")
    }

    var crewInOrder: [JSON] {
        let crew = list("crew")
        return Lists.crewRoles.flatMap { role in crew.filter { Util.str($0["role"]) == role.0 } }
    }
}

enum Numbering {
    /// WMIRS numbers sorties A0001, A0002…; one past the highest so far.
    static func nextSortie(_ sorties: [Sortie]) -> String {
        var best: (prefix: String, n: Int, width: Int)?
        for s in sorties {
            let v = s.number.uppercased()
            guard let r = v.range(of: "\\d+$", options: .regularExpression), let n = Int(v[r]) else { continue }
            if best == nil || n > best!.n { best = (String(v[..<r.lowerBound]), n, v[r].count) }
        }
        guard let b = best else { return "" }
        return b.prefix + String(format: "%0\(b.width)d", b.n + 1)
    }
}
