import UIKit
import PDFKit

/* The PDFs: the two-page mission log (with continuation pages and the SAR
   results worksheet) laid out as before, and the CAP's own CAPF 104 filled
   in. Drawn with UIKit's PDF renderer in points, from the top left, as the
   page's jsPDF code was. */

// MARK: - A small jsPDF-like drawing kit

final class PdfCanvas {
    let W: CGFloat = 612, H: CGFloat = 792
    private let ctx: UIGraphicsPDFRendererContext
    var bold = false
    var size: CGFloat = 8
    var color = UIColor.black
    var lineColor = UIColor(white: 0.67, alpha: 1)
    var lineWidth: CGFloat = 0.5

    init(_ ctx: UIGraphicsPDFRendererContext) { self.ctx = ctx }

    var font: UIFont { UIFont(name: bold ? "Helvetica-Bold" : "Helvetica", size: size) ?? .systemFont(ofSize: size) }
    func page() { ctx.beginPage() }
    func set(_ bold: Bool, _ size: CGFloat, _ grey: CGFloat = 0) { self.bold = bold; self.size = size; color = UIColor(white: grey, alpha: 1) }

    /// Text at a baseline, as jsPDF places it.
    func text(_ s: String, _ x: CGFloat, _ y: CGFloat, right: Bool = false) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let str = s as NSString
        let w = str.size(withAttributes: attrs).width
        str.draw(at: CGPoint(x: right ? x - w : x, y: y - font.ascender), withAttributes: attrs)
    }
    func lines(_ ls: [String], _ x: CGFloat, _ y: CGFloat, leading: CGFloat? = nil) {
        let lh = leading ?? size * 1.15
        for (i, l) in ls.enumerated() { text(l, x, y + CGFloat(i) * lh) }
    }
    func width(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: [.font: font]).width }

    /// Text broken into lines no wider than `width`, at words (as splitTextToSize).
    func split(_ s: String, _ width: CGFloat) -> [String] {
        var out: [String] = []
        for para in s.components(separatedBy: "\n") {
            var line = ""
            for word in para.split(separator: " ", omittingEmptySubsequences: false).map(String.init) {
                let next = line.isEmpty ? word : line + " " + word
                if !line.isEmpty && self.width(next) > width { out.append(line); line = word } else { line = next }
                while self.width(line) > width && line.count > 1 {
                    var cut = line
                    while self.width(cut) > width && cut.count > 1 { cut.removeLast() }
                    out.append(cut); line = String(line.dropFirst(cut.count))
                }
            }
            out.append(line)
        }
        return out
    }

    func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, fill: UIColor? = nil, stroke: Bool = true) {
        let r = CGRect(x: x, y: y, width: w, height: h)
        if let fill { fill.setFill(); ctx.cgContext.fill(r) }
        if stroke { lineColor.setStroke(); ctx.cgContext.setLineWidth(lineWidth); ctx.cgContext.stroke(r) }
    }
    func line(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
        let g = ctx.cgContext
        lineColor.setStroke(); g.setLineWidth(lineWidth)
        g.move(to: CGPoint(x: x1, y: y1)); g.addLine(to: CGPoint(x: x2, y: y2)); g.strokePath()
    }
    func image(_ img: UIImage, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { img.draw(in: CGRect(x: x, y: y, width: w, height: h)) }

    struct Column { var width: CGFloat; var center = false; var bold = false; var grey = false; var size: CGFloat? = nil; var minHeight: CGFloat = 0 }

    /// A grid table: a grey head (repeated on each page), rows wrapping their
    /// text, a new page when a row will not fit. Returns where it ends.
    @discardableResult
    func table(y startY: CGFloat, left: CGFloat, head: [String]?, body: [[String]], columns: [Column], fontSize: CGFloat, padding: CGFloat,
               headSize: CGFloat = 6.2, bottom: CGFloat = 40, newPage: () -> CGFloat) -> CGFloat {
        var y = startY
        func drawHead() {
            guard let head else { return }
            set(true, headSize)
            let h = headSize * 1.15 + padding * 2
            var x = left
            for (i, c) in columns.enumerated() {
                lineColor = UIColor(white: 0.59, alpha: 1); lineWidth = 0.4
                rect(x, y, c.width, h, fill: UIColor(white: 0.92, alpha: 1))
                let t = i < head.count ? head[i] : ""
                text(t, c.center ? x + c.width / 2 - width(t) / 2 : x + padding, y + padding + headSize * 0.9)
                x += c.width
            }
            y += h
        }
        drawHead()
        for row in body {
            var cellLines: [[String]] = []
            var rowH: CGFloat = 0
            for (i, c) in columns.enumerated() {
                set(c.bold, c.size ?? fontSize)
                let ls = split(i < row.count ? row[i] : "", c.width - padding * 2)
                cellLines.append(ls)
                rowH = max(rowH, CGFloat(ls.count) * (c.size ?? fontSize) * 1.15 + padding * 2, c.minHeight)
            }
            if y + rowH > H - bottom { y = newPage(); drawHead() }
            var x = left
            for (i, c) in columns.enumerated() {
                lineColor = UIColor(white: 0.59, alpha: 1); lineWidth = 0.4
                rect(x, y, c.width, rowH)
                set(c.bold, c.size ?? fontSize, c.grey ? 0.33 : 0)
                for (k, l) in cellLines[i].enumerated() {
                    let ly = y + padding + (c.size ?? fontSize) * 0.9 + CGFloat(k) * (c.size ?? fontSize) * 1.15
                    text(l, c.center ? x + c.width / 2 - width(l) / 2 : x + padding, ly)
                }
                x += c.width
            }
            y += rowH
        }
        return y
    }
}

// MARK: - The mission log

enum MissionPdf {
    static func coord(_ lat: String, _ lon: String) -> String {
        guard let a = Coord.parse(lat, isLat: true), let b = Coord.parse(lon, isLat: false) else { return "" }
        return Coord.format(a, isLat: true) + " / " + Coord.format(b, isLat: false)
    }

