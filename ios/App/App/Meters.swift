import SwiftUI

/* Hobbs and tach readings, everywhere they are typed: shown as the drum
   counter of a panel hour meter, and typed on one keypad (with ±0.1 and
   Clear) under the meter's face. */

// MARK: - The drum counter

/// Number wheels: whole hours white on black (at least four), tenths black on
/// white (one). Wheels not yet typed show faint zeros.
struct DrumCounter: View {
    let value: String
    var height: CGFloat = 24
    var dim = false   // a suggested reading, not yet confirmed

    private var drums: (whole: [(String, Bool)], tenths: [(String, Bool)]) {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let whole = parts.first ?? "", frac = String((parts.count > 1 ? parts[1] : "").prefix(1))   // one tenths wheel
        let w = Array(repeating: ("0", true), count: max(0, 4 - whole.count)) + whole.map { (String($0), false) }
        let f = frac.map { (String($0), false) } + Array(repeating: ("0", true), count: max(0, 1 - frac.count))
        return (w, f)
    }

    var body: some View {
        let d = drums
        HStack(spacing: 1) {
            ForEach(Array(d.whole.enumerated()), id: \.offset) { _, x in drum(x.0, faint: x.1, tenth: false) }
            ForEach(Array(d.tenths.enumerated()), id: \.offset) { _, x in drum(x.0, faint: x.1, tenth: true) }
        }
        .padding(max(1, height * 0.08))
        .background(Color(white: 0.55))
        .clipShape(RoundedRectangle(cornerRadius: max(2, height * 0.1)))
    }

    /// One wheel, shaded top and bottom so it reads as a cylinder.
    private func drum(_ digit: String, faint: Bool, tenth: Bool) -> some View {
        let ink: Color = tenth ? .black : .white
        return Text(digit)
            .font(.system(size: height * 0.78, weight: .semibold, design: .monospaced))
            .foregroundStyle(faint ? ink.opacity(0.3) : (dim ? ink.opacity(0.75) : ink))
            .frame(width: height * 0.7, height: height)
            .background(tenth ? Color.white : Color.black)
            .overlay(LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .clear, location: 0.3),
                                            .init(color: .clear, location: 0.7), .init(color: .black.opacity(0.55), location: 1)],
                                    startPoint: .top, endPoint: .bottom))
    }
}

// MARK: - The meter face

/// A panel hour meter: a square bezel with mounting holes round a black face,
/// the hourglass, an arc and HOURS (or TACH) in white, and the drum counter
/// with its 1/10 mark. The meter being typed into has a blue ring.
struct HobbsMeter: View {
    let title: String
    let value: String
    let active: Bool
    let suggested: Bool

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let face = side * 0.86
            ZStack {
                RoundedRectangle(cornerRadius: side * 0.16, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.27), Color(white: 0.13)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(RoundedRectangle(cornerRadius: side * 0.16, style: .continuous).stroke(Color(white: 0.38), lineWidth: 1))
                ForEach(0..<4, id: \.self) { i in
                    Circle().fill(Color(white: 0.06))
                        .overlay(Circle().stroke(Color(white: 0.32), lineWidth: 1))
                        .frame(width: side * 0.09, height: side * 0.09)
                        .offset(x: (i % 2 == 0 ? -1 : 1) * side * 0.39, y: (i < 2 ? -1 : 1) * side * 0.39)
                }
                Circle().fill(Color.black)
                    .overlay(Circle().stroke(Color(white: 0.22), lineWidth: side * 0.025))
                    .frame(width: face, height: face)
                VStack(spacing: side * 0.025) {
                    Image(systemName: "hourglass").font(.system(size: side * 0.1, weight: .bold)).foregroundStyle(.white)
                    Arc().stroke(.white, lineWidth: max(1, side * 0.012)).frame(width: face * 0.62, height: side * 0.06)
                    Text(title).font(.system(size: side * 0.11, weight: .bold)).foregroundStyle(.white)
                    VStack(alignment: .trailing, spacing: 1) {
                        DrumCounter(value: value, height: side * 0.15, dim: suggested)
                        Text("1/10").font(.system(size: side * 0.055, weight: .semibold)).foregroundStyle(.white)
                    }
                    Spacer().frame(height: side * 0.06)
                }
                .offset(y: side * 0.03)
            }
            .frame(width: side, height: side)
            .overlay(RoundedRectangle(cornerRadius: side * 0.16, style: .continuous).stroke(active ? Theme.blue : .clear, lineWidth: 3))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private struct Arc: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: r.minX, y: r.maxY))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY), control: CGPoint(x: r.midX, y: r.minY - r.height))
            return p
        }
    }
}

// MARK: - The tachometer face

/// A tachometer: a square bezel with screws round a black face, the RPM ×100
/// scale (ticks, 5 to 35, a green arc and a red line), the needle at rest, and
/// the tach hours on its drum counter. The meter being typed into has a blue ring.
struct TachMeter: View {
    let value: String
    let active: Bool
    let suggested: Bool

