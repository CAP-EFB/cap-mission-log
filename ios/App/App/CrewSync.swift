import SwiftUI
import MultipeerConnectivity

/* Crew sync: the current sortie shared live between the crew's iPads nearby,
   over Bluetooth and peer-to-peer Wi-Fi (no router, no internet; airplane mode
   with Bluetooth or Wi-Fi on). One iPad shares the sortie, the others join and
   the host accepts them.

   Edits merge field by field. A sortie is seen as a flat set of field paths,
   with the records of its lists (crew, checkpoints, OPS checks, observations,
   sketch pages) addressed by id, so two crew adding entries both keep theirs.
   Every path carries a stamp (a hybrid logical clock: time, counter, iPad);
   the newer stamp wins. A deleted record leaves a tombstone, so a peer that was
   out of range cannot bring it back. */

// MARK: - The merge core

/// A hybrid logical clock stamp: milliseconds, a counter for the same millisecond, the iPad.
struct SyncStamp: Comparable {
    let t: Int64
    let c: Int
    let p: String

    static func < (a: SyncStamp, b: SyncStamp) -> Bool { (a.t, a.c, a.p) < (b.t, b.c, b.p) }
    var text: String { "\(t).\(c).\(p)" }
    init(t: Int64, c: Int, p: String) { self.t = t; self.c = c; self.p = p }
    init?(_ s: String) {
        let parts = s.split(separator: ".", maxSplits: 2).map(String.init)
        guard parts.count == 3, let t = Int64(parts[0]), let c = Int(parts[1]) else { return nil }
        self.init(t: t, c: c, p: parts[2])
    }
}

enum SyncCore {
    /// The lists whose items are records with an id, merged record by record.
    static let recordLists: Set<String> = ["crew", "entries", "ops", "observations", "sketches"]
    /// Kept per iPad, never sent: when it last changed here, the mission it is filed under here
    /// (missions are matched on joining), and the track this iPad's own GPS recorded.
    static let local: Set<String> = ["updatedAt", "missionId", "track"]
    /// What a sketch page renders on each iPad from its strokes: the whole drawing, its ink
    /// picture and the PDF picture. Only the strokes (pkStrokes) travel.
    static let sketchLocal: Set<String> = ["pk", "ink", "image"]
    static let deleted = "†deleted"
    /// A field taken out (as against one set to null).
    static let removed = "†removed"

    /// A sortie as field paths: `brief.objective`, `entries#<id>` (the record: its place in the
    /// list, or the tombstone), `entries#<id>.hobbs`. Other lists are one value each.
    static func flatten(_ json: JSON) -> [String: Any] {
        var out: [String: Any] = [:]
        func walk(_ value: Any, _ path: String) {
            if let d = value as? JSON {
                if d.isEmpty, !path.isEmpty { out[path] = d; return }
                for (k, v) in d where !(path.isEmpty && local.contains(k)) { walk(v, path.isEmpty ? k : path + "." + k) }
            } else if let list = value as? [Any], recordLists.contains(path) || path.hasSuffix(".pkStrokes") {
                for (i, item) in list.enumerated() {
                    guard let r = item as? JSON, let id = r["id"] as? String, !id.isEmpty else { continue }
                    let key = path + "#" + id
                    out[key] = Double(i)
                    for (k, v) in r where !(path == "sketches" && sketchLocal.contains(k)) { walk(v, key + "." + k) }
                }
            } else {
                out[path] = value
            }
        }
        walk(json, "")
        return out
    }