    static func header(_ p: PdfCanvas, _ title: String, _ subtitle: String, _ right: [String]) {
        let M: CGFloat = 36
        p.set(true, 17); p.text(title, M, 46)
        p.set(false, 7, 0.33); p.text(subtitle.uppercased(), M, 59)
        p.set(false, 8)
        for (i, l) in right.enumerated() { p.text(l, p.W - M, 38 + CGFloat(i) * 11, right: true) }
        p.lineColor = .black; p.lineWidth = 1.6
        p.line(M, 76, p.W - M, 76)
    }

    static func footer(_ p: PdfCanvas, _ left: String, _ right: String) {
        p.set(false, 6.5, 0.39)
        p.text(left, 36, p.H - 22)
        p.text(right, p.W - 36, p.H - 22, right: true)
    }

    static func build(_ log: Sortie) -> Data {
        let app = AppState.shared
        let m = app.mission(log.missionId) ?? [:]
        let t = log.totals
        let printed = Zulu.dateTime()
        let mission = Util.trimmed(m["number"]).isEmpty ? "Untitled mission" : Util.trimmed(m["number"])
        let sortie = log.s("sortie").isEmpty ? "-" : log.s("sortie")
        let aircraft = log.s("aircraft").isEmpty ? "No tail" : log.s("aircraft")
        let M: CGFloat = 36
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        return renderer.pdfData { ctx in
            let p = PdfCanvas(ctx)
            let CW = p.W - M * 2
            p.page()
            header(p, "Observer Mission Log", "Sortie record", ["Printed " + printed, "Entries \(log.entries.count)"])
            var y: CGFloat = 86
            let meta: [(String, String)] = [
                ("Mission / symbol", mission + (Util.trimmed(m["symbol"]).isEmpty ? "" : " / " + Util.trimmed(m["symbol"]))), ("Sortie", sortie),
                ("Sortie type", log.s("sortieType")), ("Tail No.", aircraft),
                ("Call sign", log.s("callsign")), ("Dep. / Dest.", [log.s("depAirport"), log.s("destAirport")].filter { !$0.isEmpty }.joined(separator: " - ")),
                ("Sectional", log.s("sectional")), ("Grid", log.s("grid")),
                ("Altitude", log.s("altitude")), ("Airspeed", log.s("airspeed")), ("Entry point", coord(log.s("entry.lat"), log.s("entry.lon"))),
                ("Exit point", coord(log.s("exit.lat"), log.s("exit.lon"))),
                ("Main radio", log.s("radio.main")), ("Guard radio", log.s("radio.guard")), ("ATIS / AWOS", log.s("radio.atis")), ("CTAF", log.s("radio.ctaf"))]
            let cellW = CW / 4, cellH: CGFloat = 31
            for (i, item) in meta.enumerated() {
                let x = M + CGFloat(i % 4) * cellW, top = y + CGFloat(i / 4) * cellH
                p.lineColor = UIColor(white: 0.67, alpha: 1); p.lineWidth = 0.5
                p.rect(x, top, cellW, cellH)
                p.set(true, 6, 0.33); p.text(item.0.uppercased(), x + 4, top + 8)
                p.set(false, item.1.count > 24 ? 7.4 : 8.2)
                p.lines(Array(p.split(item.1, cellW - 8).prefix(2)), x + 4, top + 17)
            }
            y += cellH * 4 + 9

            // crew: two people a line
            let crew = log.crewInOrder.filter { !Util.trimmed($0["name"]).isEmpty || !Util.trimmed($0["capid"]).isEmpty }
            var crewRows: [[String]] = []
            var i = 0
            while i < max(crew.count, 2) {
                var row: [String] = []
                for k in [i, i + 1] {
                    if k < crew.count { row += [Util.str(crew[k]["role"]), Util.trimmed(crew[k]["name"]), Util.trimmed(crew[k]["capid"])] } else { row += ["", "", ""] }
                }
                crewRows.append(row)
                i += 2
            }
            p.set(true, 7); p.text("CREW", M, y + 7)
            let newPage1: () -> CGFloat = { p.page(); header(p, "Observer Mission Log (continued)", mission + " · Sortie " + sortie, ["Printed " + printed]); return 88 }
            y = p.table(y: y + 11, left: M, head: ["ROLE", "NAME", "CAPID", "ROLE", "NAME", "CAPID"], body: crewRows,
                        columns: [.init(width: 34, center: true, bold: true), .init(width: CW / 2 - 96), .init(width: 62, center: true),
                                  .init(width: 34, center: true, bold: true), .init(width: CW / 2 - 96), .init(width: 62, center: true)],
                        fontSize: 7.6, padding: 2.4, newPage: newPage1) + 9

            // times and totals
            p.set(true, 7); p.text("TIMES", M, y + 7); p.text("TOTALS", 350, y + 7)
            let leftW: CGFloat = 300, rowH: CGFloat = 15, top = y + 13
            p.lineColor = UIColor(white: 0.59, alpha: 1)
            p.rect(M, top, leftW, rowH, fill: UIColor(white: 0.92, alpha: 1))
            p.line(M + 150, top, M + 150, top + rowH); p.line(M + 215, top, M + 215, top + rowH)
            p.set(true, 6.2); p.text("EVENT", M + 4, top + 10); p.text("TIME (Z)", M + 156, top + 10); p.text("HOBBS", M + 221, top + 10)
            for (k, def) in Lists.timeDefs.enumerated() {
                let rt = top + rowH * CGFloat(k + 1)
                p.lineColor = UIColor(white: 0.67, alpha: 1)
                p.rect(M, rt, leftW, rowH); p.line(M + 150, rt, M + 150, rt + rowH); p.line(M + 215, rt, M + 215, rt + rowH)
                p.set(true, 7.4); p.text(def.label, M + 4, rt + 10)
                p.set(false, 7.4)
                p.text(log.time(def.key).isEmpty ? "" : log.time(def.key) + "Z", M + 156, rt + 10)
                p.text(log.hobbs(def.key), M + 221, rt + 10)
            }
            let totals: [(String, String)] = [("Flight time", Zulu.duration(t.flight)), ("ATA - ATD", Zulu.duration(t.engine)),
                ("Total tach", t.tach.map { Util.decimal($0) } ?? "-"), ("Hobbs used", t.hobbs.map { Util.decimal($0) } ?? "-")]
            let tx: CGFloat = 350, tc = (p.W - M - tx) / 2, th: CGFloat = 30
            for (k, item) in totals.enumerated() {
                let x = tx + CGFloat(k % 2) * tc, ty = top + CGFloat(k / 2) * th
                p.lineColor = UIColor(white: 0.67, alpha: 1); p.rect(x, ty, tc, th)
                p.set(true, 5.8, 0.33); p.text(item.0.uppercased(), x + 4, ty + 8)
                p.set(true, 12); p.text(item.1, x + 4, ty + 21)
            }
            p.set(false, 6.8, 0.33)
            p.text("Tach start " + (log.s("times.tachStart").isEmpty ? "________" : log.s("times.tachStart")) + "  ·  Tach end " + (log.s("times.tachEnd").isEmpty ? "________" : log.s("times.tachEnd")), tx, top + th * 2 + 10)
            y = max(top + rowH * 7, top + th * 2 + 16) + 10

            // the sortie log
            p.set(true, 7); p.text("SORTIE LOG", M, y + 7)
            var logRows = log.entries.map { e -> [String] in
                [Util.str(e["time"]).isEmpty ? "" : Util.str(e["time"]) + "Z", Util.str(e["hobbs"]),
                 Coord.parse(Util.str(e["lat"]), isLat: true).map { Coord.format($0, isLat: true) } ?? "",
                 Coord.parse(Util.str(e["lon"]), isLat: false).map { Coord.format($0, isLat: false) } ?? "",
                 Util.str(e["event"]), Util.str(e["note"])]
            }
            while logRows.count < 10 { logRows.append(["", "", "", "", "", ""]) }
            y = p.table(y: y + 12, left: M, head: ["TIME", "HOBBS", "LATITUDE N", "LONGITUDE W", "EVENT", "REMARKS"], body: logRows,
                        columns: [.init(width: 48, center: true), .init(width: 52, center: true), .init(width: 88), .init(width: 92), .init(width: 100), .init(width: 160)],
                        fontSize: 7, padding: 2.6, newPage: newPage1) + 9

            // OPS checks
            p.set(true, 7); p.text("OPS STATUS CHECKS", M, y + 7)
            var opsRows = log.list("ops").enumerated().map { k, op -> [String] in
                ["\(k + 1)", Util.str(op["time"]).isEmpty ? "" : Util.str(op["time"]) + "Z", Util.str(op["hobbs"]), Util.str(op["fuel"]),
                 Util.str(op["altimeter"]), (op["normal"] as? Bool ?? true) ? "Normal" : "Flagged"]
            }
            while opsRows.count < 3 { opsRows.append(["", "", "", "", "", ""]) }
            p.table(y: y + 12, left: M, head: ["#", "TIME", "HOBBS", "FUEL", "ALTIMETER", "STATUS"], body: opsRows,
                    columns: [.init(width: 30, center: true), .init(width: 60, center: true), .init(width: 60, center: true), .init(width: 140),
                              .init(width: 80, center: true), .init(width: 170, center: true)],
                    fontSize: 7, padding: 2.6, newPage: newPage1)
            footer(p, "Observer Mission Log · \(mission) · Sortie \(sortie)", "Sortie record")

            // page 2: notes, sketches, observations, certification
            let cont: () -> CGFloat = { p.page(); header(p, "Notes & Observations (continued)", mission + " · Sortie " + sortie, ["Printed " + printed]); return 88 }
            p.page()
            header(p, "Notes & Observations", "\(mission) · Sortie \(sortie) · \(aircraft)", ["Printed " + printed])
            var ny: CGFloat = 88
            let wmirs = Reports.wmirs(log)
            if !wmirs.isEmpty {
                p.set(true, 7); p.text("WMIRS BRIEF & DEBRIEF", M, ny + 6)
                ny += 13
                let labelW: CGFloat = 112
                for (label, value) in wmirs {
                    p.set(false, 8.2)
                    let ls = p.split(value, CW - labelW - 10)
                    let h = max(14, CGFloat(ls.count) * 9.4 + 5)
                    if ny + h > p.H - 50 { p.page(); header(p, "Notes & Observations", "\(mission) · Sortie \(sortie) · \(aircraft)", ["Printed " + printed]); ny = 88 }
                    p.lineColor = UIColor(white: 0.67, alpha: 1); p.lineWidth = 0.5; p.rect(M, ny, CW, h)
                    p.set(true, 6.4, 0.33); p.text(label.uppercased(), M + 4, ny + 9)
                    p.set(false, 8.2); p.lines(ls, M + labelW, ny + 9.5, leading: 9.4)
                    ny += h
                }
                ny += 10
            }
            p.set(true, 7); p.text("NOTES / SKETCHES", M, ny + 6)
            ny += 13
            p.set(false, 8.4)
            let noteLines = log.s("notes").isEmpty ? [] : p.split(log.s("notes"), CW - 10)
            let noteH = max(46, min(160, CGFloat(noteLines.count) * 9.6 + 12))
            p.lineColor = UIColor(white: 0.67, alpha: 1); p.rect(M, ny, CW, noteH)
            p.set(false, 8.4); p.lines(Array(noteLines.prefix(Int((noteH - 9) / 9.6))), M + 5, ny + 8 + 8.4 * 0.9 - 8, leading: 9.6)
            ny += noteH + 8
            // every sketch page with something on it, each at its own shape
            for page in log.list("sketches") {
                let bg = Util.str(page["bg"])
                guard let img = Photos.image(Util.str(page["image"])),
                      !Util.str(page["ink"]).isEmpty || bg == "image" || ChartLayer(rawValue: bg) != nil || !Util.str(page["pk"]).isEmpty else { continue }
                let ratio = (Util.num(page["h"]) ?? 1250) / (Util.num(page["w"]) ?? 1000)
                var sh = min(300, 190 * ratio), sw = sh / ratio
                if ny + sh > 460 { sh = min(240, 160 * ratio); sw = sh / ratio }
                if ny + sh > p.H - 40 { ny = cont() }
                let sx = (p.W - sw) / 2
                p.image(img, sx, ny, sw, sh)
                p.lineColor = UIColor(white: 0.67, alpha: 1); p.rect(sx - 2, ny - 2, sw + 4, sh + 4)
                ny += sh + 10
            }
            p.set(true, 7); p.text("OBSERVATIONS", M, ny + 6)
            ny += 13
            let obs = log.observations
            for k in 0..<max(4, obs.count) {
                let o = k < obs.count ? obs[k] : nil
                let time = o.map { Util.str($0["time"]).isEmpty ? "______Z" : Util.str($0["time"]) + "Z" } ?? "______Z"
                let hobbs = o.map { Util.str($0["hobbs"]).isEmpty ? "______" : Util.str($0["hobbs"]) } ?? "______"
                let coords = o.map { let c = coord(Util.str($0["lat"]), Util.str($0["lon"])); return c.isEmpty ? "______ N  /  ______ W" : c } ?? "______ N  /  ______ W"
                let head = "Obs \(k + 1)    Time \(time)    Hobbs \(hobbs)    \(coords)"
                p.set(false, 8.4)
                let body = o.map { Util.str($0["text"]) } ?? ""
                let bodyLines = body.isEmpty ? [] : p.split(body, CW - 10)
                let photos = ((o?["photos"] as? [JSON]) ?? []).prefix(6).compactMap { ph -> (UIImage, JSON)? in Photos.image(Util.str(ph["data"])).map { ($0, ph) } }
                let photoH: CGFloat = 52, gap: CGFloat = 5
                let rows = (photos.count + 2) / 3
                let photoArea = rows > 0 ? CGFloat(rows) * (photoH + gap) + 4 : 0
                let boxH = max(32, 17 + CGFloat(bodyLines.count) * 9.2 + 4 + photoArea)
                if ny + boxH > p.H - 40 { ny = cont() }
                p.lineColor = UIColor(white: 0.67, alpha: 1)
                p.rect(M, ny, CW, 15, fill: UIColor(white: 0.95, alpha: 1), stroke: false)
                p.rect(M, ny, CW, boxH)
                p.set(true, 6.8); p.text(head, M + 4, ny + 10)
                p.set(false, 8.4); p.lines(bodyLines, M + 5, ny + 22, leading: 9.2)
                var px = M + 5, py = ny + 17 + CGFloat(bodyLines.count) * 9.2 + 6
                for (pi, ph) in photos.enumerated() {
                    let w = Util.num(ph.1["w"]), h = Util.num(ph.1["h"])
                    var pw = w != nil && h != nil && h! > 0 ? photoH * CGFloat(w! / h!) : photoH * 1.33
                    if pw > 84 { pw = 84 }
                    if pi > 0 && pi % 3 == 0 { px = M + 5; py += photoH + gap }
                    p.image(ph.0, px, py, pw, photoH)
                    p.rect(px, py, pw, photoH)
                    px += pw + gap
                }
                ny += boxH + 5
            }
            if ny + 82 > p.H - 30 { p.page(); header(p, "Certification", mission + " · Sortie " + sortie, ["Printed " + printed]); ny = 88 }
            ny += 2
            p.set(true, 7); p.text("CERTIFICATION", M, ny + 6)
            ny += 14
            if let sig = Photos.image(log.s("signoff.signature")) { p.image(SignatureInk.onWhite(sig), M, ny, 180, 43) }
            p.lineColor = UIColor(white: 0.24, alpha: 1); p.lineWidth = 0.7
            p.line(M, ny + 50, M + 200, ny + 50); p.line(M + 220, ny + 50, M + 366, ny + 50)
            p.line(M + 376, ny + 50, M + 446, ny + 50); p.line(M + 456, ny + 50, p.W - M, ny + 50)
            p.set(false, 8.5)
            if !log.s("signoff.name").isEmpty { p.text(log.s("signoff.name"), M + 220, ny + 38) }
            if !log.s("signoff.capid").isEmpty { p.text(log.s("signoff.capid"), M + 376, ny + 38) }
            p.text(log.s("signoff.dateTime").isEmpty ? printed : log.s("signoff.dateTime"), M + 456, ny + 38)
            p.set(true, 6, 0.33)
            p.text("SIGNATURE", M, ny + 59); p.text("PRINTED NAME", M + 220, ny + 59); p.text("CAPID", M + 376, ny + 59); p.text("DATE TIME (DDhhmmZ MMM YY)", M + 456, ny + 59)
            footer(p, "Observer Mission Log · \(mission) · Sortie \(sortie)", "Notes & observations")

            // the SAR results worksheet (CAPF 104a), when anything was entered
            if AppState.filled(log.doc.value("sar"), Blank.sar()) {
                let r = Reports.sar(log, mission: m)
                p.page()
                header(p, "SAR Results Worksheet", "CAPF 104a · \(mission) · Sortie \(sortie) · \(aircraft)", ["Printed " + printed])
                let sarPage: () -> CGFloat = {
                    footer(p, "Observer Mission Log · \(mission) · Sortie \(sortie)", "SAR results worksheet")
                    p.page(); return 40
                }
                let label = PdfCanvas.Column(width: 104, bold: true, grey: true, size: 7)
                var sy: CGFloat = 88
                p.set(true, 7); p.text("MISSION DATA", M, sy + 6)
                var metaRows: [[String]] = []
                for k in stride(from: 0, to: r.meta.count, by: 2) {
                    metaRows.append([r.meta[k].0, r.meta[k].1, k + 1 < r.meta.count ? r.meta[k + 1].0 : "", k + 1 < r.meta.count ? r.meta[k + 1].1 : ""])
                }
                sy = p.table(y: sy + 12, left: M, head: nil, body: metaRows, columns: [label, .init(width: CW / 2 - 104), label, .init(width: CW / 2 - 104)],
                             fontSize: 8, padding: 3.2, newPage: sarPage)
                p.set(true, 7); p.text("SEARCH AREA", M, sy + 16)
                var wide = label; wide.width = 150
                sy = p.table(y: sy + 22, left: M, head: ["CORNER", "LATITUDE", "LONGITUDE"], body: r.corners,
                             columns: [wide, .init(width: (CW - 150) / 2), .init(width: (CW - 150) / 2)], fontSize: 8, padding: 3.2, newPage: sarPage)
                p.set(true, 7); p.text("SORTIE SEARCH PLAN VERSUS ACTUAL", M, sy + 16)
                sy = p.table(y: sy + 22, left: M, head: ["VARIABLE", "PLANNED", "ACTUAL"], body: r.rows,
                             columns: [wide, .init(width: (CW - 150) / 2), .init(width: (CW - 150) / 2)], fontSize: 8, padding: 3.2, newPage: sarPage)
                p.set(true, 7); p.text("CREW REMARKS & NOTES", M, sy + 16)
                p.table(y: sy + 22, left: M, head: nil, body: [[r.comments.isEmpty ? " " : r.comments]],
                        columns: [.init(width: CW, minHeight: 54)], fontSize: 8, padding: 3.2, newPage: sarPage)
                footer(p, "Observer Mission Log · \(mission) · Sortie \(sortie)", "SAR results worksheet")
            }
        }
    }

