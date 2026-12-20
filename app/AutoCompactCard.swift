// Deploy Center — Settings > Claude > Auto-compact: one limit for every saved Claude account. Long sessions
// re-send their whole history on every call; compacting earlier costs fewer tokens. The work is
// `deploys compact` (lib/autocompact.sh); it writes modelSettings.<model>.autoCompactWindow to each account folder.
import SwiftUI
struct AutoCompactState: Decodable, Equatable {
    struct Folder: Decodable, Equatable, Identifiable { let name: String; let ok: Bool; var id: String { name } }
    let window: Int?
    let folders: [Folder]
    var differing: Int { folders.filter { !$0.ok }.count }
}
struct AutoCompactCard: View {
    @State private var state: AutoCompactState?
    @State private var tokens = 400_000
    @State private var busy = false
    @State private var note: String?
    var body: some View {
        Section(L("Auto-compact limit", "Auto-Komprimieren-Grenze")) {
            Text(L("Compacts a session earlier, so long sessions stop re-sending a huge history. Applied to every saved account and checked every 15 minutes. Takes effect in new sessions.",
                   "Komprimiert eine Session früher, damit lange Sessions keinen riesigen Verlauf mehr mitschicken. Gilt für jedes gespeicherte Konto und wird alle 15 Minuten geprüft. Wirkt in neuen Sessions."))
                .font(.callout).foregroundStyle(.secondary)
            Picker(L("Limit", "Grenze"), selection: $tokens) {
                ForEach([300_000, 400_000, 500_000], id: \.self) { Text("\($0.formatted()) " + L("tokens", "Tokens")).tag($0) }
            }
            HStack {
                Text(summary).font(.callout).foregroundStyle(state?.differing ?? 0 > 0 ? Color.warningText : .primary)
                Spacer()
                if busy { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Apply to all accounts", "Auf alle Konten anwenden")) { Task { await set() } }.disabled(busy)
                if state?.window != nil { Button(L("Stop managing", "Nicht mehr verwalten")) { Task { await off() } }.disabled(busy) }
            }
            if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
        }
        .task { await load() }
    }
    private var summary: String {
        guard let s = state, let w = s.window else { return L("Not managed.", "Nicht verwaltet.") }
        let n = s.folders.count
        return s.differing == 0
            ? L("\(w.formatted()) tokens in all \(n) account folders.", "\(w.formatted()) Tokens in allen \(n) Konto-Ordnern.")
            : L("\(w.formatted()) tokens; \(s.differing) of \(n) account folders differ.", "\(w.formatted()) Tokens; \(s.differing) von \(n) Konto-Ordnern weichen ab.")
    }
    private func load() async {
        state = try? await Tool.json(["compact", "status", "--json"], as: AutoCompactState.self, timeout: 20)
        if let w = state?.window, [300_000, 400_000, 500_000].contains(w) { tokens = w }
    }
    private func set() async {
        busy = true; note = nil
        do { _ = try await Tool.run(["compact", "set", String(tokens)], timeout: 30) }
        catch { note = L("Not all folders could be written (an unreadable settings.json is left alone).", "Nicht alle Ordner ließen sich schreiben (eine unlesbare settings.json bleibt unberührt).") }
        await load(); busy = false
    }
    private func off() async { busy = true; _ = try? await Tool.run(["compact", "off"], timeout: 20); await load(); busy = false }
}
