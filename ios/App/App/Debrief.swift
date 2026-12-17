import UIKit
import SwiftUI
import PencilKit
import CoreImage

// MARK: - Debrief: the same sidebar-and-form screen as the Brief

enum DebriefCatalog {
    static func sections(_ d: SortieDoc, _ hasPlan: Bool) -> [BriefSection] {
        let s = Sortie(json: d.root)
        let t = s.totals
        let one = { (v: Double?) in v.map { Util.decimal($0) } ?? "—" }
        let shown = { (v: String) in v.isEmpty ? "—" : v }
        let stats = s.trackStats
        let recording = (AppState.shared.setting("recordTrack") as? Bool) ?? true
        let effective = d.string("debrief.effectiveness")
        let sar = { (key: String, label: String, kb: UIKeyboardType, unit: String?, norm: BriefRow.Norm) -> BriefRow in
            .text(path: "sar.actual." + key, label: label, placeholder: "", keyboard: kb, unit: unit, norm: norm)
        }
        return [
            BriefSection(key: "times", title: "Times", icon: "clock", groups: [
                BriefGroup(id: "fp", rows: [.toggle(path: "debrief.flightPlanClosed", label: "Flight Plan Closed")]),
                BriefGroup(id: "times", title: "Checkpoints (UTC)",
                           footer: "ATD is Engine Start and ATA is Shut Down, for the WMIRS debrief. Editing a time here also updates the matching checkpoint on the timeline.",
                           rows: Lists.timeDefs.map { .timeRow(key: $0.key, label: $0.label) }),
                BriefGroup(id: "totals", title: "Totals", rows: [
                    .info(label: "ATD", value: Zulu.fmt(s.time("engineStart"))),
                    .info(label: "ATA", value: Zulu.fmt(s.time("shutDown"))),
                    .info(label: "ATA − ATD", value: Zulu.duration(t.engine)),
                    .info(label: "Wheels up → down", value: Zulu.duration(t.flight))
                ])
            ]),
            BriefSection(key: "meters", title: "Hobbs & tach", icon: "gauge.with.dots.needle.33percent", groups: [
                BriefGroup(id: "tach", title: "Tach", rows: [
                    .meter(path: "times.tachStart", label: "Tach start"),
                    .meter(path: "times.tachEnd", label: "Tach end", suggestion: s.s("times.tachStart"))
                ]),
                BriefGroup(id: "meters", title: "Totals", footer: "Hobbs comes from the checkpoints; correct it under Times. In area is Out of Area minus In Area, and to / from is the rest, so the two add up to the total. On G1000 aircraft the tach reading is ENG HOURS.", rows: [
                    .info(label: "Hobbs start", value: shown(s.hobbs("engineStart"))),
                    .info(label: "Hobbs end", value: shown(s.hobbs("shutDown"))),
                    .info(label: "Hobbs total", value: one(t.hobbs)),
                    .info(label: "Tach total", value: one(t.tach)),
                    .info(label: "Hobbs in area", value: one(t.hobbsArea)),
                    .info(label: "Hobbs to / from", value: one(t.hobbsToFrom))
                ])
            ]),
            BriefSection(key: "fuel", title: "Fuel & oil", icon: "fuelpump", groups: [
                BriefGroup(id: "fuel", title: "For the WMIRS debrief", footer: "Upload the receipt itself in WMIRS.", rows: [
                    .text(path: "debrief.fuelGal", label: "Fuel used", placeholder: "0.0", keyboard: .decimalPad, unit: "gal"),
                    .text(path: "debrief.oilQt", label: "Oil used", placeholder: "0", keyboard: .decimalPad, unit: "qt"),
                    .text(path: "debrief.fuelCost", label: "Fuel & oil cost", placeholder: "0.00", keyboard: .decimalPad, unit: "$"),
                    .text(path: "debrief.receipt", label: "Receipt #", placeholder: "", caps: .characters),
                    .toggle(path: "debrief.wingPaid", label: "Wing Paid")
                ])
            ]),
            BriefSection(key: "debrief", title: "Sortie debrief", icon: "text.bubble", groups: [
                BriefGroup(id: "text", title: "As in WMIRS", rows: Lists.debriefText.map { .area(path: "debrief." + $0.0, label: $0.1, limit: $0.2) }),
                BriefGroup(id: "effect", footer: "WMIRS needs Remarks for anything but Successful.", rows: [
                    .choice(path: "debrief.effectiveness", label: "Sortie Effectiveness", options: Lists.sortieEffectiveness)
                ] + (effective.isEmpty || effective == "Successful" ? [] : [
                    .select(path: "debrief.reason", label: "Reason (if not successful)", options: Lists.notSuccessfulReasons.map { BriefOption(key: $0, label: $0) }),
                    .text(path: "debrief.reasonOther", label: "Reason (Other)", placeholder: "")
                ])),
                BriefGroup(id: "attach", title: "Attachments & documentation", rows: [
                    .chips(path: "debrief.attachments", label: "", options: Lists.debriefAttachments.map { BriefOption(key: $0.0, label: $0.1) }),
                    .text(path: "debrief.attachmentsOther", label: "Other attachment", placeholder: "")
                ])
            ]),
            BriefSection(key: "officer", title: "Debriefing officer", icon: "person.badge.shield.checkmark", groups: [
                BriefGroup(id: "officer", rows: [
                    .text(path: "debrief.debriefer", label: "Debriefer", placeholder: "Name", caps: .characters),
                    .text(path: "debrief.debrieferCapid", label: "Debriefer CAPID", placeholder: "123456", keyboard: .numberPad),
                    .stamp(path: "debrief.debriefedAt", label: "Debriefed", placeholder: "DDHHMMZ MMM YY", kind: "datetime"),
                    .toggle(path: "debrief.phoneDebrief", label: "Phone debriefing")
                ])
            ]),
            BriefSection(key: "track", title: "Flight track", icon: "point.topleft.down.to.point.bottomright.curvepath", groups: [
                BriefGroup(id: "track", title: recording ? "Recorded from Engine Start to Shut Down" : "Recording is off in Settings",
                           footer: stats == nil ? "The track is recorded automatically once Engine Start is logged." : nil,
                           rows: stats.map { st in [
                    .info(label: "Distance", value: String(format: "%.1f NM", st.nm)),
                    .info(label: "Duration", value: Zulu.duration(st.minutes)),
                    .info(label: "Max altitude", value: st.maxAltFt.map { "\($0.formatted()) ft" } ?? "—"),
                    .info(label: "Points", value: "\(st.points)"),
                    .buttons([("Show on chart", "track-map", ""), ("Export GPX", "track-gpx", "")])
                ] } ?? [.info(label: "No track yet", value: "")])
            ]),
            BriefSection(key: "results", title: "Search results", icon: "scope", groups: [
                BriefGroup(id: "results", title: "CAPF 104a · actual", rows: [
                    .text(path: "sar.actual.pattern", label: "Search pattern", placeholder: "", caps: .characters),
                    sar("visibility", "Search visibility", .decimalPad, "NM", .none),
                    sar("altitude", "Search altitude", .numberPad, "ft AGL", .none),
                    sar("speed", "Search speed", .numberPad, "kt", .none),
                    sar("spacing", "Track spacing", .decimalPad, "NM", .none),
                    .choice(path: "sar.actual.terrain", label: "Terrain", options: ["Flat", "Rolling Hills", "Rugged Hills", "Mountainous"]),
                    .choice(path: "sar.actual.cover", label: "Cover", options: ["Open", "Moderate", "Heavy", "Light Snow", "Heavy Snow"]),
                    .choice(path: "sar.actual.turbulence", label: "Turbulence", options: ["Light", "Moderate", "Heavy"])
                ]),
                BriefGroup(id: "results-times", title: "Times", rows: [
                    sar("pod", "Probability of detection", .numberPad, "%", .none),
                    sar("toArea", "Time to search area", .numbersAndPunctuation, nil, .none),
                    sar("started", "Time started search", .numberPad, "Z", .time),
                    sar("ended", "Time ended search", .numberPad, "Z", .time),
                    sar("inArea", "Time in search area", .numbersAndPunctuation, nil, .none),
                    sar("fromArea", "Time from search area", .numbersAndPunctuation, nil, .none),
                    sar("total", "Total sortie time", .numbersAndPunctuation, nil, .none)
                ])
            ]),
            BriefSection(key: "effectiveness", title: "Search effectiveness", icon: "chart.bar", groups: [
                BriefGroup(id: "eff", title: "CAPF 104a · crew remarks", rows: [
                    .choice(path: "sar.effectiveness", label: "Effectiveness", options: Lists.sarRatings),
                    .choice(path: "sar.effectivenessScore", label: "Effectiveness score", options: Lists.sarScores),
                    .choice(path: "sar.visibility", label: "Visibility", options: Lists.sarRatings),
                    .choice(path: "sar.visibilityScore", label: "Visibility score", options: Lists.sarScores),
                    .area(path: "sar.comments", label: "Written comments")
                ])
            ])
        ]
    }
}