    static func share() {
        guard let log = AppState.shared.activeSortie else { Toaster.shared.show("Open a sortie first"); return }
        Share.file(Share.name("pdf"), build(log))
    }
}

// MARK: - The reports shared by the PDF

enum Reports {
    /// The WMIRS brief and debrief fields as label/value rows; empty ones left out.
    static func wmirs(_ log: Sortie) -> [(String, String)] {
        let s = { (p: String) in log.s(p).trimmingCharacters(in: .whitespacesAndNewlines) }
        let b = { (p: String) in (log.doc.value(p) as? Bool) ?? false }
        let who = { (n: String, c: String) in [s(n), s(c).isEmpty ? "" : "CAPID " + s(c)].filter { !$0.isEmpty }.joined(separator: ", ") }
        let quals = log.list("crew").compactMap { m -> String? in
            let role = Util.str(m["role"])
            let list = (role == "MP" ? Lists.qualsPilot : Lists.qualsCrew).filter { ((m["quals"] as? JSON)?[$0] as? Bool) ?? false }
            guard !list.isEmpty else { return nil }
            return (Util.trimmed(m["name"]).isEmpty ? role : Util.trimmed(m["name"])) + ": " + list.joined(separator: ", ")
        }.joined(separator: "; ")
        let equipmentLabels = BriefCatalog.equipment
        let equipment = equipmentLabels.filter { b("aircraftInfo.equipment." + $0.key) }
            .map { $0.key == "other" && !s("aircraftInfo.equipmentOther").isEmpty ? "Other: " + s("aircraftInfo.equipmentOther") : $0.label }.joined(separator: ", ")
        let attachments = Lists.debriefAttachments.filter { b("debrief.attachments." + $0.0) }
            .map { $0.0 == "other" && !s("debrief.attachmentsOther").isEmpty ? "Other: " + s("debrief.attachmentsOther") : $0.1 }.joined(separator: ", ")
        let fp = [b("brief.fpRequired") ? "Required" : "", b("brief.fpFiled") ? "Filed" : "", b("brief.fpOpened") ? "Opened" : "", b("debrief.flightPlanClosed") ? "Closed" : ""].filter { !$0.isEmpty }.joined(separator: ", ")
        let risk = [s("brief.riskLevel"), b("brief.ormComplete") ? "ORM matrix complete" : "", b("brief.riskApproval") ? "Risk assessment approved" : ""].filter { !$0.isEmpty }.joined(separator: ", ")
        let money = s("debrief.fuelCost").isEmpty ? "" : "$" + s("debrief.fuelCost").replacingOccurrences(of: "^\\$", with: "", options: .regularExpression)
        let reason = s("debrief.reason") == "Other" ? (s("debrief.reasonOther").isEmpty ? "Other" : s("debrief.reasonOther")) : [s("debrief.reason"), s("debrief.reasonOther")].filter { !$0.isEmpty }.joined(separator: " - ")
        let eff = s("debrief.effectiveness")
        let aircraft = [s("aircraftInfo.type"), s("aircraftInfo.color"), s("aircraftInfo.tas").isEmpty ? "" : s("aircraftInfo.tas") + " kt TAS",
                        s("aircraftInfo.fuelHours").isEmpty ? "" : s("aircraftInfo.fuelHours") + " h fuel",
                        s("aircraftInfo.homeBase").isEmpty ? "" : "Home " + s("aircraftInfo.homeBase"), s("aircraftInfo.owner")].filter { !$0.isEmpty }.joined(separator: ", ")
        var rows: [(String, String)] = [
            ("Sortie objective", s("brief.objective")), ("Area of operations", s("brief.areaOfOps")),
            ("ETD (Z) / ETE", [Zulu.valid(s("brief.etd")) ? s("brief.etd") + "Z" : "", s("brief.ete")].filter { !$0.isEmpty }.joined(separator: " / ")),
            ("Crew qualifications", quals), ("Crew contact", s("crewContact")), ("Aircraft", aircraft), ("Equipment", equipment),
            ("Base telephone", s("brief.basePhone")), ("Radio checks & contacts", s("brief.radioChecks")),
            ("Sortie objectives", s("objectives")), ("Sortie deliverables", s("deliverables")), ("Actions to be taken", s("brief.actions")),
            ("Route of flight", s("route")), ("Altitude restrictions", s("brief.altitudeRestrictions")), ("Airspeed restrictions", s("brief.airspeedRestrictions")),
            ("Aircraft Separation (Adjoining Areas)", s("brief.separation")), ("Emergency / Alternate Fields", s("brief.alternates")),
            ("Military Low Altitude Training Routes", s("brief.mtrs")), ("Hazards To Flight", s("brief.hazards")),
            ("Other aircraft in area", s("brief.otherAircraft")), ("Ground teams in area", s("brief.groundTeams"))]
        for (k, label) in [("currentLocal", "Current Local"), ("currentEnroute", "Current Enroute"), ("currentArea", "Current Area of Operations"),
                           ("forecastLocal", "Forecast Local"), ("forecastEnroute", "Forecast Enroute"), ("forecastArea", "Forecast Area of Operations")] {
            rows.append(("Weather: " + label, s("brief.weather." + k)))
        }
        rows += [("Flight plan", fp), ("Risk assessment", risk), ("Special instructions", s("brief.specialInstructions")),
                 ("Briefer", [who("brief.briefer", "brief.brieferCapid"), b("brief.phoneBriefing") ? "by phone" : ""].filter { !$0.isEmpty }.joined(separator: " · ")),
                 ("Flight release officer", who("brief.fro", "brief.froCapid")),
                 ("Fuel used (gal)", s("debrief.fuelGal")), ("Oil used (qt)", s("debrief.oilQt")), ("Fuel & oil cost", money),
                 ("Receipt #", s("debrief.receipt")), ("Wing paid", b("debrief.wingPaid") ? "Yes" : ""),
                 ("Summary", s("debrief.summary")), ("Results/Deliverables", s("debrief.results")), ("Weather conditions", s("debrief.weather")),
                 ("Remarks", s("debrief.remarks")), ("Sortie effectiveness", [eff, !eff.isEmpty && eff != "Successful" ? reason : ""].filter { !$0.isEmpty }.joined(separator: " - ")),
                 ("Attachments", attachments),
                 ("Debriefer", [who("debrief.debriefer", "debrief.debrieferCapid"), s("debrief.debriefedAt"), b("debrief.phoneDebrief") ? "by phone" : ""].filter { !$0.isEmpty }.joined(separator: " · "))]
        return rows.filter { !$0.1.isEmpty }
    }