    /// Field paths back to a sortie: records in their places, tombstoned ones left out.
    static func unflatten(_ flat: [String: Any]) -> JSON {
        final class Node { var value: Any?; var kids: [String: Node] = [:] }
        let root = Node()
        for (path, v) in flat {
            var node = root
            for seg in segments(path) {
                if let n = node.kids[seg] { node = n } else { let n = Node(); node.kids[seg] = n; node = n }
            }
            node.value = v
        }
        func build(_ n: Node) -> Any { n.kids.isEmpty ? (n.value ?? JSON()) : dict(n) }
        func dict(_ n: Node) -> JSON {
            var d = JSON()
            var lists: [String: [(Double, String, JSON)]] = [:]
            for (k, kid) in n.kids {
                if let hash = k.firstIndex(of: "#") {
                    let name = String(k[..<hash]), id = String(k[k.index(after: hash)...])
                    if lists[name] == nil { lists[name] = [] }
                    guard let place = kid.value as? Double else { continue }   // a tombstone, or a record with no place yet
                    var r = dict(kid)
                    r["id"] = id
                    lists[name]!.append((place, id, r))
                } else {
                    d[k] = build(kid)
                }
            }
            for (name, items) in lists { d[name] = items.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map { $0.2 } }
            return d
        }
        var out = dict(root)
        for name in recordLists where out[name] == nil { out[name] = [Any]() }
        return out
    }

    /// A path's parts, a record kept with its list name: `entries#a1.note` → ["entries#a1", "note"].
    static func segments(_ path: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var inId = false
        for ch in path {
            if ch == "#" { inId = true }
            if ch == "." && !inId { out.append(cur); cur = ""; continue }
            if ch == "." && inId { inId = false; out.append(cur); cur = ""; continue }
            cur.append(ch)
        }
        out.append(cur)
        return out
    }

    static func same(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (x?, y?): return (x as AnyObject).isEqual(y)
        default: return false
        }
    }

    /// What changed between two versions of a sortie, as path → new value (a removed record
    /// is its tombstone; a removed field inside a kept record is null).
    static func diff(_ old: [String: Any], _ new: [String: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (k, v) in new where !same(old[k], v) { out[k] = v }
        // a record that is gone or deleted takes everything under it along
        func underGone(_ segs: [String]) -> Bool {
            var prefix: [String] = []
            for s in segs {
                prefix.append(s)
                if s.contains("#") {
                    let p = prefix.joined(separator: ".")
                    if new[p] == nil || (new[p] as? String) == deleted { return true }
                }
            }
            return false
        }
        for k in old.keys where new[k] == nil {
            let segs = segments(k)
            if underGone(Array(segs.dropLast())) { continue }
            out[k] = segs.last!.contains("#") ? deleted : removed   // a record taken out, or a field
        }
        return out
    }

    /// Applies changes stamped elsewhere where they are newer than ours. Returns whether anything changed.
    @discardableResult
    static func merge(_ flat: inout [String: Any], _ clock: inout [String: String], _ changes: [(String, Any, SyncStamp)]) -> Bool {
        var changed = false
        for (path, value, stamp) in changes {
            if let mine = clock[path].flatMap(SyncStamp.init), !(mine < stamp) { continue }
            clock[path] = stamp.text
            if !same(flat[path], value) { changed = true }
            if (value as? String) == removed { flat.removeValue(forKey: path) } else { flat[path] = value }
        }
        return changed
    }
}

// MARK: - The session

final class CrewSync: NSObject, ObservableObject {
    static let shared = CrewSync()
    static let service = "ml-sortie"

    enum Role { case off, hosting, joined }
    struct Nearby: Identifiable { let id: MCPeerID; let name: String; let sortieId: String; let label: String }

    @Published private(set) var role: Role = .off
    @Published private(set) var sortieId = ""
    @Published private(set) var connected: [String] = []   // crew names linked now
    @Published private(set) var lost: [String] = []        // crew who were linked and are out of range
    @Published private(set) var nearby: [Nearby] = []
    @Published private(set) var joining: String?

    private(set) var applyingRemote = false
    private var session: MCSession?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var hostPeer: MCPeerID?
    private var accepted: Set<String> = []                 // device ids the host let in; they come back without asking
    private var flat: [String: Any] = [:]
    private var clock: [String: String] = [:]
    private var lastT: Int64 = 0
    private var counter = 0
    private var outbox: [String: (Any, SyncStamp)] = [:]
    private var sendWork: DispatchWorkItem?

    var device: String {
        let app = AppState.shared
        if let id = app.setting("deviceId") as? String, !id.isEmpty { return id }
        let id = Util.uid()
        app.setSetting("deviceId", id)
        return id
    }
    var myName: String {
        let n = Util.trimmed(AppState.shared.setting("crewName"))
        return n.isEmpty ? UIDevice.current.name : n
    }