// MARK: - Close: sign-off and closing the sortie

struct CloseScreen: View {
    @ObservedObject var app = AppState.shared
    let dark: Bool
    let open: (AppTab) -> Void
    @State private var clearToken = 0
    @State private var confirmClose = false
    private var c: MissionsPalette { .of(dark) }

    private var issues: [BriefIssue] {
        guard let log = app.activeSortie else { return [] }
        let hasPlan = log.json["fpl"] != nil && !(log.json["fpl"] is NSNull)
        return BriefCatalog.issues(log.doc, sections: BriefCatalog.sections(log.doc, hasPlan: hasPlan))
            + BriefCatalog.issues(log.doc, sections: DebriefCatalog.sections(log.doc, hasPlan))
    }

    var body: some View {
        if let log = app.activeSortie {
            Form {
                if log.closed {
                    Section {
                        HStack {
                            Label("\(app.label(log)) was closed" + closedAt(log), systemImage: "lock.fill").foregroundStyle(c.text)
                            Spacer()
                            Button("Reopen") {
                                app.updateLog(log.id) { $0["closed"] = false; $0["closedAt"] = 0 }
                                Toaster.shared.show("Sortie reopened")
                            }
                            .glassButton()
                        }
                    }
                    .listRowBackground(c.card)
                }
                Section {
                    field("Printed name", "signoff.name", log, caps: .characters)
                    field("CAPID", "signoff.capid", log, keyboard: .numberPad)
                    HStack {
                        Text("Signing time").foregroundStyle(c.text)
                        Spacer(minLength: 16)
                        Text(log.s("signoff.dateTime").isEmpty ? "Set when you sign" : log.s("signoff.dateTime"))
                            .monospacedDigit()
                            .foregroundStyle(log.s("signoff.dateTime").isEmpty ? c.muted : c.text)
                    }
                } header: { Text("Sign-off") }
                .listRowBackground(c.card)
                .disabled(log.closed)

                Section {
                    SignaturePad(existing: log.s("signoff.signature"), clearToken: clearToken) { dataURL in
                        app.setLog(log.id, "signoff.signature", dataURL)
                        if !dataURL.isEmpty, log.s("signoff.dateTime").isEmpty {
                            app.setLog(log.id, "signoff.dateTime", Zulu.dateTime())
                        }
                    }
                    .frame(height: 200)
                    .listRowInsets(EdgeInsets())
                    Button {
                        let signature = log.s("signoff.signature")
                        let time = log.s("signoff.dateTime")
                        clearToken += 1
                        app.setLog(log.id, "signoff.signature", "")
                        app.setLog(log.id, "signoff.dateTime", "")
                        Toaster.shared.show("Signature cleared", action: "Undo") {
                            app.setLog(log.id, "signoff.signature", signature)
                            app.setLog(log.id, "signoff.dateTime", time)
                        }
                    } label: { Label("Clear signature", systemImage: "eraser") }
                    .disabled(log.s("signoff.signature").isEmpty)
                } header: { Text("Signature") } footer: {
                    Text("Sign with a finger or Apple Pencil. It stays on this iPad; the printed log renders it in black.")
                }
                .listRowBackground(c.card)
                .disabled(log.closed)

                if !log.closed {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Button { confirmClose = true } label: {
                                Label("Close sortie", systemImage: "lock").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .disabled(!missing(log).isEmpty || !issues.isEmpty)
                            if !missing(log).isEmpty {
                                Text("Needs \(listed(missing(log))).")
                                    .font(.footnote).foregroundStyle(c.muted)
                                if missing(log).contains("WMIRS debrief") {
                                    Button("Open Debrief") { open(.debrief) }
                                        .glassButton()
                                }
                            }
                            if !issues.isEmpty {
                                Text("\(issues.count) field\(issues.count == 1 ? "" : "s") need review before closing.")
                                    .font(.footnote).foregroundStyle(.red)
                                Button("Review fields") { open(reviewTarget(issues[0])) }
                                    .glassButton()
                            }
                        }
                    } footer: {
                        Text("Close the sortie only after it is signed and debriefed in WMIRS.")
                    }
                    .listRowBackground(c.card)
                }
            }
            .scrollContentBackground(.hidden)
            .clearOfTabBar()
            .background(c.bg)
            .tint(c.blue)
            .onAppear { stamp(log) }
            .confirmationDialog("Close \(app.label(log))?", isPresented: $confirmClose, titleVisibility: .visible) {
                Button("Close sortie") { close(log) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This marks the sortie closed. It can be reopened from this page.")
            }
        }
    }