    /// The SAR results worksheet as rows.
    static func sar(_ log: Sortie, mission: JSON) -> (meta: [(String, String)], corners: [[String]], rows: [[String]], comments: String) {
        let s = { (p: String) in log.s("sar." + p).trimmingCharacters(in: .whitespaces) }
        let cell = { (col: String, key: String) -> String in
            let v = s(col + "." + key)
            if v.isEmpty { return "" }
            if key == "pod", Double(v) != nil { return v + "%" }
            if key == "started" || key == "ended", Zulu.valid(v) { return v + "Z" }
            return v
        }
        let rated = { (k: String) in [s(k), s(k + "Score").isEmpty ? "" : "score " + s(k + "Score") + " of 5"].filter { !$0.isEmpty }.joined(separator: " - ") }
        let labels = ["pattern": "Search pattern", "visibility": "Search visibility (NM)", "altitude": "Search altitude (AGL)", "speed": "Search speed (knots)",
                      "spacing": "Track spacing (NM)", "terrain": "Terrain", "cover": "Cover", "turbulence": "Turbulence", "pod": "Probability of detection",
                      "toArea": "Time to search area", "started": "Time started search", "ended": "Time ended search", "inArea": "Time in search area",
                      "fromArea": "Time from search area", "total": "Total sortie time"]
        let norm = { (v: String, isLat: Bool) in Coord.parse(v, isLat: isLat).map { Coord.format($0, isLat: isLat) } ?? v }
        return (
            meta: [("Tracking number", s("tracking").isEmpty ? log.s("sortie") : s("tracking")), ("Mission number", Util.str(mission["number"])),
                   ("Mission date", Util.str(mission["date"])),
                   ("Reporting MO / MP / MS", [s("reporter"), s("reporterCapid").isEmpty ? "" : "CAPID " + s("reporterCapid")].filter { !$0.isEmpty }.joined(separator: " - ")),
                   ("Search area name", s("areaName")), ("Grid", log.s("grid")), ("Effectiveness", rated("effectiveness")), ("Visibility", rated("visibility"))],
            corners: [("nw", "Northwest"), ("ne", "Northeast"), ("sw", "Southwest"), ("se", "Southeast")].map { k, l in
                [l, norm(s("corners.\(k).lat"), true), norm(s("corners.\(k).lon"), false)] },
            rows: Lists.sarColumnKeys.map { [labels[$0] ?? $0, cell("planned", $0), cell("actual", $0)] },
            comments: s("comments"))
    }
}

