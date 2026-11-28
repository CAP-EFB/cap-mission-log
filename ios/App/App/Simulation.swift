import SwiftUI
import MapKit

/* Replaying a recorded sortie: the aircraft follows the track the iPad logged,
   and in practice mode the logging tiles are live so a crew can rehearse
   checkpoints against the real flight afterwards. Nothing here writes to the
   sortie: the practice log lives only for the replay. */

final class FlightSimulation: ObservableObject {
    struct Fix {
        let t: Double                    // seconds from the first recorded point
        let coordinate: CLLocationCoordinate2D
    }

    let log: Sortie
    let fixes: [Fix]
    let duration: Double
    let startMinutes: Int

    @Published var elapsed: Double = 0
    @Published var playing = false
    @Published var speed: Double = 10
    @Published var logged: [String: Int] = [:]   // checkpoint kind → simulated clock, minutes
    @Published var ops: [Int] = []
    @Published var finished = false

    init(log: Sortie) {
        self.log = log
        let raw = log.track.filter { $0.count >= 3 }
        let base = raw.first?.first ?? Util.now()
        self.fixes = raw.map { p in
            Fix(t: max(0, (p[0] - base) / 1000), coordinate: CLLocationCoordinate2D(latitude: p[1], longitude: p[2]))
        }.sorted { $0.t < $1.t }
        self.duration = max(1, fixes.last?.t ?? 1)
        let start = Date(timeIntervalSince1970: base / 1000)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.hour, .minute], from: start)
        self.startMinutes = (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    var clockNow: Int { (startMinutes + Int(elapsed / 60)) % 1440 }
    var endClock: String { clock(startMinutes + Int(duration / 60)) }
    func clock(_ minutes: Int) -> String {
        let m = ((minutes % 1440) + 1440) % 1440
        return Util.pad2(m / 60) + Util.pad2(m % 60)
    }

    /// Where the aircraft is on the track at the current replay time.
    var position: SimulatedPosition {
        guard let first = fixes.first else {
            return SimulatedPosition(coordinate: .init(latitude: 39.5, longitude: -98.35), course: 0)
        }
        guard fixes.count > 1, elapsed > 0 else {
            return SimulatedPosition(coordinate: first.coordinate, course: 0)
        }
        if elapsed >= duration {
            let a = fixes[fixes.count - 2], b = fixes[fixes.count - 1]
            return SimulatedPosition(coordinate: b.coordinate, course: course(a.coordinate, b.coordinate))
        }
        var i = 0
        while i + 1 < fixes.count && fixes[i + 1].t < elapsed { i += 1 }
        let a = fixes[i], b = fixes[min(i + 1, fixes.count - 1)]
        let span = max(b.t - a.t, 0.001)
        let f = min(max((elapsed - a.t) / span, 0), 1)
        let coordinate = CLLocationCoordinate2D(
            latitude: a.coordinate.latitude + (b.coordinate.latitude - a.coordinate.latitude) * f,
            longitude: a.coordinate.longitude + (b.coordinate.longitude - a.coordinate.longitude) * f)
        return SimulatedPosition(coordinate: coordinate, course: course(a.coordinate, b.coordinate))
    }

    private func course(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let rad = Double.pi / 180
        let dLon = (b.longitude - a.longitude) * cos((a.latitude + b.latitude) / 2 * rad)
        let dLat = b.latitude - a.latitude
        let deg = atan2(dLon, dLat) / rad
        return (deg + 360).truncatingRemainder(dividingBy: 360)
    }

    func tick(_ dt: Double) {
        guard playing else { return }
        elapsed = min(duration, elapsed + dt * speed)
        if elapsed >= duration { playing = false; finished = true }
    }

    func scrub(_ t: Double) {
        playing = false
        finished = false
        elapsed = min(max(t, 0), duration)
    }

    func mark(_ kind: String) {
        guard logged[kind] == nil else { return }
        logged[kind] = clockNow
        Toaster.shared.show("Logged " + (Checkpoints.quick.first { $0.kind == kind }?.label ?? kind) + " at " + Zulu.fmt(clock(clockNow)))
    }

    func opsCheck() {
        ops.append(clockNow)
        Toaster.shared.show("OPS check at " + Zulu.fmt(clock(clockNow)))
    }

    func reset() {
        elapsed = 0
        playing = false
        finished = false
        logged = [:]
        ops = []
    }

    var missionTitle: String { AppState.title(AppState.shared.mission(log.missionId)) }
    var sortieTitle: String { AppState.shared.label(log) }
}