    private func stamp(_ log: Sortie) {
        guard !log.closed, !log.s("signoff.signature").isEmpty, log.s("signoff.dateTime").isEmpty else { return }
        app.setLog(log.id, "signoff.dateTime", Zulu.dateTime())
    }

    private func reviewTarget(_ issue: BriefIssue) -> AppTab {
        let debriefKeys = Set(["times", "meters", "fuel", "debrief", "officer", "track", "results", "effectiveness"])
        return debriefKeys.contains(issue.section) ? .debrief : .brief
    }

    /// What the close still needs. It is the footer's rule, checked.
    private func missing(_ log: Sortie) -> [String] {
        var out: [String] = []
        if Util.trimmed(log.s("signoff.name")).isEmpty { out.append("printed name") }
        if Util.trimmed(log.s("signoff.capid")).isEmpty { out.append("CAPID") }
        if log.s("signoff.signature").isEmpty { out.append("signature") }
        if Util.trimmed(log.s("debrief.debriefedAt")).isEmpty { out.append("WMIRS debrief") }
        return out
    }

    private func listed(_ parts: [String]) -> String {
        switch parts.count {
        case 0: return ""
        case 1: return parts[0]
        case 2: return parts[0] + " and " + parts[1]
        default: return parts.dropLast().joined(separator: ", ") + " and " + (parts.last ?? "")
        }
    }