    func isSharing(_ id: String) -> Bool { role != .off && id == sortieId }

    // MARK: stamping

    private func stamp() -> SyncStamp {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        if now > lastT { lastT = now; counter = 0 } else { counter += 1 }
        return SyncStamp(t: lastT, c: counter, p: device)
    }

    private func observe(_ s: SyncStamp) {
        if s.t > lastT { lastT = s.t; counter = s.c } else if s.t == lastT { counter = max(counter, s.c) }
    }

    // MARK: starting and stopping

    private func makeSession() -> MCSession {
        let peer = MCPeerID(displayName: myName)
        let s = MCSession(peer: peer, securityIdentity: nil, encryptionPreference: .required)
        s.delegate = self
        session = s
        return s
    }

    /// Shares a sortie: crew nearby see it and can ask to join.
    func share(_ sortie: Sortie) {
        stop()
        Self.backfillStrokes(sortie.id)
        let sortie = AppState.shared.logs.first { $0.id == sortie.id } ?? sortie
        sortieId = sortie.id
        role = .hosting
        flat = SyncCore.flatten(sortie.json)
        clock = loadClock(sortie.id)
        for k in flat.keys where clock[k] == nil { clock[k] = stamp().text }   // what is there now is this iPad's
        saveClock()
        let s = makeSession()
        let mission = AppState.shared.mission(sortie.missionId) ?? [:]
        let label = [AppState.title(mission), AppState.shared.label(sortie)].filter { !$0.isEmpty }.joined(separator: " · ")
        let a = MCNearbyServiceAdvertiser(peer: s.myPeerID, discoveryInfo: ["sortie": sortie.id, "label": String(label.prefix(80))], serviceType: Self.service)
        a.delegate = self
        a.startAdvertisingPeer()
        advertiser = a
        Toaster.shared.show("Sharing \(label) with crew nearby")
    }

    /// A page drawn before strokes were kept as records gets its stroke list from its drawing.
    static func backfillStrokes(_ id: String) {
        guard let log = AppState.shared.logs.first(where: { $0.id == id }) else { return }
        let pages = log.list("sketches")
        guard pages.contains(where: { $0["pkStrokes"] == nil && !Util.str($0["pk"]).isEmpty }) else { return }
        AppState.shared.setLog(id, "sketches", pages.map { p -> JSON in
            guard p["pkStrokes"] == nil, !Util.str(p["pk"]).isEmpty else { return p }
            var q = p
            q["pkStrokes"] = Sketches.strokeRecords(base64: Util.str(p["pk"]))
            return q
        })
    }

    /// Looks for sorties shared nearby (while the crew panel is open, or to find the host again).
    func browse() {
        guard browser == nil else { return }
        let s = session ?? makeSession()
        let b = MCNearbyServiceBrowser(peer: s.myPeerID, serviceType: Self.service)
        b.delegate = self
        b.startBrowsingForPeers()
        browser = b
    }

    func stopBrowsing() {
        guard role == .off else { return }   // a guest keeps looking, to find its host again
        browser?.stopBrowsingForPeers(); browser = nil
        nearby = []
    }

    /// Asks the host to join its sortie.
    func join(_ n: Nearby) {
        if role != .off { stop() }
        if browser == nil { browse() }
        guard let s = session else { return }
        joining = n.sortieId
        sortieId = n.sortieId
        hostPeer = n.id
        let context = try? JSONSerialization.data(withJSONObject: ["device": device, "name": myName])
        browser?.invitePeer(n.id, to: s, withContext: context, timeout: 30)
    }

    /// Ends sharing on this iPad; the sortie stays here as a normal sortie.
    func stop() {
        advertiser?.stopAdvertisingPeer(); advertiser = nil
        browser?.stopBrowsingForPeers(); browser = nil
        session?.disconnect(); session = nil
        role = .off; sortieId = ""; connected = []; lost = []; nearby = []; joining = nil; hostPeer = nil
        accepted = []; flat = [:]; clock = [:]; outbox = [:]
    }

