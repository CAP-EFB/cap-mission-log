import UIKit
import SwiftUI

// MARK: - Coordinates and times, as the rest of the app writes them

/// Parses a latitude or longitude typed loosely: hemisphere before or after,
/// degrees and decimal minutes, decimal degrees, D M S, or aviation DDMM.mmm.
/// Without a hemisphere, latitudes are north and longitudes west.
enum Coord {
    static func parse(_ raw: String, isLat: Bool) -> Double? {
        var s = raw.trimmingCharacters(in: .whitespaces).uppercased()
        if s.isEmpty { return nil }
        var sign = 1.0
        var explicit = false
        if let first = s.first, "NSEW".contains(first) {
            if first == "S" || first == "W" { sign = -1 }
            explicit = true
            s = String(s.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        if let last = s.last, "NSEW".contains(last) {
            sign = (last == "S" || last == "W") ? -1 : 1
            explicit = true
            s = String(s.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        for mark in ["°", "º", "'", "′", "’", "\"", "″", "”"] { s = s.replacingOccurrences(of: mark, with: " ") }
        s = s.split(separator: " ").joined(separator: " ")
        if s.isEmpty { return nil }
        var deg: Double
        var min = 0.0
        if s.contains(" ") {
            let parts = s.split(separator: " ").map(String.init)
            guard parts.count <= 3, let d = Double(parts[0]), let m = Double(parts[1]) else { return nil }
            deg = d
            min = m
            if parts.count == 3 {
                guard let sec = Double(parts[2]), sec >= 0, sec < 60, min == min.rounded(.towardZero) else { return nil }
                min += sec / 60
            }
            if deg < 0 { sign = -1; explicit = true; deg = abs(deg) }
        } else {
            guard let value = Double(s) else { return nil }
            if value < 0 { sign = -1; explicit = true }
            let intPart = String(Int(abs(value)))
            if intPart.count >= 4 {
                deg = (abs(value) / 100).rounded(.towardZero)
                min = abs(value) - deg * 100
            } else {
                deg = abs(value)
            }
        }
        if min < 0 || min >= 60 { return nil }
        if !explicit && !isLat { sign = -1 }
        let absolute = abs(deg) + min / 60
        if absolute > (isLat ? 90 : 180) { return nil }
        return sign * absolute
    }

    /// N 35° 30.00′ / W 80° 15.00′
    static func format(_ value: Double, isLat: Bool) -> String {
        let hemisphere = isLat ? (value >= 0 ? "N" : "S") : (value >= 0 ? "E" : "W")
        let a = abs(value)
        var deg = Int(a)
        var min = ((a - Double(deg)) * 6000).rounded() / 100
        if min >= 60 { deg += 1; min = 0 }
        return "\(hemisphere) \(String(format: "%02d", deg))° \(String(format: "%05.2f", min))′"
    }

    static func dms(_ value: Double, isLat: Bool) -> String {
        let hemisphere = isLat ? (value >= 0 ? "N" : "S") : (value >= 0 ? "E" : "W")
        let tenths = Int((abs(value) * 36000).rounded())
        let deg = tenths / 36000
        let min = (tenths - deg * 36000) / 600
        let sec = Double(tenths - deg * 36000 - min * 600) / 10
        return "\(hemisphere) \(String(format: "%02d", deg))° \(String(format: "%02d", min))′ \(String(format: "%04.1f", sec))″"
    }

    /// The help line under a coordinate field: every other way of writing it.
    static func help(_ raw: String, isLat: Bool) -> (text: String, error: Bool) {
        let text = raw.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return ("Decimal minutes, decimal degrees or D M S", false) }
        guard let v = parse(text, isLat: isLat) else { return ("Not a valid " + (isLat ? "latitude" : "longitude"), true) }
        let standard = format(v, isLat: isLat)
        var parts = [String(format: "%.5f°", v), dms(v, isLat: isLat)]
        if text != standard { parts.insert(standard, at: 0) }
        return (parts.joined(separator: "  ·  "), false)
    }
}

enum Zulu {
    /// "930" → "0930"; only digits, at most four. Empty when nothing is typed.
    static func normalize(_ raw: String) -> String {
        let digits = String(raw.filter(\.isNumber).prefix(4))
        if digits.isEmpty { return "" }
        if digits.count <= 2 { return String(repeating: "0", count: 4 - digits.count) + digits }
        if digits.count == 3 { return "0" + digits }
        return digits
    }
    static func valid(_ hhmm: String) -> Bool {
        guard hhmm.count == 4, let h = Int(hhmm.prefix(2)), let m = Int(hhmm.suffix(2)) else { return false }
        return h < 24 && m < 60
    }
}

// MARK: - The sortie as a JSON document, read and written by path

/// A sortie as the store keeps it (the same JSON as backups),
/// with values read and written by dotted path, e.g. "sar.corners.nw.lat".
struct SortieDoc {
    var root: [String: Any]

    func value(_ path: String) -> Any? {
        var node: Any? = root
        for key in path.split(separator: ".").map(String.init) {
            if let dict = node as? [String: Any] { node = dict[key] }
            else if let list = node as? [Any], let i = Int(key), i < list.count { node = list[i] }
            else { return nil }
        }
        return node
    }
    func string(_ path: String) -> String { (value(path) as? String) ?? "" }
    func bool(_ path: String) -> Bool { (value(path) as? Bool) ?? false }
    func list(_ path: String) -> [[String: Any]] { (value(path) as? [[String: Any]]) ?? [] }

    mutating func set(_ path: String, _ newValue: Any) {
        root = SortieDoc.setting(root, Array(path.split(separator: ".").map(String.init)), newValue) as? [String: Any] ?? root
    }
    private static func setting(_ node: Any?, _ keys: [String], _ newValue: Any) -> Any {
        guard let key = keys.first else { return newValue }
        let rest = Array(keys.dropFirst())
        if var list = node as? [Any], let i = Int(key), i < list.count {
            list[i] = setting(list[i], rest, newValue)
            return list
        }
        var dict = (node as? [String: Any]) ?? [:]
        dict[key] = setting(dict[key], rest, newValue)
        return dict
    }
}

// MARK: - What the Brief is made of

struct BriefOption: Hashable { let key: String; let label: String }

/// One line of a Brief section.
enum BriefRow {
    enum Norm { case none, time, lat, lon }
    case text(path: String, label: String, placeholder: String = "", caps: TextInputAutocapitalization = .sentences,
              keyboard: UIKeyboardType = .default, unit: String? = nil, norm: Norm = .none, counts: Bool = true)
    case area(path: String, label: String, limit: Int? = nil)
    case choice(path: String, label: String, options: [String])
    case select(path: String, label: String, options: [BriefOption], counts: Bool = true)
    case toggle(path: String, label: String)
    case chips(path: String, label: String, options: [BriefOption])
    case info(label: String, value: String)
    case button(label: String, icon: String, action: String, arg: String = "", destructive: Bool = false)
    case buttons([(label: String, action: String, arg: String)])
    /// A checkpoint: its time (HHMM Z), a Now button, and its Hobbs reading.
    case timeRow(key: String, label: String)
    /// A text with a Now button that stamps the time ("time") or day and time ("datetime").
    case stamp(path: String, label: String, placeholder: String, kind: String)
    /// A Hobbs or tach reading, typed on the hour-meter keypad.
    case meter(path: String, label: String, suggestion: String = "")

    /// The path a filled-in ring counts, when it counts.
    var counted: String? {
        switch self {
        case let .text(path, _, _, _, _, _, _, counts): return counts ? path : nil
        case let .area(path, _, _): return path
        case let .choice(path, _, _): return path
        case let .select(path, _, _, counts): return counts ? path : nil
        case let .timeRow(key, _): return "times.\(key).time"
        case let .stamp(path, _, _, _): return path
        case let .meter(path, _, _): return path
        default: return nil
        }
    }
}

struct BriefGroup: Identifiable {
    let id: String
    var title: String? = nil
    var footer: String? = nil
    let rows: [BriefRow]
}

struct BriefSection: Identifiable {
    let key: String
    let title: String
    let icon: String
    let groups: [BriefGroup]
    var id: String { key }
}

enum BriefCatalog {
    static let sortieTypes = ["ADIS Sortie", "Airborne Photography", "CD Evaluation", "CD Training", "Communication Relay",
        "DR Evaluation", "DR Training", "DF ELT", "Impact Assessment", "Relocation", "Airborne Recon", "SAR Evaluation",
        "SAR Training", "Training/Evaluation", "Crew Transportation"]
    static let crewRoles: [BriefOption] = [("MP", "Mission pilot"), ("MO", "Mission observer"), ("MS", "Mission scanner"),
        ("AP", "Airborne photographer"), ("RO", "Radio operator"), ("PAX", "Passenger")].map { BriefOption(key: $0.0, label: $0.0 + " · " + $0.1) }
    static let qualsPilot = ["MP", "TMP", "MCP", "MFC", "WS", "COM", "IFR", "Night", "LES", "Trainee"]
    static let qualsCrew = ["MO", "MS", "AP", "ADIS", "HRO", "WS", "LES", "Trainee", "Other"]
    static let equipment: [BriefOption] = [("aeronet", "AERONet"), ("capFm", "CAP FM Radio"), ("camera", "Digital Camera"),
        ("survivalKit", "Survival Kit"), ("satPhone", "Sat Phone"), ("vor", "VOR"), ("dme", "DME"), ("autopilot", "Autopilot"),
        ("gps", "GPS"), ("flir", "FLIR"), ("becker", "Becker / Rho Theta DF"), ("ltronics", "L-Tronics DF"),
        ("repeater", "Tactical Repeater"), ("lifeRaft", "Life Raft & Vests"), ("other", "Other")].map { BriefOption(key: $0.0, label: $0.1) }
    static let weather = [("currentLocal", "Current Local"), ("currentEnroute", "Current Enroute"),
        ("currentArea", "Current Area of Operations"), ("forecastLocal", "Forecast Local"),
        ("forecastEnroute", "Forecast Enroute"), ("forecastArea", "Forecast Area of Operations")]
    static let corners = [("nw", "Northwest"), ("ne", "Northeast"), ("sw", "Southwest"), ("se", "Southeast")]
    static let standardFreqs = [("Flight Watch", "122.0"), ("Wx Briefing", "800-WX-BRIEF"), ("Flight Service", "122.2"),
        ("CAP Natl Ops", "888.211.1812"), ("Air-to-Air", "122.75 / 122.85"), ("CAP Ops Fax Back", "334.953.2599"),
        ("Multicom", "122.9 / 123.1"), ("AFRCC (missions only)", "804.764.8117")]

    static func sections(_ d: SortieDoc, hasPlan: Bool) -> [BriefSection] {
        let crew = d.list("crew")
        let navAids = d.list("navAids")
        var crewGroups: [BriefGroup] = crew.enumerated().map { i, m in
            let role = (m["role"] as? String) ?? "MS"
            let quals = role == "MP" ? qualsPilot : qualsCrew
            return BriefGroup(id: "crew-\((m["id"] as? String) ?? String(i))", title: "Seat \(i + 1)", rows: [
                .select(path: "crew.\(i).role", label: "Role", options: crewRoles, counts: false),
                .text(path: "crew.\(i).name", label: "Name", placeholder: "Name", caps: .characters),
                .text(path: "crew.\(i).capid", label: "CAPID", placeholder: "123456", keyboard: .numberPad),
                .chips(path: "crew.\(i).quals", label: "Qualifications", options: quals.map { BriefOption(key: $0, label: $0) }),
                .button(label: "Remove from crew", icon: "person.badge.minus", action: "del-crew", arg: String(i), destructive: true)
            ])
        }
        crewGroups.append(BriefGroup(id: "crew-add", title: crew.isEmpty ? "No crew yet" : "Add to crew",
                                     footer: "Tick the qualifications each seat needs, as on the CAPF 104 manifest.",
                                     rows: [.buttons(crewRoles.map { (label: "+ " + $0.key, action: "add-crew", arg: $0.key) })]))
        crewGroups.append(BriefGroup(id: "crew-contact", title: "Contact", rows: [
            .text(path: "crewContact", label: "Crew Contact", placeholder: "Phone, email…"),
            .text(path: "sar.reporter", label: "Reporting MO / MP / MS", placeholder: "Name", caps: .characters),
            .text(path: "sar.reporterCapid", label: "Reporting CAPID", placeholder: "123456", keyboard: .numberPad)
        ]))

        var areaGroups: [BriefGroup] = [
            BriefGroup(id: "area-import", footer: "In ForeFlight open the flight plan, tap Edit, Send To, Share FPL File and save it to Files, then import it here to fill the corners.",
                       rows: [.button(label: "Import from ForeFlight", icon: "square.and.arrow.down", action: "sar-import-fpl")]
                        + (hasPlan ? [.button(label: "Show on chart", icon: "map", action: "track-map")] : [])),
            BriefGroup(id: "area-name", title: "Area", rows: [
                .text(path: "sar.areaName", label: "Name", placeholder: "Area name"),
                .text(path: "grid", label: "Grid", placeholder: "BOS 123A", caps: .characters)
            ])
        ]
        for (key, label) in corners {
            areaGroups.append(BriefGroup(id: "corner-\(key)", title: "\(label) corner", rows: [
                .text(path: "sar.corners.\(key).lat", label: "Latitude", placeholder: "N 42 30.00", caps: .characters, keyboard: .numbersAndPunctuation, norm: .lat),
                .text(path: "sar.corners.\(key).lon", label: "Longitude", placeholder: "W 71 15.00", caps: .characters, keyboard: .numbersAndPunctuation, norm: .lon)
            ]))
        }
        areaGroups.append(BriefGroup(id: "entry", title: "Entry point", rows: [
            .text(path: "entry.lat", label: "Latitude", placeholder: "N 42 30.00", caps: .characters, keyboard: .numbersAndPunctuation, norm: .lat),
            .text(path: "entry.lon", label: "Longitude", placeholder: "W 71 15.00", caps: .characters, keyboard: .numbersAndPunctuation, norm: .lon),
            .button(label: "Copy to exit", icon: "arrow.down.doc", action: "copy-entry")
        ]))
        areaGroups.append(BriefGroup(id: "exit", title: "Exit point", rows: [
            .text(path: "exit.lat", label: "Latitude", placeholder: "N 42 30.00", caps: .characters, keyboard: .numbersAndPunctuation, norm: .lat),
            .text(path: "exit.lon", label: "Longitude", placeholder: "W 71 15.00", caps: .characters, keyboard: .numbersAndPunctuation, norm: .lon)
        ]))
        areaGroups.append(BriefGroup(id: "area-clear", rows: [
            .button(label: "Clear corners", icon: "xmark.circle", action: "sar-clear-corners", destructive: true)
        ]))

        var navGroups: [BriefGroup] = navAids.enumerated().map { i, _ in
            BriefGroup(id: "nav-\(i)", title: "Nav aid \(i + 1)", rows: [
                .text(path: "navAids.\(i).ident", label: "Identifier", placeholder: "BOS", caps: .characters),
                .text(path: "navAids.\(i).freq", label: "Frequency", placeholder: "112.70", keyboard: .decimalPad),
                .text(path: "navAids.\(i).radial", label: "Radial", placeholder: "090", keyboard: .numberPad),
                .button(label: "Remove nav aid", icon: "minus.circle", action: "del-navaid", arg: String(i), destructive: true)
            ])
        }
        navGroups.append(BriefGroup(id: "nav-add", title: navAids.isEmpty ? "No nav aids yet" : nil, rows: [
            .button(label: "Add nav aid", icon: "plus.circle", action: "add-navaid")
        ]))

        let freq = { (key: String, label: String, placeholder: String) -> BriefRow in
            .text(path: "radio." + key, label: label, placeholder: placeholder, caps: .characters, keyboard: .numbersAndPunctuation)
        }

        return [
            BriefSection(key: "sortie", title: "Sortie", icon: "airplane.departure", groups: [
                BriefGroup(id: "sortie", title: "From WMIRS", rows: [
                    .text(path: "sortie", label: "Sortie No.", placeholder: "A0001", caps: .characters),
                    .select(path: "sortieType", label: "Sortie Type", options: sortieTypes.map { BriefOption(key: $0, label: $0) }),
                    .text(path: "brief.objective", label: "Sortie Objective", placeholder: "One line, as in WMIRS"),
                    .text(path: "brief.areaOfOps", label: "Area of Operations", placeholder: "Area"),
                    .text(path: "depAirport", label: "Dep. Airport", placeholder: "KBED", caps: .characters),
                    .text(path: "destAirport", label: "Dest. Airport", placeholder: "KBED", caps: .characters),
                    .text(path: "brief.etd", label: "ETD", placeholder: "HHMM", keyboard: .numberPad, unit: "Z", norm: .time),
                    .text(path: "brief.ete", label: "ETE", placeholder: "1+30", keyboard: .numbersAndPunctuation),
                    .text(path: "sar.tracking", label: "Tracking No.", placeholder: "", caps: .characters)
                ]),
                BriefGroup(id: "sortie-actions", rows: [
                    .button(label: "Copy sortie", icon: "doc.on.doc", action: "dup-sortie"),
                    .button(label: "Delete sortie", icon: "trash", action: "del-log", destructive: true)
                ])
            ]),
            BriefSection(key: "crew", title: "Crew", icon: "person.2", groups: crewGroups),
            BriefSection(key: "brief", title: "Brief", icon: "text.alignleft", groups: [
                BriefGroup(id: "brief", title: "From the WMIRS sortie brief", rows: [
                    .area(path: "objectives", label: "Sortie Objectives", limit: 1000),
                    .area(path: "deliverables", label: "Sortie Deliverables", limit: 1000),
                    .area(path: "brief.actions", label: "Actions To Be Taken on Objectives & Deliverables", limit: 1000),
                    .area(path: "route", label: "Route Of Flight", limit: 1000)
                ])
            ]),
            BriefSection(key: "aircraft", title: "Aircraft", icon: "airplane", groups: [
                BriefGroup(id: "aircraft", title: "Aircraft", rows: [
                    .text(path: "aircraft", label: "Tail No.", placeholder: "N123CP", caps: .characters),
                    .text(path: "callsign", label: "Call Sign", placeholder: "CAP1234", caps: .characters),
                    .text(path: "aircraftInfo.type", label: "Type", placeholder: "C182T", caps: .characters),
                    .text(path: "aircraftInfo.tas", label: "TAS", placeholder: "110", keyboard: .numberPad, unit: "kt"),
                    .text(path: "aircraftInfo.color", label: "Color / Description", placeholder: "White, blue stripe"),
                    .text(path: "aircraftInfo.fuelHours", label: "Fuel", placeholder: "4.5", keyboard: .decimalPad, unit: "hours"),
                    .text(path: "aircraftInfo.homeBase", label: "Home Base", placeholder: "KBED", caps: .characters),
                    .choice(path: "aircraftInfo.owner", label: "Owner", options: ["CAP", "Member Owned"])
                ]),
                BriefGroup(id: "equipment", title: "Aircraft & aircrew equipment", footer: "Tick what is on board, as on the CAPF 104.", rows: [
                    .chips(path: "aircraftInfo.equipment", label: "", options: equipment),
                    .text(path: "aircraftInfo.equipmentOther", label: "Other equipment", placeholder: "None")
                ])
            ]),
            BriefSection(key: "profile", title: "Flight profile", icon: "chart.line.uptrend.xyaxis", groups: [
                BriefGroup(id: "profile", rows: [
                    .text(path: "sectional", label: "Sectional", placeholder: "New York", caps: .words),
                    .text(path: "altitude", label: "Altitude Assignment", placeholder: "3500", keyboard: .numbersAndPunctuation),
                    .text(path: "airspeed", label: "Airspeed Expected", placeholder: "110", keyboard: .numbersAndPunctuation)
                ]),
                BriefGroup(id: "restrictions", title: "Restrictions", rows: [
                    .area(path: "brief.altitudeRestrictions", label: "Altitude Restrictions", limit: 500),
                    .area(path: "brief.airspeedRestrictions", label: "Airspeed Restrictions", limit: 500)
                ])
            ]),
            BriefSection(key: "safety", title: "Safety", icon: "exclamationmark.shield", groups: [
                BriefGroup(id: "safety", title: "CAPF 104 briefing", rows: [
                    .area(path: "brief.separation", label: "Aircraft Separation (Adjoining Areas)", limit: 500),
                    .area(path: "brief.alternates", label: "Emergency / Alternate Fields", limit: 500),
                    .area(path: "brief.mtrs", label: "Military Low Altitude Training Routes", limit: 500),
                    .area(path: "brief.hazards", label: "Hazards To Flight", limit: 1000),
                    .area(path: "brief.otherAircraft", label: "Other Aircraft in Area (Location & Callsign)", limit: 500),
                    .area(path: "brief.groundTeams", label: "Ground Teams in Area (Location & Callsign)", limit: 500)
                ])
            ]),
            BriefSection(key: "weather", title: "Weather", icon: "cloud.sun", groups: [
                BriefGroup(id: "weather", title: "Current & forecast", rows: weather.map { .area(path: "brief.weather." + $0.0, label: $0.1) })
            ]),
            BriefSection(key: "plan", title: "Flight plan & risk", icon: "checkmark.shield", groups: [
                BriefGroup(id: "fp", title: "Flight plan", footer: "Flight Plan Closed is on Debrief.", rows: [
                    .toggle(path: "brief.fpRequired", label: "Flight Plan Required"),
                    .toggle(path: "brief.fpFiled", label: "Flight Plan Filed"),
                    .toggle(path: "brief.fpOpened", label: "Flight Plan Opened")
                ]),
                BriefGroup(id: "risk", title: "Risk", rows: [
                    .toggle(path: "brief.ormComplete", label: "ORM Matrix Complete"),
                    .toggle(path: "brief.riskApproval", label: "Risk Assessment Approval"),
                    .choice(path: "brief.riskLevel", label: "Risk Assessment", options: ["Low", "Moderate", "High"]),
                    .area(path: "brief.specialInstructions", label: "Special Instructions (Including Risk Mitigation Procedures)", limit: 1000)
                ])
            ]),
            BriefSection(key: "officers", title: "Releasing officers", icon: "person.badge.shield.checkmark", groups: [
                BriefGroup(id: "officers", rows: [
                    .text(path: "brief.briefer", label: "Briefer", placeholder: "Name", caps: .characters),
                    .text(path: "brief.brieferCapid", label: "Briefer CAPID", placeholder: "123456", keyboard: .numberPad),
                    .text(path: "brief.fro", label: "Flight Release Officer", placeholder: "Name", caps: .characters),
                    .text(path: "brief.froCapid", label: "FRO CAPID", placeholder: "123456", keyboard: .numberPad),
                    .toggle(path: "brief.phoneBriefing", label: "Phone briefing")
                ])
            ]),
            BriefSection(key: "area", title: "Search area", icon: "square.dashed", groups: areaGroups),
            BriefSection(key: "search", title: "Search plan", icon: "scope", groups: [
                BriefGroup(id: "search", title: "CAPF 104a · planned", rows: [
                    .text(path: "sar.planned.pattern", label: "Search pattern", placeholder: "Parallel track", caps: .characters),
                    .text(path: "sar.planned.visibility", label: "Search visibility", keyboard: .decimalPad, unit: "NM"),
                    .text(path: "sar.planned.altitude", label: "Search altitude", keyboard: .numberPad, unit: "ft AGL"),
                    .text(path: "sar.planned.speed", label: "Search speed", keyboard: .numberPad, unit: "kt"),
                    .text(path: "sar.planned.spacing", label: "Track spacing", keyboard: .decimalPad, unit: "NM"),
                    .choice(path: "sar.planned.terrain", label: "Terrain", options: ["Flat", "Rolling Hills", "Rugged Hills", "Mountainous"]),
                    .choice(path: "sar.planned.cover", label: "Cover", options: ["Open", "Moderate", "Heavy", "Light Snow", "Heavy Snow"]),
                    .choice(path: "sar.planned.turbulence", label: "Turbulence", options: ["Light", "Moderate", "Heavy"])
                ]),
                BriefGroup(id: "search-times", title: "Times", rows: [
                    .text(path: "sar.planned.pod", label: "Probability of detection", keyboard: .numberPad, unit: "%"),
                    .text(path: "sar.planned.toArea", label: "Time to search area", placeholder: "h:mm", keyboard: .numbersAndPunctuation),
                    .text(path: "sar.planned.started", label: "Time started search", placeholder: "HHMM", keyboard: .numberPad, unit: "Z", norm: .time),
                    .text(path: "sar.planned.ended", label: "Time ended search", placeholder: "HHMM", keyboard: .numberPad, unit: "Z", norm: .time),
                    .text(path: "sar.planned.inArea", label: "Time in search area", placeholder: "h:mm", keyboard: .numbersAndPunctuation),
                    .text(path: "sar.planned.fromArea", label: "Time from search area", placeholder: "h:mm", keyboard: .numbersAndPunctuation),
                    .text(path: "sar.planned.total", label: "Total sortie time", placeholder: "h:mm", keyboard: .numbersAndPunctuation)
                ])
            ]),
            BriefSection(key: "freqs", title: "Frequencies", icon: "antenna.radiowaves.left.and.right", groups: [
                BriefGroup(id: "radio", rows: [
                    freq("main", "Main", "123.45"), freq("guard", "Guard", "121.5"), freq("airGround", "Air/Ground", ""),
                    freq("airAir", "Air/Air", ""),
                    .text(path: "radio.baseCallsign", label: "Base Callsign", placeholder: "", caps: .characters),
                    freq("baseFreq", "Base Freq.", ""), freq("atis", "ATIS / AWOS", ""), freq("ctaf", "CTAF", ""),
                    freq("unicom", "Unicom", ""), freq("other", "Other", ""),
                    .text(path: "brief.basePhone", label: "Base Telephone", placeholder: "", keyboard: .phonePad)
                ]),
                BriefGroup(id: "radio-checks", rows: [
                    .area(path: "brief.radioChecks", label: "Required Radio Checks & Contacts", limit: 500)
                ]),
                BriefGroup(id: "standard", title: "Standard", rows: standardFreqs.map { .info(label: $0.0, value: $0.1) })
            ]),
            BriefSection(key: "navaids", title: "Nav aids", icon: "location.north.line", groups: navGroups)
        ]
    }

    /// How much of a section is filled in, and a line of what is there.
    static func fill(_ section: BriefSection, _ d: SortieDoc) -> (filled: Int, total: Int, summary: String) {
        let paths = section.groups.flatMap(\.rows).compactMap(\.counted)
        let filled = paths.filter { !d.string($0).trimmingCharacters(in: .whitespaces).isEmpty }
        let summary = filled.prefix(3).map { d.string($0).trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: .newlines).first ?? "" }
        return (filled.count, paths.count, summary.joined(separator: " · "))
    }
}

// MARK: - The Brief screen

final class BriefModel: ObservableObject {
    @Published var doc = SortieDoc(root: [:])
    @Published var dark = false
    @Published var current = "sortie"
    @Published var hasPlan = false
    @Published var help: [String: (text: String, error: Bool)] = [:]
    @Published var toast: (text: String, action: String?)?
    var send: ([String: Any]) -> Void = { _ in }
    private var toastWork: DispatchWorkItem?
    private var undo: (() -> Void)?

    var title = "Brief"
    var catalog: (SortieDoc, Bool) -> [BriefSection] = BriefCatalog.sections
    var sections: [BriefSection] { catalog(doc, hasPlan) }
    /// The Debrief marks its sections off explicitly; the Brief keeps its fill rings.
    @Published var showsDone = false
    var donePath = "brief.done"

    func apply(doc newDoc: [String: Any], dark: Bool, current: String, hasPlan: Bool) {
        doc = SortieDoc(root: newDoc)
        self.dark = dark
        self.hasPlan = hasPlan
        if sections.contains(where: { $0.key == current }) { self.current = current }
        help = [:]
    }

    /// An edit: kept here, and handed to the app state to save.
    func set(_ path: String, _ value: Any) {
        doc.set(path, value)
        send(["act": "set", "path": path, "value": value])
    }

    func text(_ path: String) -> Binding<String> {
        Binding(get: { self.doc.string(path) }, set: { self.set(path, $0) })
    }
    func flag(_ path: String) -> Binding<Bool> {
        Binding(get: { self.doc.bool(path) }, set: { self.set(path, $0) })
    }

    /// Leaving a time or coordinate field: written the standard way when it is valid.
    func commit(_ path: String, _ norm: BriefRow.Norm) {
        let raw = doc.string(path)
        switch norm {
        case .time:
            let t = Zulu.normalize(raw)
            if t != raw && (t.isEmpty || Zulu.valid(t)) { set(path, t) }
        case .lat, .lon:
            let isLat = norm == .lat
            if let v = Coord.parse(raw, isLat: isLat) {
                let standard = Coord.format(v, isLat: isLat)
                if standard != raw { set(path, standard) }
            }
            help[path] = Coord.help(doc.string(path), isLat: isLat)
        case .none: break
        }
    }

    func go(_ key: String) {
        current = key
        send(["act": "goto", "key": key])
    }

    func isDone(_ key: String) -> Bool { doc.bool(donePath + "." + key) }

    /// A section is finished: keep that, and go on to the next one.
    func markDone(_ key: String, next: String?) {
        set(donePath + "." + key, true)
        if let next { go(next) } else { flash("\(title) complete") }
    }

    /// Take a section back off the done list.
    func markNotDone(_ key: String) {
        set(donePath + "." + key, false)
    }

    /// Actions done here (lists, copying entry to exit); the rest go to the shell.
    func action(_ name: String, _ arg: String) {
        switch name {
        case "add-crew":
            var crew = doc.list("crew")
            crew.append(["id": UUID().uuidString.lowercased(), "role": arg, "name": "", "capid": "", "quals": [String: Bool]()])
            set("crew", crew)
        case "del-crew":
            var crew = doc.list("crew")
            guard let i = Int(arg), i < crew.count else { return }
            let removed = crew.remove(at: i)
            set("crew", crew)
            let who = (removed["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (removed["role"] as? String ?? "Crew member")
            flash("\(who) removed", undoLabel: "Undo") { [weak self] in
                guard let self else { return }
                var now = self.doc.list("crew")
                now.insert(removed, at: min(i, now.count))
                self.set("crew", now)
            }
        case "add-navaid":
            var list = doc.list("navAids")
            list.append(["ident": "", "freq": "", "radial": ""])
            set("navAids", list)
        case "del-navaid":
            var list = doc.list("navAids")
            guard let i = Int(arg), i < list.count else { return }
            list.remove(at: i)
            set("navAids", list)
        case "copy-entry":
            set("exit.lat", doc.string("entry.lat"))
            set("exit.lon", doc.string("entry.lon"))
            flash("Entry point copied to exit")
        default:
            send(["act": "action", "name": name, "arg": arg])
        }
    }

    func flash(_ text: String, undoLabel: String? = nil, undo: (() -> Void)? = nil) {
        toastWork?.cancel()
        self.undo = undo
        withAnimation(.spring(response: 0.3)) { toast = (text, undoLabel) }
        let work = DispatchWorkItem { [weak self] in
            withAnimation(.easeOut(duration: 0.25)) { self?.toast = nil }
            self?.undo = nil
        }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (undoLabel == nil ? 2.6 : 6), execute: work)
    }
    func toastTapped() {
        if let undo { undo() } else { send(["act": "toastAction"]) }
        undo = nil
        withAnimation { toast = nil }
    }
}

struct BriefScreen: View {
    @ObservedObject var model: BriefModel
    @FocusState private var focus: String?
    @State private var lastFocus: String?
    @State private var norms: [String: BriefRow.Norm] = [:]
    @State private var confirmDelete = false
    private var c: MissionsPalette { .of(model.dark) }

    var body: some View {
        GeometryReader { geo in
            let sections = model.sections
            let narrow = geo.size.width < 620
            Group {
                if narrow {
                    VStack(spacing: 12) { sidebar(sections).frame(maxHeight: geo.size.height * 0.36); detail(sections) }
                } else {
                    HStack(alignment: .top, spacing: 14) {
                        sidebar(sections).frame(width: geo.size.width < 820 ? 236 : 290)
                        detail(sections)
                    }
                }
            }
            .padding(.horizontal, 14).padding(.top, 12)
        }
        .background(c.bg)
        .tint(c.blue)
        .overlay(alignment: .bottom) { toastView.aboveTabBar() }
        .onChange(of: focus) { now in
            if let prev = lastFocus, prev != now, let norm = norms[prev] { model.commit(prev, norm) }
            lastFocus = now
        }
        .confirmationDialog("Delete this sortie?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete sortie", role: .destructive) { model.send(["act": "action", "name": "del-log", "arg": "confirmed"]) }
        } message: {
            Text("Its checkpoints, times, observations, notes, sketches and debrief are deleted too. This cannot be undone.")
        }
    }

    // MARK: sidebar

    private func sidebar(_ sections: [BriefSection]) -> some View {
        let fills = sections.map { BriefCatalog.fill($0, model.doc) }
        let counted = fills.filter { $0.total > 0 }
        let filled = counted.reduce(0) { $0 + $1.filled }
        let total = counted.reduce(0) { $0 + $1.total }
        let started = counted.filter { $0.filled > 0 }.count
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(model.title).font(.title2.weight(.heavy)).foregroundStyle(c.text)
                    Spacer()
                    Text("\(started) of \(counted.count) started").font(.footnote.weight(.semibold)).foregroundStyle(c.muted)
                }
                ProgressView(value: total > 0 ? Double(filled) / Double(total) : 0)
                    .tint(c.blue)
            }
            .padding(16)
            Divider()
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(sections.enumerated()), id: \.element.key) { i, s in
                        let f = fills[i]
                        Button { focus = nil; model.go(s.key) } label: {
                            HStack(spacing: 12) {
                                if model.showsDone { sectionIcon(s) } else { ring(f.filled, f.total) }
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(s.title).font(.body.weight(.semibold))
                                        .foregroundStyle(s.key == model.current ? c.blue : c.text)
                                    Text(f.total == 0 ? countLine(s) : (f.summary.isEmpty ? "Not started" : f.summary))
                                        .font(.caption).foregroundStyle(c.muted).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                if model.showsDone && model.isDone(s.key) { doneCheck }
                            }
                            .padding(.horizontal, 10).padding(.vertical, 9)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(s.key == model.current ? c.blueSoft : .clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
            }
            .clearOfTabBar()
        }
        .background(c.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func countLine(_ s: BriefSection) -> String {
        s.key == "navaids" ? "\(model.doc.list("navAids").count) nav aid(s)" : ""
    }

    private func ring(_ filled: Int, _ total: Int) -> some View {
        ZStack {
            if total > 0 && filled >= total {
                Circle().fill(c.green)
                Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(.white)
            } else {
                Circle().stroke(c.line, lineWidth: 3)
                if total > 0 && filled > 0 {
                    Circle().trim(from: 0, to: CGFloat(filled) / CGFloat(total))
                        .stroke(c.blue, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
        }
        .frame(width: 24, height: 24)
    }

    /// The section's own symbol; the done check sits at the row's trailing edge.
    private func sectionIcon(_ s: BriefSection) -> some View {
        let current = s.key == model.current
        return Image(systemName: s.icon)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(current ? c.blue : c.muted)
            .frame(width: 34, height: 34)
            .background(current ? c.blueSoft : Color.clear, in: Circle())
    }

    /// A green tick at the end of a debrief section that has been marked done.
    private var doneCheck: some View {
        ZStack {
            Circle().fill(c.green)
            Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(.white)
        }
        .frame(width: 22, height: 22)
    }

    // MARK: detail

    private func detail(_ sections: [BriefSection]) -> some View {
        let i = sections.firstIndex { $0.key == model.current } ?? 0
        let s = sections[i]
        let prev = i > 0 ? sections[i - 1] : nil
        let next = i + 1 < sections.count ? sections[i + 1] : nil
        return VStack(spacing: 0) {
            if model.showsDone {
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    let done = model.isDone(s.key)
                    if done {
                        Button {
                            focus = nil
                            model.markNotDone(s.key)
                        } label: {
                            Label("Unmark Done", systemImage: "arrow.uturn.backward")
                                .lineLimit(1)
                        }
                        .glassButton(tint: c.green)
                        .controlSize(.regular)
                    } else {
                        Button {
                            focus = nil
                            model.markDone(s.key, next: next?.key)
                        } label: {
                            Label("Mark Done", systemImage: "checkmark")
                                .lineLimit(1)
                        }
                        .glassButton(prominent: true, tint: Theme.blue)
                        .controlSize(.regular)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.top, 2)
                .padding(.bottom, 8)
            }
            Form {
                ForEach(s.groups) { g in
                    Section {
                        ForEach(Array(g.rows.enumerated()), id: \.offset) { _, r in row(r) }
                    } header: {
                        if let t = g.title { Text(t) }
                    } footer: {
                        if let f = g.footer { Text(f) }
                    }
                    .listRowBackground(c.card)
                }
                if !model.showsDone {
                    Section {
                        HStack(spacing: 12) {
                            if let p = prev {
                                Button { focus = nil; model.go(p.key) } label: { Label(p.title, systemImage: "chevron.left").lineLimit(1) }
                                    .glassButton()
                            }
                            Spacer(minLength: 0)
                            if let n = next {
                                Button { focus = nil; model.go(n.key) } label: {
                                    HStack(spacing: 6) { Text("Next: " + n.title).lineLimit(1); Image(systemName: "chevron.right") }
                                }
                                .glassButton(prominent: true)
                            }
                        }
                        .font(.body.weight(.semibold))
                        .controlSize(.large)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .clearOfTabBar()
            .id(s.key)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private func row(_ r: BriefRow) -> some View {
        switch r {
        case let .text(path, label, placeholder, caps, keyboard, unit, norm, _):
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(label).foregroundStyle(c.text)
                    Spacer(minLength: 16)
                    TextField(placeholder, text: model.text(path))
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(caps)
                        .autocorrectionDisabled()   // names, codes, numbers: never autocorrected
                        .keyboardType(keyboard)
                        .foregroundStyle(c.blue)
                        .monospacedDigit()
                        .focused($focus, equals: path)
                        .onSubmit { if norm != .none { model.commit(path, norm) } }
                        .onAppear { if norm != .none { norms[path] = norm } }
                    if let unit { Text(unit).foregroundStyle(c.muted) }
                }
                if norm == .lat || norm == .lon, focus == path || model.help[path] != nil {
                    let h = model.help[path] ?? Coord.help(model.doc.string(path), isLat: norm == .lat)
                    Text(h.text).font(.caption).foregroundStyle(h.error ? .red : c.muted)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        case let .area(path, label, limit):
            VStack(alignment: .leading, spacing: 6) {
                Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(c.muted)
                TextField("", text: model.text(path), axis: .vertical)
                    .lineLimit(2...10)
                    .foregroundStyle(c.text)
                    .focused($focus, equals: path)
                if let limit {
                    let n = model.doc.string(path).count
                    Text("\(n) / \(limit)").font(.caption2.monospacedDigit())
                        .foregroundStyle(n > limit ? .red : c.muted)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(.vertical, 4)
        case let .choice(path, label, options):
            VStack(alignment: .leading, spacing: 8) {
                Text(label).foregroundStyle(c.text)
                FlowLayout(spacing: 8) {
                    ForEach(options, id: \.self) { o in
                        let on = model.doc.string(path) == o
                        Button { model.set(path, on ? "" : o) } label: {
                            Text(o).font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(Capsule().fill(on ? c.blue : c.blueSoft))
                                .foregroundStyle(on ? .white : c.blue)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.vertical, 4)
        case let .select(path, label, options, _):
            Picker(label, selection: model.text(path)) {
                Text("Not set").tag("")
                ForEach(options, id: \.self) { Text($0.label).tag($0.key) }
            }
            .pickerStyle(.menu)
            .foregroundStyle(c.text)
        case let .toggle(path, label):
            Toggle(label, isOn: model.flag(path)).foregroundStyle(c.text)
        case let .chips(path, label, options):
            VStack(alignment: .leading, spacing: 8) {
                if !label.isEmpty { Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(c.muted) }
                FlowLayout(spacing: 8) {
                    ForEach(options, id: \.self) { o in
                        let key = path + "." + o.key
                        let on = model.doc.bool(key)
                        Button { model.set(key, !on) } label: {
                            HStack(spacing: 5) {
                                if on { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
                                Text(o.label)
                            }
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Capsule().fill(on ? c.blue : c.blueSoft))
                            .foregroundStyle(on ? .white : c.blue)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.vertical, 4)
        case let .info(label, value):
            HStack {
                Text(label).foregroundStyle(c.text)
                Spacer()
                Text(value).foregroundStyle(c.muted).monospacedDigit().textSelection(.enabled)
            }
        case let .button(label, icon, action, arg, destructive):
            Button(role: destructive ? .destructive : nil) {
                focus = nil
                if action == "del-log" { confirmDelete = true } else { model.action(action, arg) }
            } label: { Label(label, systemImage: icon) }
        case let .timeRow(key, label):
            let tPath = "times.\(key).time", hPath = "times.\(key).hobbs"
            HStack(spacing: 12) {
                Text(label).foregroundStyle(c.text).frame(maxWidth: .infinity, alignment: .leading)
                TextField("HHMM", text: model.text(tPath))
                    .keyboardType(.numberPad).monospacedDigit().multilineTextAlignment(.trailing)
                    .foregroundStyle(c.blue).frame(width: 64)
                    .focused($focus, equals: tPath)
                    .onAppear { norms[tPath] = .time }
                Text("Z").foregroundStyle(c.muted)
                Button("Now") { focus = nil; model.set(tPath, Zulu.now()) }
                    .glassButton().controlSize(.small)
                MeterField(label: label + " Hobbs", value: model.doc.string(hPath), suggestion: "", compact: true) { focus = nil; model.set(hPath, $0) }
            }
        case let .meter(path, label, suggestion):
            HStack {
                Text(label).foregroundStyle(c.text)
                Spacer(minLength: 16)
                MeterField(label: label, value: model.doc.string(path), suggestion: suggestion) { focus = nil; model.set(path, $0) }
            }
        case let .stamp(path, label, placeholder, kind):
            HStack {
                Text(label).foregroundStyle(c.text)
                Spacer(minLength: 16)
                TextField(placeholder, text: model.text(path))
                    .multilineTextAlignment(.trailing).monospacedDigit()
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    .foregroundStyle(c.blue)
                    .focused($focus, equals: path)
                Button("Now") { focus = nil; model.set(path, kind == "time" ? Zulu.now() : Zulu.dateTime()) }
                    .glassButton().controlSize(.small)
            }
        case let .buttons(items):
            FlowLayout(spacing: 8) {
                ForEach(items.indices, id: \.self) { i in
                    let it = items[i]
                    Button { focus = nil; model.action(it.action, it.arg) } label: {
                        Text(it.label).font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(Capsule().fill(c.blueSoft))
                            .foregroundStyle(c.blue)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder private var toastView: some View {
        if let t = model.toast {
            HStack(spacing: 14) {
                Text(t.text).font(.subheadline.weight(.semibold))
                if let action = t.action {
                    Button(action) { model.toastTapped() }.font(.subheadline.weight(.bold))
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 11)
            .glass(in: Capsule())
            .shadow(color: .black.opacity(0.18), radius: 12, y: 5)
            .padding(.bottom, 22)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