// MARK: - The CAPF 104

enum Capf104 {
    static let picQuals = ["MP": "MP", "COM": "COM", "Trainee": "Trainee", "TMP": "undefined_5", "IFR": "undefined_6", "MFC": "MFC", "Night": "Night", "WS": "undefined_7", "LES": "undefined_8"]
    static let crew1Quals = ["MCP": "MCP", "COM": "COM_2", "MO": "MO", "HRO": "HRO", "MP": "MP_2", "IFR": "IFR", "MS": "MS", "LES": "LES", "TMP": "TMP",
                             "Night": "Night_2", "ADIS": "ADIS", "Trainee": "Trainee_2", "MFC": "MFC_2", "WS": "WS", "AP": "AP", "Other": "Other_3"]
    static let crewOrder = ["MS", "MO", "HRO", "WS", "ADIS", "LES", "AP", "Trainee", "Other"]
    static let equipment = ["aeronet": "AERONet", "capFm": "CAP FM Radio", "camera": "Digital Camera", "survivalKit": "Survival Kit", "satPhone": "Sat Phone",
                            "vor": "VOR", "dme": "DME", "autopilot": "Autopilot", "gps": "GPS", "flir": "FLIR", "becker": "Becker  Rho Theta DF",
                            "ltronics": "LTronics DF", "repeater": "Tactical Repeater", "lifeRaft": "Life Raft  Vests", "other": "undefined_63"]
    static let attachments = ["orm": "AIF ORM Matrix", "recon104b": "CAPF 104b Recon Summary", "ics214": "ICSF 214 Unit Log", "receipts": "Receipts",
                              "sar104a": "CAPF 104a SAR", "other": "Results Worksheet"]
    static let reasons = ["Weather": "Weather", "Aircraft Maintenance": "Aircraft Maintenance", "Equipment Failure": "Equipment Failure",
                          "Crew Unavailable": "Crew Unavailable", "Customer Cancellation": "Customer Cancellation", "Other": "undefined_4"]