struct SimulationScreen: View {
    let log: Sortie
    let practice: Bool
    let dark: Bool
    let close: () -> Void

    @StateObject private var sim: FlightSimulation
    @StateObject private var mapModel = FlyMapModel()
    @State private var showSummary = false
    private let timer = Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()

    init(log: Sortie, practice: Bool, dark: Bool, close: @escaping () -> Void) {
        self.log = log
        self.practice = practice
        self.dark = dark
        self.close = close
        _sim = StateObject(wrappedValue: FlightSimulation(log: log))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            FlyMap(log: log, layer: ChartLayer.current, model: mapModel, simulated: sim.position)
                .ignoresSafeArea()
            VStack(spacing: 10) {
                topBar
                Spacer()
                controls
            }
            .padding(14)
            if practice { practiceRail }
        }
        .onReceive(timer) { _ in
            guard sim.playing else { return }
            sim.tick(0.2)
            if sim.finished && practice { showSummary = true }
        }
        .sheet(isPresented: $showSummary) {
            SimulationSummary(sim: sim, dark: dark, done: { showSummary = false }, close: close)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(practice ? "Practice flight" : "Flight replay")
                    .font(.headline.weight(.bold)).foregroundStyle(.white)
                Text("\(sim.missionTitle) · \(sim.sortieTitle)")
                    .font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button { close() } label: {
                Image(systemName: "xmark").font(.headline.weight(.bold)).foregroundStyle(.white)
                    .frame(width: 38, height: 38).glass(in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .glass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .environment(\.colorScheme, .dark)
    }

    private var practiceRail: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 8) {
                ForEach(Checkpoints.quick, id: \.kind) { q in
                let t = sim.logged[q.kind]
                Button { sim.mark(q.kind) } label: {
                    VStack(spacing: 2) {
                        Image(systemName: q.icon).font(.system(size: 20, weight: .semibold))
                        Text(q.label).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                        Text(t.map { Zulu.fmt(sim.clock($0)) } ?? "—").font(.caption2.monospacedDigit()).opacity(t == nil ? 0.45 : 0.85)
                    }
                    .frame(width: 69, height: 72)
                    .foregroundStyle(.white)
                }
                .glassTile(tint: t == nil ? nil : Theme.green)
                .disabled(t != nil)
            }
            Button { sim.opsCheck() } label: {
                VStack(spacing: 2) {
                    Image(systemName: "checkmark.circle").font(.system(size: 20, weight: .semibold))
                    Text("OPS check").font(.caption.weight(.semibold))
                    Text(sim.ops.last.map { Zulu.fmt(sim.clock($0)) } ?? "—").font(.caption2.monospacedDigit()).opacity(sim.ops.isEmpty ? 0.45 : 0.85)
                }
                .frame(width: 69, height: 72)
                .foregroundStyle(.white)
            }
            .glassTile(tint: sim.ops.isEmpty ? nil : Theme.green)
        }
            }
        .frame(width: 92)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .padding(.top, 68).padding(.trailing, 14).padding(.bottom, 150)
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    if sim.finished { sim.reset() }
                    sim.playing.toggle()
                } label: {
                    Image(systemName: sim.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 40, height: 40).glass(in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(sim.playing ? "Pause" : "Play")
                Text(Zulu.fmt(sim.clock(sim.clockNow)))
                    .font(.system(.subheadline, design: .monospaced).weight(.semibold)).foregroundStyle(.white)
                    .frame(width: 52, alignment: .leading)
                Slider(value: Binding(get: { sim.elapsed }, set: { sim.scrub($0) }), in: 0...sim.duration)
                    .tint(Theme.blue)
                Text(Zulu.fmt(sim.clock(sim.startMinutes + Int(sim.duration / 60))))
                    .font(.system(.subheadline, design: .monospaced).weight(.semibold)).foregroundStyle(.white.opacity(0.65))
                    .frame(width: 52, alignment: .trailing)
                Menu {
                    ForEach([1.0, 10.0, 30.0, 60.0], id: \.self) { s in
                        Button("\(Int(s))×") { sim.speed = s }
                    }
                } label: {
                    Text("\(Int(sim.speed))×").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 7).glass(in: Capsule())
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 12) {
                Text(practice ? "Tap a logging tile as the flight runs." : "The recorded track, replayed.")
                    .font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                Spacer(minLength: 0)
                if practice {
                    Button { showSummary = true } label: { Label("Practice log \(sim.logged.count)", systemImage: "list.bullet") }
                        .glassButton().controlSize(.small)
                }
                Button { sim.reset() } label: { Label("Restart", systemImage: "arrow.counterclockwise") }
                    .glassButton().controlSize(.small)
            }
        }
        .padding(14)
        .glass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .environment(\.colorScheme, .dark)
    }
}