    /// Scale value (×100 RPM) to angle: 0 at lower left round the top to 35 at lower right.
    private static func angle(_ v: Double) -> Double { (215 - v / 35 * 250) * .pi / 180 }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                RoundedRectangle(cornerRadius: side * 0.1, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.25), Color(white: 0.12)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(RoundedRectangle(cornerRadius: side * 0.1, style: .continuous).stroke(Color(white: 0.36), lineWidth: 1))
                // brass screws in the corners, black ones on the edges
                ForEach(0..<8, id: \.self) { i in
                    let corner = i < 4
                    let x: CGFloat = corner ? (i % 2 == 0 ? -1 : 1) * 0.42 : [0, 0, -0.46, 0.46][i - 4]
                    let y: CGFloat = corner ? (i < 2 ? -1 : 1) * 0.42 : [-0.46, 0.46, 0, 0][i - 4]
                    Circle().fill(corner ? Color(red: 0.62, green: 0.52, blue: 0.3) : Color(white: 0.05))
                        .overlay(Circle().stroke(Color(white: 0.3), lineWidth: 0.8))
                        .frame(width: side * 0.05, height: side * 0.05)
                        .offset(x: x * side, y: y * side)
                }
                Circle().fill(Color.black)
                    .overlay(Circle().stroke(Color(white: 0.2), lineWidth: side * 0.025))
                    .frame(width: side * 0.86, height: side * 0.86)
                Canvas { ctx, size in
                    let c = CGPoint(x: size.width / 2, y: size.height / 2)
                    let r = size.width * 0.39
                    func at(_ v: Double, _ radius: CGFloat) -> CGPoint {
                        CGPoint(x: c.x + radius * cos(Self.angle(v)), y: c.y - radius * sin(Self.angle(v)))
                    }
                    // the green arc (normal operating range) and the red line
                    var green = Path()
                    green.addArc(center: c, radius: r * 0.93, startAngle: .radians(-Self.angle(21)), endAngle: .radians(-Self.angle(24.5)), clockwise: false)
                    ctx.stroke(green, with: .color(Color(red: 0.2, green: 0.85, blue: 0.35)), lineWidth: r * 0.1)
                    var red = Path(); red.move(to: at(27, r * 0.86)); red.addLine(to: at(27, r * 1.0))
                    ctx.stroke(red, with: .color(Color(red: 0.95, green: 0.25, blue: 0.15)), lineWidth: r * 0.06)
                    for v in 0...35 {
                        let major = v % 5 == 0
                        var t = Path(); t.move(to: at(Double(v), r * (major ? 0.84 : 0.9))); t.addLine(to: at(Double(v), r))
                        ctx.stroke(t, with: .color(.white), lineWidth: major ? r * 0.035 : r * 0.018)
                        if major && v > 0 {
                            ctx.draw(Text("\(v)").font(.system(size: r * 0.19, weight: .medium)).foregroundColor(.white), at: at(Double(v), r * 0.66))
                        }
                    }
                    ctx.draw(Text("RPM").font(.system(size: r * 0.15, weight: .semibold)).foregroundColor(.white), at: CGPoint(x: c.x, y: c.y - r * 0.4))
                    ctx.draw(Text("×100").font(.system(size: r * 0.1, weight: .semibold)).foregroundColor(.white), at: CGPoint(x: c.x, y: c.y - r * 0.24))
                    // the needle, at rest
                    var needle = Path()
                    let tip = at(1.2, r * 0.8), back = at(1.2 + 17.5, r * 0.12)
                    let n = Self.angle(1.2) + .pi / 2
                    let w = r * 0.035
                    needle.move(to: tip)
                    needle.addLine(to: CGPoint(x: c.x + w * cos(n), y: c.y - w * sin(n)))
                    needle.addLine(to: back)
                    needle.addLine(to: CGPoint(x: c.x - w * cos(n), y: c.y + w * sin(n)))
                    needle.closeSubpath()
                    ctx.fill(needle, with: .color(.white))
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - r * 0.09, y: c.y - r * 0.09, width: r * 0.18, height: r * 0.18)), with: .color(Color(white: 0.08)))
                }
                .frame(width: side, height: side)
                VStack(spacing: 1) {
                    DrumCounter(value: value, height: side * 0.095, dim: suggested)
                    Text("HOURS").font(.system(size: side * 0.055, weight: .bold)).foregroundStyle(.white)
                }
                .offset(y: side * 0.235)
            }
            .frame(width: side, height: side)
            .overlay(RoundedRectangle(cornerRadius: side * 0.1, style: .continuous).stroke(active ? Theme.blue : .clear, lineWidth: 3))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

// MARK: - The keypad

/// One or two readings (Hobbs, then tach) on meter faces, typed on big keys.
/// `done` gets the cleaned readings, or nil when cancelled.
struct MeterPad: View {
    struct Reading { let label: String; let value: String }
    let title: String
    let subtitle: String
    let readings: [Reading]
    var cancelLabel = "Cancel"
    let done: ([String]?) -> Void

