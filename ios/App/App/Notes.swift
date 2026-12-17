import UIKit
import SwiftUI

/* Notes: a page for the narrative, radio traffic and anything else, with
   tools for writing in the air. Stamp puts the UTC time, CAP grid and
   position at the cursor; the quick entries add a stamped line in one tap;
   Dictate turns speech into text; Scan reads a printed briefing with the
   document camera. Apple Pencil Scribble works here as anywhere. */

/// Drives the text view: where to insert, and the dictation in progress.
final class NotesEditor: ObservableObject {
    weak var view: UITextView?
    var changed: (String) -> Void = { _ in }
    @Published var dictating = false
    private var dictation: (start: Int, length: Int, stamp: String)?

    /// "1432Z · NYC 215 B · N 42° 13.20′ W 71° 36.00′ — "
    static func stamp() -> String {
        var bits = [Zulu.now() + "Z"]
        if let f = LocationService.shared.fresh {
            let grid = CapGrid.name(f.lat, f.lon)
            if !grid.isEmpty { bits.append(grid) }
            bits.append(Coord.format(f.lat, isLat: true) + " " + Coord.format(f.lon, isLat: false))
        }
        return bits.joined(separator: " · ") + " — "
    }

    /// Text at the cursor while typing, else on a new line at the end.
    /// Returns where the inserted text ends (UTF-16 offset).
    @discardableResult
    func insert(_ text: String, newLine: Bool = true, focus: Bool = false) -> Int? {
        guard let tv = view else { return nil }
        let typing = tv.isFirstResponder
        let all = tv.text as NSString
        let range = typing ? tv.selectedRange : NSRange(location: all.length, length: 0)
        let before = all.substring(to: range.location)
        var insert = text
        if newLine, !before.isEmpty, !before.hasSuffix("\n") { insert = "\n" + insert }
        else if !newLine, let last = before.last, !last.isWhitespace { insert = " " + insert }
        let new = all.replacingCharacters(in: range, with: insert)
        tv.text = new
        let caret = range.location + (insert as NSString).length
        tv.selectedRange = NSRange(location: caret, length: 0)
        if focus { tv.becomeFirstResponder() }
        tv.scrollRangeToVisible(tv.selectedRange)
        changed(new)
        return caret
    }

    // MARK: dictation: the words replace themselves as recognition firms them up

    func startDictation() {
        let stamp = Self.stamp()
        guard let end = insert(stamp) else { return }
        dictation = (end, 0, stamp)
        dictating = true
        Dictation.shared.onText = { [weak self] text, final in DispatchQueue.main.async { self?.dictated(text, final: final) } }
        Dictation.shared.onError = { [weak self] message in DispatchQueue.main.async { self?.failed(message) } }
        Dictation.shared.start { [weak self] error in
            DispatchQueue.main.async {
                if let error { self?.failed(error) } else { Toaster.shared.show("Listening · speak, then tap Stop") }
            }
        }
    }

    private func dictated(_ text: String, final: Bool) {
        guard let tv = view, let d = dictation else { return }
        let all = tv.text as NSString
        guard d.start + d.length <= all.length else { stopDictation(); return }
        let new = all.replacingCharacters(in: NSRange(location: d.start, length: d.length), with: text)
        tv.text = new
        dictation = (d.start, (text as NSString).length, d.stamp)
        tv.scrollRangeToVisible(NSRange(location: d.start + (text as NSString).length, length: 0))
        changed(new)
        if final { stopDictation() }
    }

    func stopDictation() {
        guard let d = dictation else { return }
        dictation = nil
        dictating = false
        Dictation.shared.stop()
        // nothing was said: take back the stamp the dictation started with
        if d.length == 0, let tv = view {
            let all = tv.text as NSString
            let stampLen = (d.stamp as NSString).length
            if d.start >= stampLen, all.substring(with: NSRange(location: d.start - stampLen, length: stampLen)) == d.stamp {
                var cut = all.substring(to: d.start - stampLen)
                if cut.hasSuffix("\n") { cut.removeLast() }
                let new = cut + all.substring(from: d.start)
                tv.text = new
                changed(new)
            }
        }
    }