struct SimulationSummary: View {
    @ObservedObject var sim: FlightSimulation
    let dark: Bool
    let done: () -> Void
    let close: () -> Void
    @Environment(\.dismiss) private var dismiss
    private var c: MissionsPalette { .of(dark) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Compare what you logged while the track replayed with what was logged on the flight.")
                        .font(.subheadline).foregroundStyle(c.muted)
                }
                .listRowBackground(c.card)
                Section("Checkpoints") {
                    ForEach(Checkpoints.quick, id: \.kind) { q in
                        let actual = Checkpoints.entry(sim.log, kind: q.kind).map { Util.str($0["time"]) } ?? ""
                        let mine = sim.logged[q.kind].map { sim.clock($0) } ?? ""
                        HStack(spacing: 10) {
                            Image(systemName: q.icon).frame(width: 22).foregroundStyle(c.muted)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(q.label).font(.body.weight(.semibold)).foregroundStyle(c.text)
                                Text("Flight " + (actual.isEmpty ? "not logged" : Zulu.fmt(actual)) + " · You " + (mine.isEmpty ? "not logged" : Zulu.fmt(mine)))
                                    .font(.caption).foregroundStyle(c.muted)
                            }
                            Spacer()
                            if !actual.isEmpty && !mine.isEmpty {
                                let d = Zulu.diff(actual, mine) ?? 0
                                let signed = d > 720 ? d - 1440 : d
                                Text(signed == 0 ? "on time" : (signed > 0 ? "+\(signed)m" : "\(signed)m"))
                                    .font(.caption.weight(.bold)).foregroundStyle(signed == 0 ? c.green : Color.orange)
                            }
                        }
                    }
                }
                .listRowBackground(c.card)
                Section("OPS checks") {
                    HStack {
                        Text("Flight").foregroundStyle(c.text)
                        Spacer()
                        Text("\(sim.log.list("ops").count)").foregroundStyle(c.muted)
                    }
                    HStack {
                        Text("You").foregroundStyle(c.text)
                        Spacer()
                        Text("\(sim.ops.count)").foregroundStyle(c.muted)
                    }
                }
                .listRowBackground(c.card)
            }
            .scrollContentBackground(.hidden)
            .background(c.bg)
            .tint(c.blue)
            .navigationTitle("Practice log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss(); close() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { done(); dismiss() }
                }
            }
        }
    }
}

private final class DismissBox {
    weak var host: UIViewController?
    func close() { host?.dismiss(animated: true) }
}

enum SimulationLauncher {
    static func present(_ log: Sortie, practice: Bool) {
        guard !log.track.isEmpty else { Toaster.shared.show("This sortie has no flight track to replay"); return }
        let box = DismissBox()
        let root = SimulationScreen(log: log, practice: practice, dark: AppState.shared.dark) { box.close() }
        let host = UIHostingController(rootView: root)
        box.host = host
        host.modalPresentationStyle = .fullScreen
        Present.top?.present(host, animated: true)
    }
}