    private func closedAt(_ log: Sortie) -> String {
        guard let ms = Util.num(log.json["closedAt"]), ms > 0 else { return "" }
        return " at " + Zulu.dateTime(Date(timeIntervalSince1970: ms / 1000))
    }

    private func binding(_ path: String, _ log: Sortie) -> Binding<String> {
        Binding(get: { app.activeSortie?.s(path) ?? "" }, set: { app.setLog(log.id, path, $0) })
    }

    private func field(_ label: String, _ path: String, _ log: Sortie, caps: TextInputAutocapitalization = .sentences, keyboard: UIKeyboardType = .default) -> some View {
        HStack {
            Text(label).foregroundStyle(c.text)
            Spacer(minLength: 16)
            TextField("", text: binding(path, log))
                .multilineTextAlignment(.trailing).foregroundStyle(c.blue)
                .textInputAutocapitalization(caps).keyboardType(keyboard).autocorrectionDisabled()
        }
    }

    private func close(_ log: Sortie) {
        guard missing(log).isEmpty, issues.isEmpty else { return }
        app.updateLog(log.id) { j in
            j["closed"] = true
            j["closedAt"] = Util.now()
            var d = SortieDoc(root: j)
            if d.string("signoff.dateTime").isEmpty { d.set("signoff.dateTime", Zulu.dateTime()) }
            j = d.root
        }
        let label = app.label(log)
        let mission = app.mission(log.missionId)
        let open = app.sorties(of: log.missionId).filter { !$0.closed }.count
        if open == 0, let mission, !((mission["closed"] as? Bool) ?? false) {
            let id = Util.str(mission["id"])
            Toaster.shared.show("\(label) closed · all sorties of \(AppState.title(mission)) are closed", action: "Close mission") {
                app.setMissionClosed(id, true)
            }
        } else {
            Toaster.shared.show("\(label) closed")
        }
    }
}