    private func failed(_ message: String) {
        stopDictation()
        if let help = DictationHelp(message: message) { help.present() }
        else { Toaster.shared.show("Dictation stopped · " + message) }
    }

    // MARK: scanning a printed page

    func scan() {
        guard let top = Present.top else { return }
        DocumentScan.present(from: top) { [weak self] result in
            switch result {
            case let .success(r):
                guard r.pages > 0 else { return }   // cancelled
                let text = r.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty { Toaster.shared.show("No text found on the scan"); return }
                self?.insert("— Scanned \(Zulu.now())Z (\(r.pages) \(r.pages == 1 ? "page" : "pages")) —\n" + text + "\n")
                Toaster.shared.show("Scanned text added to the notes")
            case let .failure(e):
                Toaster.shared.show("Could not scan · " + e.localizedDescription)
            }
        }
    }
}

/// When the iPad will not let Mission Log listen: what to switch on and where.
struct DictationHelp {
    let title, intro: String
    let steps: [String]
    let settings: Bool

    init?(message: String) {
        if message.range(of: "kLSRErrorDomain 201|Siri and Dictation are disabled", options: [.regularExpression, .caseInsensitive]) != nil {
            (title, intro, settings) = ("Turn on Dictation", "Dictation is switched off on this iPad, so Mission Log cannot turn speech into text.", false)
            steps = ["Open Settings.", "Go to General › Keyboard.", "Turn on Enable Dictation (Siri can stay off).",
                     "Stay on Wi-Fi for a few minutes while the iPad downloads English speech. After that, dictation works with no signal."]
        } else if message.range(of: "microphone", options: .caseInsensitive) != nil {
            (title, intro, settings) = ("Allow the microphone", "Mission Log is not allowed to use the microphone, so it cannot hear you dictate.", true)
            steps = ["Tap Open Settings.", "Turn on Microphone for Mission Log."]
        } else if message.range(of: "speech recognition is off", options: .caseInsensitive) != nil {
            (title, intro, settings) = ("Allow speech recognition", "Mission Log is not allowed to use speech recognition.", true)
            steps = ["Tap Open Settings.", "Turn on Speech Recognition for Mission Log."]
        } else { return nil }
    }

    func present() {
        let text = intro + "\n\n" + steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        let alert = UIAlertController(title: title, message: text, preferredStyle: .alert)
        if settings {
            alert.addAction(UIAlertAction(title: "Open Settings", style: .default) { _ in
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            })
        }
        alert.addAction(UIAlertAction(title: settings ? "Not now" : "OK", style: .cancel))
        Present.top?.present(alert, animated: true)
    }
}

/// The text view: tapping below the last line moves the cursor down there
/// (blank lines are added up to it, and taken off again when you leave).
struct NotesTextView: UIViewRepresentable {
    let text: String
    let editor: NotesEditor
    let dark: Bool