    // MARK: local edits

    /// Called by AppState for every edit of the shared sortie.
    func localChange(after: JSON) {
        var next = SyncCore.flatten(after)
        for (k, v) in flat where (v as? String) == SyncCore.deleted && next[k] == nil { next[k] = v }
        let changes = SyncCore.diff(flat, next)
        guard !changes.isEmpty else { return }
        for (path, value) in changes {
            let s = stamp()
            clock[path] = s.text
            outbox[path] = (value, s)
        }
        flat = next   // tombstones included: they outlive their records
        saveClock()
        sendWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.flush() }
        sendWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)   // a burst of edits goes as one message
    }

    private func flush() {
        guard !outbox.isEmpty else { return }
        let items = outbox.map { [$0.key, $0.value.0, $0.value.1.text] as [Any] }
        outbox = [:]
        send(["t": "changes", "items": items])
    }

    // MARK: messages

    private func send(_ message: JSON, to peers: [MCPeerID]? = nil) {
        guard let s = session, !s.connectedPeers.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        try? s.send(data, toPeers: peers ?? s.connectedPeers, with: .reliable)
    }

    private func receive(_ data: Data, from peer: MCPeerID) {
        guard let m = (try? JSONSerialization.jsonObject(with: data)) as? JSON else { return }
        switch Util.str(m["t"]) {
        case "hello":
            // what the other iPad lacks or has older: send it
            let theirs = (m["clock"] as? [String: String]) ?? [:]
            if Util.str(m["sortie"]) == sortieId, role == .hosting, (m["fresh"] as? Bool) == true {
                sendSnapshot(to: peer)
            } else {
                let newer = clock.filter { path, mine in
                    guard let a = SyncStamp(mine) else { return false }
                    return theirs[path].flatMap(SyncStamp.init).map { $0 < a } ?? true
                }
                let items = newer.map { [$0.key, flat[$0.key] ?? SyncCore.removed, $0.value] as [Any] }
                if !items.isEmpty { send(["t": "changes", "items": items], to: [peer]) }
            }
        case "snapshot":
            guard let sortie = m["sortie"] as? JSON, Util.str(sortie["id"]) == sortieId else { return }
            AppState.shared.adoptShared(sortie: sortie, mission: m["mission"] as? JSON)
            flat = SyncCore.flatten(AppState.shared.logs.first { $0.id == sortieId }?.json ?? sortie)
            clock = (m["clock"] as? [String: String]) ?? [:]
            for (path, value) in (m["tombstones"] as? JSON) ?? [:] { flat[path] = value }
            clock.values.compactMap(SyncStamp.init).forEach(observe)
            saveClock()
            joining = nil
            Toaster.shared.show("Joined \(peer.displayName)'s sortie")
        case "changes":
            let items: [(String, Any, SyncStamp)] = ((m["items"] as? [[Any]]) ?? []).compactMap { i in
                guard i.count == 3, let path = i[0] as? String, let st = (i[2] as? String).flatMap(SyncStamp.init) else { return nil }
                return (path, i[1], st)
            }
            items.forEach { observe($0.2) }
            guard SyncCore.merge(&flat, &clock, items) else { return }
            saveClock()
            // the sketch pages whose strokes changed: their drawings are rebuilt, and the one on screen takes the strokes live
            let pages = Set(items.compactMap { item -> String? in
                let segs = SyncCore.segments(item.0)
                guard segs.count >= 2, segs[0].hasPrefix("sketches#"), segs[1].hasPrefix("pkStrokes") else { return nil }
                return String(segs[0].dropFirst("sketches#".count))
            })
            applyingRemote = true
            AppState.shared.applyShared(sortieId: sortieId, json: SyncCore.unflatten(flat), strokePages: pages)
            applyingRemote = false
            for page in pages {
                let erased = Set(flat.filter { $0.key.hasPrefix("sketches#\(page).pkStrokes#") && ($0.value as? String) == SyncCore.deleted }
                    .map { String($0.key.split(separator: "#").last ?? "") })
                let records = (AppState.shared.logs.first { $0.id == sortieId }?.list("sketches").first { Util.str($0["id"]) == page }?["pkStrokes"] as? [JSON]) ?? []
                SketchPad.shared.mergeRemote(pageId: page, incoming: Sketches.drawing(from: records), erased: erased)
            }
            if role == .hosting, let s = session {   // pass it on to the rest of the crew
                let others = s.connectedPeers.filter { $0 != peer }
                if !others.isEmpty { send(m, to: others) }
            }
            note(items, from: peer)
        default: break
        }
    }

    private func sendSnapshot(to peer: MCPeerID) {
        guard let sortie = AppState.shared.logs.first(where: { $0.id == sortieId }) else { return }
        let tombstones = flat.filter { ($0.value as? String) == SyncCore.deleted }
        send(["t": "snapshot", "sortie": sortie.json, "mission": AppState.shared.mission(sortie.missionId) ?? [:],
              "clock": clock, "tombstones": tombstones], to: [peer])
    }

    /// A word on what came in: new checkpoints and observations by name, the rest as an update.
    private var noteWork: DispatchWorkItem?
    private func note(_ items: [(String, Any, SyncStamp)], from peer: MCPeerID) {
        let added = items.filter { $0.0.split(separator: ".").count == 1 && $0.1 is Double }.map(\.0)
        let what = added.contains { $0.hasPrefix("observations#") } ? "Observation added"
            : added.contains { $0.hasPrefix("entries#") } ? "Checkpoint added"
            : added.contains { $0.hasPrefix("ops#") } ? "OPS check added" : nil
        noteWork?.cancel()
        let w = DispatchWorkItem { Toaster.shared.show((what ?? "Updated") + " by \(peer.displayName)") }
        noteWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (what == nil ? 1.5 : 0.1), execute: w)
    }

    // MARK: the clock table, kept on the iPad so a relaunch still merges right

    private func clockURL(_ id: String) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MissionLog/sync-\(id).json")
    }
    private func loadClock(_ id: String) -> [String: String] {
        (try? Data(contentsOf: clockURL(id))).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: String] } ?? [:]
    }
    private var saveWork: DispatchWorkItem?
    private func saveClock() {
        let id = sortieId, table = clock
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, let data = try? JSONSerialization.data(withJSONObject: table) else { return }
            try? data.write(to: self.clockURL(id), options: .atomic)
        }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }

    private func hello(_ peer: MCPeerID, fresh: Bool) {
        send(["t": "hello", "sortie": sortieId, "fresh": fresh, "clock": clock], to: [peer])
    }
}

