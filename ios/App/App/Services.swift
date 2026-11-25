import UIKit
import UserNotifications
#if canImport(ActivityKit)
import ActivityKit
#endif

/* What follows a change to the sortie, as the page did after each save: the
   OPS check reminder, the Live Activity, the flight track recorder, and
   keeping the screen awake. */
enum Services {
    private static var work: DispatchWorkItem?

    /// After a change: catch up a moment later (several edits in a row act once).
    static func changed() {
        work?.cancel()
        let w = DispatchWorkItem { syncAll() }
        work = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: w)
    }

    static func syncAll() {
        Notify.scheduleOps()
        LiveSortie.sync()
        Recorder.sync()
        UIApplication.shared.isIdleTimerDisabled = (AppState.shared.setting("keepAwake") as? Bool) ?? false
    }

    /// After Engine Start, before Shut Down, not closed.
    static func running(_ log: Sortie?) -> Bool {
        guard let log else { return false }
        return !log.closed && Zulu.valid(log.time("engineStart")) && log.time("shutDown").isEmpty
    }

    /// An HHMM Zulu time as the nearest actual moment (within 12 hours of now).
    static func dateNear(_ hhmm: String) -> Date? {
        guard let m = Zulu.minutes(hhmm) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = Date()
        var at = cal.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: now)!
        if at < now.addingTimeInterval(-12 * 3600) { at = at.addingTimeInterval(86400) }
        if at > now.addingTimeInterval(12 * 3600) { at = at.addingTimeInterval(-86400) }
        return at
    }

    /// The phase shown on the Lock Screen.
    static func phase(_ log: Sortie) -> String {
        if !log.time("wheelsDown").isEmpty { return "Landed" }
        if !log.time("outOfArea").isEmpty { return "Returning" }
        if !log.time("inArea").isEmpty { return "In search area" }
        if !log.time("wheelsUp").isEmpty { return "Airborne" }
        return "Engine running"
    }
}

/// A notification at the next OPS check time, while the sortie is running.
enum Notify {
    static let opsId = "ops-check"
    private static var asked = false

    static func opsDue(_ log: Sortie?) -> Date? {
        guard let log, Services.running(log) else { return nil }
        var due = AppState.shared.nextOpsDue(log)
        if due.isEmpty { due = Zulu.add(log.time("engineStart"), Int(Util.num(AppState.shared.setting("opsInterval")) ?? 30)) }
        guard let at = Services.dateNear(due), at > Date().addingTimeInterval(5) else { return nil }
        return at
    }

    static func scheduleOps() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [opsId])
        let log = AppState.shared.activeSortie
        guard let at = opsDue(log) else { return }
        center.getNotificationSettings { settings in
            let schedule = {
                let content = UNMutableNotificationContent()
                content.title = "OPS check due"
                content.body = (log?.s("callsign").isEmpty == false ? log!.s("callsign") + " · " : "") + "Report OPS normal, fuel and altimeter."
                content.sound = .default
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: at)
                center.add(UNNotificationRequest(identifier: opsId, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
            }
            if settings.authorizationStatus == .authorized { schedule(); return }
            guard settings.authorizationStatus == .notDetermined, !asked else { return }
            asked = true
            center.requestAuthorization(options: [.alert, .sound]) { ok, _ in if ok { schedule() } }
        }
    }
}

/// The Lock Screen and Dynamic Island, from Engine Start to Shut Down.
enum LiveSortie {
    static var lastGrid = ""

    static func sync() {
        #if canImport(ActivityKit)
        guard #available(iOS 16.2, *) else { return }
        let app = AppState.shared
        guard let log = app.activeSortie, Services.running(log) else {
            Task { for a in Activity<SortieActivityAttributes>.activities { await a.end(nil, dismissalPolicy: .immediate) } }
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let fix = LocationService.shared.fresh
        let grid = fix.map { CapGrid.name($0.lat, $0.lon) } ?? ""
        lastGrid = grid
        let airborne = !log.time("wheelsUp").isEmpty && log.time("wheelsDown").isEmpty ? Services.dateNear(log.time("wheelsUp")) : nil
        let state = SortieActivityAttributes.ContentState(phase: Services.phase(log), airborneSince: airborne, nextOpsDue: Notify.opsDue(log), grid: grid)
        let content = ActivityContent(state: state, staleDate: nil)
        Task {
            if let running = Activity<SortieActivityAttributes>.activities.first {
                await running.update(content)
            } else {
                let attributes = SortieActivityAttributes(mission: AppState.title(app.mission(log.missionId)), sortie: app.label(log), callsign: log.s("callsign"))
                _ = try? Activity.request(attributes: attributes, content: content)
            }
        }
        #endif
    }
}

/// The flight track: TrackRecorder keeps recording in the background; the
/// log takes its points every minute while the app is open.
enum Recorder {
    private static var timer: Timer?

    static func sync() {
        let app = AppState.shared
        let recording = TrackRecorder.shared.activeSortieId
        let wanted = (app.setting("recordTrack") as? Bool) ?? true
        if let id = recording {
            let log = app.logs.first { $0.id == id }
            if log == nil || !Services.running(log) || !wanted {
                TrackRecorder.shared.stop()
                pull(id)
            }
        }
        if TrackRecorder.shared.activeSortieId == nil, wanted, let log = app.activeSortie, Services.running(log) {
            TrackRecorder.shared.start(sortieId: log.id)
        }
        timer?.invalidate()
        timer = nil
        if let id = TrackRecorder.shared.activeSortieId {
            timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in pull(id) }
        }
    }

    static func pull(_ id: String) {
        let points = TrackRecorder.shared.read(sortieId: id)
        guard let log = AppState.shared.logs.first(where: { $0.id == id }), points.count >= log.track.count, points.count != log.track.count else { return }
        AppState.shared.setLog(id, "track", points)
    }
}