    func makeCoordinator() -> Coordinator { Coordinator(editor) }

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        let base = UIFont.systemFont(ofSize: 18)
        tv.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: base)
        tv.adjustsFontForContentSizeCategory = true
        tv.backgroundColor = .clear
        tv.textContainerInset = UIEdgeInsets(top: 18, left: 16, bottom: 120, right: 16)
        tv.alwaysBounceVertical = true
        tv.keyboardDismissMode = .interactive
        tv.delegate = context.coordinator
        tv.text = text
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        tap.delegate = context.coordinator
        tap.cancelsTouchesInView = false   // the text view still gets every tap: focus, double-tap to select, the menu
        tv.addGestureRecognizer(tap)
        let caret = context.coordinator.caretTap
        caret.addTarget(context.coordinator, action: #selector(Coordinator.caretTapped(_:)))
        caret.delegate = context.coordinator
        tv.addGestureRecognizer(caret)
        context.coordinator.deferSystemTap(tv)
        editor.view = tv
        return tv
    }

    func updateUIView(_ tv: UITextView, context: Context) {
        tv.textColor = dark ? UIColor(white: 0.92, alpha: 1) : UIColor(red: 0.09, green: 0.13, blue: 0.17, alpha: 1)
        if tv.text != text && !editor.dictating {
            if tv.isFirstResponder {
                // typing here saves at once, so a difference is the crew's: take it, the cursor kept with
                // the text it was in (moved along by what they added before it)
                guard tv.markedTextRange == nil else { return }
                let old = tv.text as NSString, new = text as NSString
                var p = 0
                while p < min(old.length, new.length), old.character(at: p) == new.character(at: p) { p += 1 }
                let sel = tv.selectedRange
                tv.text = text
                let loc = sel.location <= p ? sel.location : max(p, sel.location + new.length - old.length)
                tv.selectedRange = NSRange(location: min(loc, new.length), length: 0)
            } else {
                tv.text = text
            }
        }
        editor.view = tv
    }

    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        let editor: NotesEditor
        init(_ editor: NotesEditor) { self.editor = editor }

        func textViewDidChange(_ tv: UITextView) { editor.changed(tv.text) }

        // MARK: the cursor where the finger was

        /// iOS's own single tap puts the cursor at the nearest word edge. This tap goes first
        /// and, when it applies, puts the cursor on the tapped character instead; the text
        /// view's single tap waits for it to decline, so the word edge is never shown.
        let caretTap = UITapGestureRecognizer()

        @objc func caretTapped(_ g: UITapGestureRecognizer) {
            guard let tv = g.view as? UITextView, let at = tv.closestPosition(to: g.location(in: tv)) else { return }
            if !tv.isFirstResponder { tv.becomeFirstResponder() }
            tv.selectedTextRange = tv.textRange(from: at, to: at)
        }

        /// Ours: a tap in the text that is not on the cursor and not on a selection. Theirs: a tap on
        /// the cursor (the edit menu), on or around a selection, and everything below the text.
        private func caretTapApplies(_ tv: UITextView, _ point: CGPoint) -> Bool {
            let used = tv.layoutManager.usedRect(for: tv.textContainer).maxY + tv.textContainerInset.top
            guard point.y <= used else { return false }
            guard tv.isFirstResponder else { return true }
            guard tv.selectedRange.length == 0, let range = tv.selectedTextRange else { return false }
            return !tv.caretRect(for: range.start).insetBy(dx: -22, dy: -10).contains(point)
        }

        /// The text view's own ways of placing a cursor on a tap (the single tap, the tap-and-a-half, and
        /// the press that refines into a drag) wait for ours to decline. A drag or a hold makes ours fail
        /// at once, so dragging the cursor is unchanged. Its recognizers are made again when editing starts.
        func deferSystemTap(_ tv: UITextView) {
            let placing = ["UITextInteractionNameSingleTap", "UITextInteractionNameTapAndAHalf", "UITextInteractionNameInteractiveRefinement"]
            for g in tv.gestureRecognizers ?? [] where g !== caretTap && placing.contains(g.name ?? "") {
                g.require(toFail: caretTap)
            }
        }

        func textViewDidBeginEditing(_ tv: UITextView) { deferSystemTap(tv) }

        // the blank lines added by a tap below the text go when you leave
        func textViewDidEndEditing(_ tv: UITextView) {
            var t = tv.text ?? ""
            while t.hasSuffix("\n\n") { t.removeLast() }
            if t != tv.text { tv.text = t; editor.changed(t) }
        }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let tv = g.view as? UITextView else { return }
            let point = g.location(in: tv)
            let y = point.y
            let used = tv.layoutManager.usedRect(for: tv.textContainer).maxY + tv.textContainerInset.top
            guard y > used, let font = tv.font else { return }
            let lines = Int(((y - used) / font.lineHeight).rounded(.down))
            guard lines > 0 else { return }
            tv.text += String(repeating: "\n", count: lines)
            tv.selectedRange = NSRange(location: (tv.text as NSString).length, length: 0)
            if !tv.isFirstResponder { tv.becomeFirstResponder() }
            editor.changed(tv.text)
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard g === caretTap, let tv = g.view as? UITextView else { return true }
            return caretTapApplies(tv, g.location(in: tv))
        }


    }
}

