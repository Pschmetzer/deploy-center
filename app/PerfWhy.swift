// Deploy Center — "Why is my Mac slow?" in one sentence (`deploys perf why`): at the top of the performance window, with a
// button that ends the calls of the session that keeps the cores busy, and in front of Siri's "How busy is my Mac?".

import SwiftUI

struct PerfWhy: Decodable, Equatable {
    /// session, cause or none.
    let kind: String
    var session: String? = nil
    var folder: String? = nil
    var run: String? = nil
    var stuck: Bool? = nil
    var cores: Int? = nil
    var minutes: Int? = nil
    var calls: [ControlCall]? = nil
    var what: String? = nil
    var agoMin: Int? = nil

    static func load() async -> PerfWhy? {
        try? await Tool.json(["perf", "why", "--json"], as: PerfWhy.self, timeout: 30)
    }

    func sentence(demo: Bool = Demo.on) -> String {
        switch kind {
        case "session":
            let name = demo ? Demo.mask(folder ?? "") : folder ?? ""
            let n = cores ?? 1, m = minutes
            let cpu = L(n == 1 ? "1 core" : "\(n) cores", n == 1 ? "1 Kern" : "\(n) Kerne")
            let since = m.map { L(" for \($0) min", " seit \($0) Min.") } ?? ""
            if stuck == true {
                let thing = run ?? L("command", "Befehl")
                return L("A hanging \(thing) from session \(name) is using \(cpu)\(since).",
                         "Ein hängender \(thing) aus Sitzung \(name) nutzt \(cpu)\(since).")
            }
            let thing = run.map { " (\($0))" } ?? ""
            return L("Session \(name)\(thing) is using \(cpu)\(since).", "Sitzung \(name)\(thing) nutzt \(cpu)\(since).")
        case "cause":
            let w = demo ? Demo.mask(what ?? "") : what ?? "", ago = agoMin ?? 0
            let when = ago == 0 ? L("just now", "gerade eben") : L("\(ago) min ago", "vor \(ago) Min.")
            return L("The Mac was busy \(when): \(w).", "Der Mac war \(when) ausgelastet: \(w).")
        default:
            return L("Nothing is slowing the Mac down right now.", "Gerade bremst den Mac nichts.")
        }
    }

    /// The calls named in the question are the ones ended (`--pid`): one that starts meanwhile is left alone.
    var abortArgs: [String]? {
        guard kind == "session", let session, let calls, !calls.isEmpty else { return nil }
        return ["control", "abort", session] + calls.flatMap { ["--pid", String($0.pid)] } + ["--yes"]
    }

    var abortList: String {
        (calls ?? []).map { "• " + SessionControlText.span($0.ageS) + ": " + String(SessionControlText.shownCommand($0.command).prefix(100)) }
            .joined(separator: "\n")
    }
}

/// The sentence on top of the performance window. Nothing is ended without the answer to the question.
struct PerfWhyLine: View {
    /// Read again when the guard writes a new reading.
    let tick: Int
    @State private var why: PerfWhy?
    @State private var asked: PerfWhy?
    @State private var error: String?
    @State private var attempt = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let why {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(why.sentence()).font(.callout.weight(.medium)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if why.abortArgs != nil, !Demo.on {
                        Button(L("End calls …", "Aufrufe beenden …")) { asked = why }.controlSize(.small)
                    }
                }
            }
            if let error { Text(error).font(.caption).foregroundStyle(Color.warningText).textSelection(.enabled) }
        }
        .task(id: "\(tick)-\(attempt)") {
            let w = await PerfWhy.load()
            if !Task.isCancelled { why = w }
        }
        .confirmationDialog(L("End these calls?", "Diese Aufrufe beenden?"),
                            isPresented: Binding(get: { asked != nil }, set: { if !$0 { asked = nil } }), presenting: asked) { w in
            Button(L("End calls", "Aufrufe beenden"), role: .destructive) { end(w) }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { w in
            Text(w.abortList + "\n\n" + L("The session itself keeps running.", "Die Sitzung selbst läuft weiter."))
        }
    }

    private func end(_ w: PerfWhy) {
        guard let args = w.abortArgs else { return }
        Task {
            do { _ = try await Tool.run(args, timeout: 60); error = nil }
            catch { self.error = error.localizedDescription }
            attempt += 1
        }
    }
}