/// The box the signature lives in. SwiftUI can call `updateUIView` before the
/// box has its final size, so the canvas and the line are framed from layout,
/// not from that update.
final class SignatureBox: UIView {
    override func layoutSubviews() {
        super.layoutSubviews()
        for tag in [1, 2, 3] { viewWithTag(tag)?.frame = bounds }
    }
}

/// The ink of a stored signature, on the dark pad and on white paper.
enum SignatureInk {
    private static let context = CIContext(options: nil)

    /// Whether the stored picture has a transparent background. The new pad's
    /// signatures do; an older black-on-white signature does not.
    static func transparent(_ image: UIImage) -> Bool {
        guard let cg = image.cgImage, let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return false }
        let info = cg.alphaInfo
        guard info == .first || info == .premultipliedFirst || info == .last || info == .premultipliedLast else { return false }
        let bpp = max(cg.bitsPerPixel / 8, 1)
        let alpha = info == .first || info == .premultipliedFirst ? 0 : bpp - 1
        for gy in 0..<8 {
            for gx in 0..<8 {
                let x = gx * max(cg.width - 1, 0) / 7, y = gy * max(cg.height - 1, 0) / 7
                if bytes[y * cg.bytesPerRow + x * bpp + alpha] < 250 { return true }
            }
        }
        return false
    }

    /// The stored black-on-white signature, turned light for the dark screen.
    static func inverted(_ image: UIImage) -> UIImage? {
        guard let ci = CIImage(image: image) else { return nil }
        let out = ci.applyingFilter("CIColorInvert")
        guard let cg = context.createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg, scale: image.scale, orientation: image.imageOrientation)
    }

    /// The image's shape filled white, its colour discarded.
    static func white(_ image: UIImage) -> UIImage? {
        guard let ci = CIImage(image: image) else { return nil }
        let out = ci.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
        ])
        guard let cg = context.createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg, scale: image.scale, orientation: image.imageOrientation)
    }

    /// The image's shape filled black, for paper.
    static func black(_ image: UIImage) -> UIImage? {
        guard let ci = CIImage(image: image) else { return nil }
        let out = ci.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)
        ])
        guard let cg = context.createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg, scale: image.scale, orientation: image.imageOrientation)
    }

    /// How a stored signature is shown on the dark pad.
    static func display(_ image: UIImage) -> UIImage? {
        transparent(image) ? white(image) : inverted(image)
    }

    /// Black ink on white paper, whether the stored picture was black on white
    /// or light ink on a transparent background.
    static func onWhite(_ image: UIImage) -> UIImage {
        guard transparent(image), let ink = black(image) else { return image }
        return UIGraphicsImageRenderer(size: image.size).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: image.size))
            ink.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }
}