    /// Every value the form takes, by its field name.
    static func values(_ log: Sortie) -> (text: [String: String], boxes: Set<String>) {
        let app = AppState.shared
        let m = app.mission(log.missionId) ?? [:]
        let s = { (p: String) in log.s(p).trimmingCharacters(in: .whitespacesAndNewlines) }
        let b = { (p: String) in (log.doc.value(p) as? Bool) ?? false }
        let t = log.totals
        let one = { (v: Double?) in v.map { Util.decimal($0) } ?? "" }
        let zulu = { (v: String) in Zulu.valid(v) ? v + "Z" : "" }
        let who = { (n: String, c: String) in [n, c].filter { !$0.isEmpty }.joined(separator: " · CAPID ") }
        let lines = { (parts: [String]) in parts.filter { !$0.isEmpty }.joined(separator: "\n") }
        var text: [String: String] = [
            "TRACKING NUMBER": s("sar.tracking").isEmpty ? s("sortie") : s("sar.tracking"), "Mission Number": Util.str(m["number"]),
            "Mission Name": Util.str(m["name"]), "Mission Symbol": Util.str(m["symbol"]), "Mission Date": Util.str(m["date"]),
            "Crew Contact Phone Email etc": s("crewContact"), "Tail Number": s("aircraft"), "Callsign": s("callsign"),
            "Type": s("aircraftInfo.type"), "TAS Knots": s("aircraftInfo.tas"), "ColorDescription": s("aircraftInfo.color"),
            "Fuel In Hours": s("aircraftInfo.fuelHours"), "Home Base": s("aircraftInfo.homeBase"), "Other_4": s("aircraftInfo.equipmentOther"),
            "Briefer Name  CAPID": who(s("brief.briefer"), s("brief.brieferCapid")), "Flight Release Officer Name  CAPID": who(s("brief.fro"), s("brief.froCapid")),
            "WMIRS Sortie": s("sortie"), "WMIRS Sortie Type": s("sortieType"), "WMIRS Sortie Objective": s("brief.objective"),
            "WMIRS Area of Operations": s("brief.areaOfOps"), "Dep Airport": s("depAirport"), "Dest Airport": s("destAirport"),
            "ETDz": zulu(s("brief.etd")), "ETE": s("brief.ete"), "Base Telephone": s("brief.basePhone"), "Base Callsign": s("radio.baseCallsign"),
            "Base": s("radio.baseFreq"), "AirGround": s("radio.airGround"), "AirAir": s("radio.airAir"),
            "Required Radio Checks  Contacts": s("brief.radioChecks"), "Other Aircraft in Area Location  Callsign": s("brief.otherAircraft"),
            "Ground Teams in Area Location  Callsign": s("brief.groundTeams"), "Sortie Objectives": s("objectives"),
            "Sortie Deliverables": s("deliverables"), "Actions To Be Taken on Objectives  Deliverables": s("brief.actions"), "Route Of Flight": s("route"),
            "Altitude Assignment  Restrictions": lines([s("altitude"), s("brief.altitudeRestrictions")]),
            "Airspeed Expected  Restrictions": lines([s("airspeed"), s("brief.airspeedRestrictions")]),
            "Aircraft Separation Adjoining Areas": s("brief.separation"), "Emergency  Alternate Fields": s("brief.alternates"),
            "Military Low Altitude Training Routes": s("brief.mtrs"), "Hazards To Flight": s("brief.hazards"),
            "Current Local": s("brief.weather.currentLocal"), "Current Enroute": s("brief.weather.currentEnroute"),
            "Current Area of Operations": s("brief.weather.currentArea"), "Forecast Local": s("brief.weather.forecastLocal"),
            "Forecast Enroute": s("brief.weather.forecastEnroute"), "Forecast Area of Operations": s("brief.weather.forecastArea"),
            "Special Instructions Including Risk Mitigation Procedures": s("brief.specialInstructions"), "CREW NOTESRow1": s("notes"),
            "ATD Z": zulu(log.time("engineStart")), "ATA Z": zulu(log.time("shutDown")), "Hobbs End": log.hobbs("shutDown"),
            "Hobbs Start": log.hobbs("engineStart"), "Tach End": s("times.tachEnd"), "Tach Start": s("times.tachStart"),
            "Hobbs ToFrom": one(t.hobbsToFrom), "Hobbs in Area": one(t.hobbsArea), "Hobbs Total": one(t.hobbs),
            "Fuel Used Gal": s("debrief.fuelGal"), "Oil Used Qt": s("debrief.oilQt"),
            "Fuel  Oil Cost": s("debrief.fuelCost").isEmpty ? "" : "$" + s("debrief.fuelCost").replacingOccurrences(of: "^\\$", with: "", options: .regularExpression),
            "Receipt": s("debrief.receipt"), "Summary": s("debrief.summary"), "ResultsDeliverables": s("debrief.results"),
            "Weather Conditions": s("debrief.weather"), "Remarks CAPF 104b Reconnaissance Summary ICSF 214 Unit Log Receipts": s("debrief.remarks"),
            "Other": s("debrief.reason") == "Other" ? s("debrief.reasonOther") : "", "Other_2": s("debrief.attachmentsOther"),
            "Debriefer Name  CAPID": who(s("debrief.debriefer"), s("debrief.debrieferCapid")), "Time  Date Debriefed": s("debrief.debriefedAt")]
        var boxes = Set<String>()
        let tick = { (name: String, on: Bool) in if on { boxes.insert(name) } }
        tick("Flight Plan Required", b("brief.fpRequired")); tick("Flight Plan Filed", b("brief.fpFiled")); tick("Flight Plan Opened", b("brief.fpOpened"))
        tick("Flight Plan Closed", b("debrief.flightPlanClosed")); tick("ORM Matrix Complete", b("brief.ormComplete")); tick("Risk Assessment Approval", b("brief.riskApproval"))
        for r in ["Low", "Moderate", "High"] { tick(r, s("brief.riskLevel") == r) }
        tick("Phone_2", b("brief.phoneBriefing")); tick("Phone", b("debrief.phoneDebrief"))
        tick("CAP", s("aircraftInfo.owner") == "CAP"); tick("Member", s("aircraftInfo.owner") == "Member Owned"); tick("Wing Paid", b("debrief.wingPaid"))
        tick("undefined", b("debrief.attachments.recon104b")); tick("undefined_2", b("debrief.attachments.ics214")); tick("undefined_3", b("debrief.attachments.receipts"))
        for e in Lists.sortieEffectiveness { tick(e, s("debrief.effectiveness") == e) }
        if !s("debrief.effectiveness").isEmpty, s("debrief.effectiveness") != "Successful", let r = reasons[s("debrief.reason")] { boxes.insert(r) }
        for (k, n) in equipment { tick(n, b("aircraftInfo.equipment." + k)) }
        for (k, n) in attachments { tick(n, b("debrief.attachments." + k)) }
        // the manifest: the first mission pilot in command, then everyone else in crew order
        var people = log.crewInOrder.filter { !Util.trimmed($0["name"]).isEmpty || !Util.trimmed($0["capid"]).isEmpty }
        let quals = { (m: JSON) in (m["quals"] as? JSON) ?? [:] }
        var pic: JSON?
        if let i = people.firstIndex(where: { Util.str($0["role"]) == "MP" }) { pic = people.remove(at: i) }
        if let pic {
            text["Pilot In Command Name  CAPID"] = who(Util.trimmed(pic["name"]), Util.trimmed(pic["capid"]))
            for (q, n) in picQuals where (quals(pic)[q] as? Bool) == true { boxes.insert(n) }
            if (quals(pic)["MP"] as? Bool) != true { boxes.insert("MP") }   // the PIC's seat is the mission pilot's
        }
        for (i, m) in people.prefix(7).enumerated() {
            text["Crew Member  Passenger \(i + 1) Name  CAPID"] = who(Util.trimmed(m["name"]), Util.trimmed(m["capid"])) + (Util.str(m["role"]) == "PAX" ? " (passenger)" : "")
            var q = quals(m)
            q[Util.str(m["role"])] = true
            if i == 0 {
                for (k, n) in crew1Quals where (q[k] as? Bool) == true { boxes.insert(n) }
            } else {
                let base = 9 + 9 * (i - 1)
                for (k, qn) in crewOrder.enumerated() where (q[qn] as? Bool) == true { boxes.insert("undefined_\(base + k)") }
            }
        }
        if people.count > 7 {
            let extra = people.dropFirst(7).map { [Util.str($0["role"]), Util.trimmed($0["name"]), Util.trimmed($0["capid"]).isEmpty ? "" : "CAPID " + Util.trimmed($0["capid"])].filter { !$0.isEmpty }.joined(separator: " ") }
            text["CREW NOTESRow1"] = ["More crew: " + extra.joined(separator: "; "), text["CREW NOTESRow1"] ?? ""].filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
        return (text.filter { !$0.value.isEmpty }, boxes)
    }

    /// 9 pt where the text fits a box, smaller (down to 5) where it does not.
    static func fit(_ text: String, _ size: CGSize, multi: Bool) -> CGFloat {
        var s: CGFloat = 9
        while s > 5 {
            let f = UIFont(name: "Helvetica", size: s)!
            if !multi {
                if (text as NSString).size(withAttributes: [.font: f]).width <= size.width && s * 1.15 <= size.height { return s }
            } else {
                let r = (text as NSString).boundingRect(with: CGSize(width: size.width, height: .greatestFiniteMagnitude),
                                                        options: .usesLineFragmentOrigin, attributes: [.font: f], context: nil)
                if r.height * 1.03 <= size.height { return s }
            }
            s -= 0.5
        }
        return 5
    }

    static func build(_ log: Sortie) -> Data? {
        guard let url = Bundle.main.url(forResource: "capf104", withExtension: "pdf"), let doc = PDFDocument(url: url) else { return nil }
        let (text, boxes) = values(log)
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            for a in page.annotations where a.type == "Widget" {
                guard let name = a.fieldName else { continue }
                if a.widgetFieldType == .text, let value = text[name] {
                    let multi = a.bounds.height > 22 || value.contains("\n")
                    a.isMultiline = multi
                    // PDFKit pads a field on both sides: leave room for it
                    a.font = UIFont(name: "Helvetica", size: fit(value, CGSize(width: a.bounds.width - 10, height: a.bounds.height - 4), multi: multi))
                    a.widgetStringValue = value
                } else if a.widgetFieldType == .button, boxes.contains(name) {
                    a.buttonWidgetState = .onState
                }
            }
        }
        return doc.dataRepresentation()
    }

    static func share() {
        guard let log = AppState.shared.activeSortie else { Toaster.shared.show("Open a sortie first"); return }
        Toaster.shared.show("Filling in the CAPF 104…")
        guard let data = build(log) else { Toaster.shared.show("Could not fill in the CAPF 104"); return }
        Share.file(Share.name("pdf").replacingOccurrences(of: "mission-log_", with: "CAPF104_"), data)
    }
}
