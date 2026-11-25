import WebKit
import UIKit

/* Logs from before the app was native. Mission Log used to run as a page in
   a web view at capacitor://localhost, keeping its data in that page's
   IndexedDB and localStorage. On the first launch with nothing in the native
   store, a hidden web view opens a tiny page at the same address (so it sees
   the same storage), reads both copies, and hands the newest to the native
   store. Nothing is written to the web storage; it is left as it was. */
final class WebMigration: NSObject, WKScriptMessageHandler, WKURLSchemeHandler {
    private static var running: WebMigration?
    static var isRunning: Bool { running != nil }
    private var web: WKWebView?
    private let done: (JSON?) -> Void
    private var finished = false

    private init(done: @escaping (JSON?) -> Void) { self.done = done }

    /// Runs when the native store is empty (`done` then gets the newest saved state, if any); otherwise does nothing.
    static func runIfNeeded(_ done: @escaping (JSON?) -> Void) {
        guard (try? MissionStore.shared.load()) == nil else { return }
        let m = WebMigration(done: done)
        running = m
        m.start()
    }

    private func start() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()          // the store the page used
        config.setURLSchemeHandler(self, forURLScheme: "capacitor")
        config.userContentController.add(self, name: "migrate")
        let web = WKWebView(frame: .zero, configuration: config)
        self.web = web
        web.load(URLRequest(url: URL(string: "capacitor://localhost/migrate.html")!))
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in self?.finish(nil) }
    }

    private static let page = """
    <!doctype html><meta charset="utf-8"><script>
    (async () => {
      const out = [];
      try { const r = localStorage.getItem('observer-log-state-v1'); if (r) out.push(r); } catch (e) {}
      try {
        const db = await new Promise(res => {
          const q = indexedDB.open('observer-log', 1);
          q.onupgradeneeded = () => { q.transaction.abort(); };   // there was none: do not make one
          q.onsuccess = () => res(q.result);
          q.onerror = () => res(null);
          q.onblocked = () => res(null);
        });
        if (db) {
          const v = await new Promise(res => {
            try {
              const g = db.transaction('kv', 'readonly').objectStore('kv').get('state');
              g.onsuccess = () => res(g.result); g.onerror = () => res(null);
            } catch (e) { res(null); }
          });
          if (v) out.push(typeof v === 'string' ? v : JSON.stringify(v));
        }
      } catch (e) {}
      window.webkit.messageHandlers.migrate.postMessage(out);
    })();
    </script>
    """

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let data = Data(Self.page.utf8)
        let response = HTTPURLResponse(url: task.request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "text/html; charset=utf-8"])!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        let copies = ((message.body as? [Any]) ?? []).compactMap { $0 as? String }.compactMap { text -> JSON? in
            guard let d = text.data(using: .utf8), let j = (try? JSONSerialization.jsonObject(with: d)) as? JSON, j["logs"] is [Any] else { return nil }
            return j
        }
        let time = { (j: JSON) in Util.num(j["savedAt"]) ?? Util.num(j["updatedAt"]) ?? 0 }
        finish(copies.max { time($0) < time($1) })
    }

    private func finish(_ state: JSON?) {
        guard !finished else { return }
        finished = true
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "migrate")
        web = nil
        WebMigration.running = nil
        done(state)
    }

    /// The saved page state as the native document: missions made for sorties
    /// from before missions existed, every record filled out to today's shape.
    static func adopt(_ st: JSON) {
        var d = Normalize.merge(Blank.state(), st) as! JSON
        let raw = ((st["logs"] as? [Any]) ?? []).compactMap { $0 as? JSON }
        let split: (missions: [JSON], logs: [JSON]) = st["missions"] is [Any]
            ? ((st["missions"] as! [Any]).compactMap { $0 as? JSON }.map { Normalize.merge(Blank.mission(), $0) as! JSON }, raw)
            : Normalize.split(raw)
        var missions = split.missions
        let logs = split.logs.map { raw -> JSON in
            var log = Normalize.log(raw)
            if !missions.contains(where: { Util.str($0["id"]) == Util.str(log["missionId"]) }) {
                var m = Blank.mission()
                if Util.str(log["missionId"]).isEmpty { log["missionId"] = m["id"] } else { m["id"] = log["missionId"] }
                missions.append(m)
            }
            return log
        }
        d["missions"] = missions
        d["logs"] = logs
        AppState.shared.replaceDoc(d)
        Toaster.shared.show("\(logs.count) sortie\(logs.count == 1 ? "" : "s") brought over from the previous version")
    }
}