/// A signature pad built for the cockpit: a black screen with light ink, so it
/// does not flare at night. What is stored, and printed, stays black ink on
/// white: an earlier signature is inverted for the screen, and new ink is turned
/// black again on export.
struct SignaturePad: UIViewRepresentable {
    let existing: String
    let clearToken: Int
    let changed: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let box = SignatureBox()
        box.backgroundColor = .black
        let base = UIImageView()
        base.contentMode = .scaleToFill
        base.tag = 1
        box.addSubview(base)
        let rule = UIImageView(image: Coordinator.rule())
        rule.contentMode = .scaleToFill
        rule.tag = 3
        box.addSubview(rule)
        let canvas = PKCanvasView()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = .anyInput
        canvas.tool = PKInkingTool(.pen, color: .white, width: 3)
        canvas.overrideUserInterfaceStyle = .dark
        canvas.delegate = context.coordinator
        canvas.tag = 2
        box.addSubview(canvas)
        context.coordinator.canvas = canvas
        context.coordinator.base = base
        context.coordinator.load(existing)
        return box
    }

    func updateUIView(_ box: UIView, context: Context) {
        let bounds = box.bounds
        box.viewWithTag(1)?.frame = bounds
        box.viewWithTag(3)?.frame = bounds
        box.viewWithTag(2)?.frame = bounds
        context.coordinator.parent = self
        if context.coordinator.clearToken != clearToken {
            context.coordinator.clearToken = clearToken
            context.coordinator.canvas?.drawing = PKDrawing()
            context.coordinator.original = nil
            context.coordinator.loadedExisting = ""
            context.coordinator.base?.image = nil
        }
        if context.coordinator.loadedExisting != existing {
            context.coordinator.load(existing)
        }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: SignaturePad
        var canvas: PKCanvasView?
        var base: UIImageView?
        /// The signature most recently loaded from the document, so Undo can restore it.
        var loadedExisting = ""
        /// The stored signature: black ink on white, for the PDF.
        var original: UIImage?
        var clearToken: Int
        private var work: DispatchWorkItem?
        init(_ parent: SignaturePad) { self.parent = parent; clearToken = parent.clearToken }

        func load(_ dataURL: String) {
            loadedExisting = dataURL
            guard let comma = dataURL.firstIndex(of: ","),
                  let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...])),
                  let image = UIImage(data: data) else {
                original = nil
                base?.image = nil
                return
            }
            original = image
            base?.image = SignatureInk.display(image)
        }

        /// The empty pad for the PDF: white, with the line to sign on.
        static func line() -> UIImage {
            let size = CGSize(width: 1000, height: 240)
            return UIGraphicsImageRenderer(size: size).image { ctx in
                UIColor.white.setFill()
                ctx.fill(CGRect(origin: .zero, size: size))
                UIColor(red: 0.78, green: 0.82, blue: 0.86, alpha: 1).setStroke()
                let p = UIBezierPath()
                p.move(to: CGPoint(x: 40, y: size.height - 30))
                p.addLine(to: CGPoint(x: size.width - 40, y: size.height - 30))
                p.lineWidth = 1.5
                p.stroke()
            }
        }

        /// The line on the dark screen: transparent, light gray.
        static func rule() -> UIImage {
            let size = CGSize(width: 1000, height: 240)
            return UIGraphicsImageRenderer(size: size).image { _ in
                UIColor(white: 0.72, alpha: 1).setStroke()
                let p = UIBezierPath()
                p.move(to: CGPoint(x: 40, y: size.height - 30))
                p.addLine(to: CGPoint(x: size.width - 40, y: size.height - 30))
                p.lineWidth = 1.5
                p.stroke()
            }
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard !canvasView.drawing.strokes.isEmpty else { return }
            work?.cancel()
            let w = DispatchWorkItem { [weak self] in self?.export() }
            work = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
        }

        private func export() {
            guard let canvas else { return }
            let size = CGSize(width: 1000, height: 240)
            let bounds = canvas.bounds
            let image = UIGraphicsImageRenderer(size: size).image { ctx in
                UIColor.white.setFill()
                ctx.fill(CGRect(origin: .zero, size: size))
                (original ?? Coordinator.line()).draw(in: CGRect(origin: .zero, size: size))
                let ink = canvas.drawing.image(from: bounds, scale: max(size.width / max(bounds.width, 1), 1))
                (SignatureInk.black(ink) ?? ink).draw(in: CGRect(origin: .zero, size: size))
            }
            guard let png = image.pngData() else { return }
            parent.changed("data:image/png;base64," + png.base64EncodedString())
        }
    }
}