struct NotesScreen: View {
    @ObservedObject var app = AppState.shared
    @StateObject private var editor = NotesEditor()
    let dark: Bool
    private var c: MissionsPalette { .of(dark) }

    // [label, text after the stamp, a complete entry (the keyboard stays down)]
    private let quick: [(String, String, Bool)] = [
        ("Ops normal", "Ops normal", true), ("Radio check", "Radio check — ", false), ("Contact", "Contact: ", false),
        ("Freq change", "Freq change to ", false), ("Weather", "Wx: ", false), ("Turbulence", "Turbulence: ", false),
        ("Sighting", "Sighting: ", false)]

    var body: some View {
        if let log = app.activeSortie {
            let notes = log.s("notes")
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Text("Notes").font(.title2.weight(.heavy)).foregroundStyle(c.text)
                    Spacer()
                    Text(meta(notes)).font(.footnote).foregroundStyle(app.saveTrouble ? .red : c.muted)
                }
                .padding(.horizontal, 18).padding(.top, 14)
                HStack(spacing: 8) {
                    tool("Stamp", "clock") { editor.insert(NotesEditor.stamp(), newLine: !(editor.view?.isFirstResponder ?? false), focus: true) }
                    tool(editor.dictating ? "Stop" : "Dictate", editor.dictating ? "stop.circle.fill" : "mic", on: editor.dictating) {
                        if editor.dictating { editor.stopDictation() } else { editor.startDictation() }
                    }
                    tool("Scan text", "doc.viewfinder") { editor.scan() }
                    Spacer()
                }
                .padding(.horizontal, 18).padding(.top, 10)
                .disabled(log.closed)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Text("Quick entries")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(c.muted)
                            .padding(.trailing, 2)
                        ForEach(quick, id: \.0) { q in
                            Button {
                                editor.insert(NotesEditor.stamp() + q.1, newLine: true, focus: !q.2)
                                if q.2 { Toaster.shared.show(q.1 + " noted at " + Zulu.now() + "Z") }
                            } label: {
                                Text(q.0).font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(Capsule().fill(c.blueSoft)).foregroundStyle(c.blue)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 18).padding(.vertical, 8)
                }
                .disabled(log.closed)
                if log.closed {
                    Label("Closed — reopen on Close to edit these notes.", systemImage: "lock.fill")
                        .font(.footnote).foregroundStyle(c.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18).padding(.bottom, 6)
                }
                NotesTextView(text: notes, editor: editor, dark: dark)
                    .disabled(log.closed)
                    .background(c.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(alignment: .topLeading) {
                        if notes.isEmpty {
                            Text("Narrative notes, radio traffic, coordination, anything that does not fit elsewhere. Stamp adds the time, grid and position; the quick entries add a stamped line.")
                                .foregroundStyle(c.muted).padding(.horizontal, 21).padding(.top, 18).allowsHitTesting(false)
                        }
                    }
                    .padding(.horizontal, 14)
                    .ignoresSafeArea(edges: .bottom)
            }
            .background(c.bg)
            .onAppear {
                let id = log.id
                editor.changed = { text in AppState.shared.setLog(id, "notes", text) }
            }
            .onChange(of: app.activeId) { _ in
                if editor.dictating { editor.stopDictation() }
                let id = app.activeId
                editor.changed = { text in AppState.shared.setLog(id, "notes", text) }
            }
            .onDisappear { if editor.dictating { editor.stopDictation() } }
        }
    }

    private func meta(_ text: String) -> String {
        let lines = text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        let words = text.split { $0.isWhitespace || $0.isNewline }.count
        return "\(lines) \(lines == 1 ? "line" : "lines") · \(words) \(words == 1 ? "word" : "words") · \(app.saveSummary)"
    }

    private func tool(_ title: String, _ icon: String, on: Bool = false, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(title, systemImage: icon).font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Capsule().fill(on ? Color.red : c.card))
                .overlay(Capsule().stroke(c.line))
                .foregroundStyle(on ? .white : c.text)
        }
        .buttonStyle(.plain)
    }
}