    @State private var values: [String] = []
    @State private var index = 0
    @State private var fresh = true   // a suggested reading: the first digit replaces it
    @State private var problem = ""
    @State private var edited = false   // something was typed
    @State private var closed = false   // Save or Cancel/Skip was tapped

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Text(subtitle).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                ForEach(readings.indices, id: \.self) { i in
                    Button { index = i; fresh = true } label: {
                        if readings[i].label == "Tach" {
                            TachMeter(value: value(i), active: i == index, suggested: i == index && fresh)
                        } else {
                            HobbsMeter(title: "HOURS", value: value(i), active: i == index, suggested: i == index && fresh)
                        }
                    }
                    .buttonStyle(.plain)
                    // the meter not being typed into steps back, so it is clear which one the keys change
                    .opacity(readings.count > 1 && i != index ? 0.35 : 1)
                    .scaleEffect(readings.count > 1 && i != index ? 0.94 : 1)
                    .animation(.easeOut(duration: 0.2), value: index)
                    .accessibilityLabel(readings[i].label + " " + (value(i).isEmpty ? "not entered" : value(i)))
                }
            }
            .frame(height: readings.count > 1 ? 152 : 176)
            let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", ".", "0", "⌫", "−0.1", "Clear", "+0.1"]
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(keys, id: \.self) { k in
                    let aux = k.count > 1 || k == "⌫"
                    Button { press(k) } label: {
                        Text(k).font(aux ? .body.weight(.semibold) : .title2.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .foregroundStyle(aux ? Theme.blue : .primary)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(aux ? Theme.blue.opacity(0.12) : Color.secondary.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                }
            }
            if !problem.isEmpty { Text(problem).font(.footnote).foregroundStyle(.red) }
            Text(readings.contains { $0.label == "Tach" } ? "On G1000 aircraft tach is ENG HOURS (ENGINE, then SYSTEM)." : "Type the reading, or adjust it with ±0.1.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack {
                Button(cancelLabel) { closed = true; done(nil) }.glassButton()
                Spacer()
                if index + 1 < readings.count {
                    Button("Next: " + readings[index + 1].label.lowercased()) { index += 1; fresh = true }.glassButton(prominent: true)
                } else {
                    Button("Save") { save() }.glassButton(prominent: true)
                }
            }
        }
        .padding(16)
        .frame(width: readings.count > 1 ? 340 : 260)
        .onAppear { values = readings.map(\.value); fresh = true }
        // closed by tapping outside: what was typed is kept, as long as it is a reading
        .onDisappear {
            guard !closed, edited else { return }
            let clean = cleaned
            if !clean.contains(where: { !$0.isEmpty && Double($0) == nil }) { done(clean) }
        }
    }

    private func value(_ i: Int) -> String { i < values.count ? values[i] : readings[i].value }

    /// As on a calculator: a suggested reading is replaced by the first digit, while ⌫ and ±0.1 adjust it.
    private func press(_ k: String) {
        guard index < values.count else { return }
        problem = ""
        var value = values[index]
        let decimals = value.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first?.count ?? 0
        switch k {
        case "+0.1", "−0.1":
            guard let n = Double(value) else { return }
            value = String(format: "%.1f", max(0, n + (k == "+0.1" ? 0.1 : -0.1)))
        case "Clear": value = ""
        case "⌫": if !value.isEmpty { value.removeLast() }
        case ".":
            if fresh || value.isEmpty { value = "0." } else if !value.contains(".") { value += "." }
        default:
            if fresh { value = k }
            else if value.count < 8 && !(value.contains(".") && decimals >= 1) { value += k }   // hour meters count tenths
        }
        fresh = false
        edited = true
        values[index] = value
    }

    private var cleaned: [String] {
        values.map { v -> String in var t = v.trimmingCharacters(in: .whitespaces); if t.hasSuffix(".") { t.removeLast() }; return t }
    }

    private func save() {
        let clean = cleaned
        if let bad = clean.indices.first(where: { !clean[$0].isEmpty && Double(clean[$0]) == nil }) {
            problem = "Enter a valid " + readings[bad].label.lowercased() + " reading"
            index = bad
            return
        }
        closed = true
        done(clean)
    }
}

// MARK: - A reading in a form

/// A Hobbs or tach reading in a form: the drum counter, which opens the
/// keypad beside it. An empty reading starts from `suggestion` (the last one logged).
struct MeterField: View {
    let label: String
    let value: String
    var suggestion = ""
    var compact = false
    let set: (String) -> Void
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            DrumCounter(value: value, height: compact ? 22 : 26, dim: value.isEmpty)
                .opacity(value.isEmpty ? 0.6 : 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label + " " + (value.isEmpty ? "not entered" : value))
        .popover(isPresented: $open) {
            MeterPad(title: label, subtitle: value.isEmpty && !suggestion.isEmpty ? "last " + suggestion : "",
                     readings: [.init(label: label.hasSuffix("Tach") || label.hasPrefix("Tach") ? "Tach" : "Hobbs",
                                      value: value.isEmpty ? suggestion : value)]) { result in
                if let result { set(result[0]) }
                open = false
            }
        }
    }
}