// MARK: - MultipeerConnectivity

extension CrewSync: MCSessionDelegate, MCNearbyServiceAdvertiserDelegate, MCNearbyServiceBrowserDelegate {
    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        DispatchQueue.main.async { [self] in
            guard session === self.session else { return }
            let name = peerID.displayName
            switch state {
            case .connected:
                if !connected.contains(name) { connected.append(name) }
                lost.removeAll { $0 == name }
                if role == .off, joining != nil {
                    role = .joined
                    let mine = AppState.shared.logs.first { $0.id == sortieId }
                    if let mine { flat = SyncCore.flatten(mine.json); clock = loadClock(sortieId); joining = nil }
                    hello(peerID, fresh: mine == nil)
                } else {
                    hello(peerID, fresh: false)   // catch up on what each missed
                }
            case .notConnected:
                if connected.contains(name) { lost.append(name) }
                connected.removeAll { $0 == name }
                if role == .off, joining != nil { joining = nil; Toaster.shared.show("Could not join \(name)") }
            default: break
            }
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        DispatchQueue.main.async { [self] in if session === self.session { receive(data, from: peerID) } }
    }
    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}

    /// The host: crew ask to join. Known crew (back in range) come in without asking again.
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?,
                    invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        DispatchQueue.main.async { [self] in
            let info = context.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? JSON } ?? [:]
            let id = Util.str(info["device"])
            if accepted.contains(id) { invitationHandler(true, session); return }
            guard let top = Present.top else { invitationHandler(false, nil); return }
            let alert = UIAlertController(title: "\(peerID.displayName) wants to join",
                                          message: "They will see and edit this sortie with you, live, while you are near each other.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Decline", style: .cancel) { _ in invitationHandler(false, nil) })
            alert.addAction(UIAlertAction(title: "Accept", style: .default) { [self] _ in
                if !id.isEmpty { accepted.insert(id) }
                invitationHandler(true, session)
            })
            top.present(alert, animated: true)
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        DispatchQueue.main.async { [self] in
            guard let info, let sortie = info["sortie"] else { return }
            nearby.removeAll { $0.id == peerID || ($0.name == peerID.displayName && $0.sortieId == sortie) }
            nearby.append(Nearby(id: peerID, name: peerID.displayName, sortieId: sortie, label: info["label"] ?? "Sortie"))
            // a guest that lost its host asks again when it is back in range
            if role == .joined, sortie == sortieId, let s = session, !s.connectedPeers.contains(where: { $0.displayName == peerID.displayName }) {
                hostPeer = peerID
                let context = try? JSONSerialization.data(withJSONObject: ["device": device, "name": myName])
                browser.invitePeer(peerID, to: s, withContext: context, timeout: 30)
            }
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        DispatchQueue.main.async { [self] in nearby.removeAll { $0.id == peerID } }
    }
}

// MARK: - The crew panel

struct CrewPanel: View {
    @ObservedObject var sync = CrewSync.shared
    @ObservedObject var app = AppState.shared
    @State private var name = ""

    var body: some View {
        Form {
            Section {
                TextField("Your name", text: $name)
                    .textInputAutocapitalization(.words).autocorrectionDisabled()
                    .onSubmit { app.setSetting("crewName", name) }
            } header: { Text("You") } footer: { Text("How you appear to the rest of the crew.") }

            switch sync.role {
            case .off:
                Section {
                    if let log = app.activeSortie {
                        Button {
                            app.setSetting("crewName", name)
                            sync.share(log)
                        } label: {
                            Label("Share \(AppState.title(app.activeMission)) · \(app.label(log))", systemImage: "person.2.wave.2")
                        }
                    } else {
                        Text("Open a sortie to share it.").foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Crew nearby can join and edit it with you, live. Only this sortie is shared; your other missions and sorties stay on this iPad.")
                }
                Section {
                    if sync.nearby.isEmpty {
                        HStack(spacing: 10) { ProgressView(); Text("Looking for sorties shared nearby…").foregroundStyle(.secondary) }
                    }
                    ForEach(sync.nearby) { n in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(n.label).font(.body.weight(.semibold))
                                Text("Shared by \(n.name)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if sync.joining == n.sortieId { ProgressView() } else {
                                Button("Join") { app.setSetting("crewName", name); sync.join(n) }.glassButton(prominent: true)
                            }
                        }
                    }
                } header: { Text("Nearby") }
            case .hosting, .joined:
                Section {
                    if sync.connected.isEmpty && sync.lost.isEmpty {
                        Text(sync.role == .hosting ? "Waiting for crew to join…" : "Connecting…").foregroundStyle(.secondary)
                    }
                    ForEach(sync.connected, id: \.self) { n in
                        Label(n, systemImage: "checkmark.circle.fill").foregroundStyle(Theme.green)
                    }
                    ForEach(sync.lost, id: \.self) { n in
                        Label("\(n) · out of range", systemImage: "wifi.exclamationmark").foregroundStyle(.orange)
                    }
                } header: { Text(sync.role == .hosting ? "Sharing with" : "Joined") } footer: {
                    Text("Edits go both ways as they are made. Out of range, each iPad keeps working; what was missed is caught up when you are back together.")
                }
                Section {
                    Button(role: .destructive) { sync.stop() } label: { Label("Stop sharing", systemImage: "xmark.circle") }
                }
            }
        }
        .navigationTitle("Crew sync")
        .onAppear { name = sync.myName; sync.browse() }
        .onDisappear { app.setSetting("crewName", name); sync.stopBrowsing() }
    }
}
