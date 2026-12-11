import SwiftUI

/// `deploys disk --json`: where the disk space goes, per category.
struct DiskReport: Decodable {
    struct Category: Decodable, Identifiable {
        let id: String
        let kb: Int
        let action: String
        let timedOut: Bool?
        let stale: Bool?
        let freeableKB: Int?
        struct Part: Decodable { let name: String }
        let parts: [Part]?
    }
    let freeKB: Int
    let diskKB: Int
    let usedKB: Int
    let autoKB: Int?
    let unassignedKB: Int?
    let cached: Bool?
    let ageSec: Int?
    let categories: [Category]
}

/// `deploys disk free --json`: the plan (without --yes) or the result (with --yes).
struct DiskFreeResult: Decodable {
    struct Step: Decodable, Identifiable { let id: String; let kb: Int?; let what: String?; let status: String? }
    let deleted: Bool
    let freeKB: Int?
    let estimateKB: Int?
    let freedKB: Int?
    let failed: Int?
    let steps: [Step]
}

enum DiskText {
    static func gb(_ kb: Int) -> String { String(format: "%.1f GB", Double(kb) / 1_048_576) }

    static func name(_ id: String) -> String {
        switch id {
        case "worktrees": return L("Build folders in old worktrees", "Build-Ordner alter Worktrees")
        case "docker": return L("Docker", "Docker")
        case "npm": return L("npm cache", "npm-Cache")
        case "pnpm": return L("pnpm store", "pnpm-Speicher")
        case "yarn": return L("Yarn cache", "Yarn-Cache")
        case "brew": return L("Homebrew cache", "Homebrew-Cache")
        case "bun": return L("bun cache", "bun-Cache")
        case "pip": return L("pip cache", "pip-Cache")
        case "xcode": return L("Xcode DerivedData", "Xcode DerivedData")
        case "simulators": return L("iOS simulators", "iOS-Simulatoren")
        case "caches": return L("Other app caches", "Andere App-Caches")
        case "trash": return L("Trash", "Papierkorb")
        case "claude-projects": return L("Claude Code transcripts", "Claude-Code-Verläufe")
        case "claude-app": return L("Claude app folders", "Ordner der Claude-App")
        case "huggingface": return L("Downloaded models", "Heruntergeladene Modelle")
        case "tmp": return L("Temporary files", "Temporäre Dateien")
        case "dotcache": return L("Other tool caches (.cache)", "Andere Tool-Caches (.cache)")
        case "applications": return L("Apps", "Programme")
        case "library": return L("System library", "System-Library")
        case "snapshots": return L("Local snapshots", "Lokale Snapshots")
        case "clean": return L("Old worktrees and Docker build cache", "Alte Worktrees und Docker-Build-Cache")
        case "worktrees-done": return L("Finished Claude worktrees", "Fertige Claude-Worktrees")
        case "worktrees-merged": return L("Merged project folders (worktrees)", "Gemergte Projektordner (Worktrees)")
        case "deps": return L("node_modules of idle projects", "node_modules ruhender Projekte")
        case "transcripts": return L("Old Claude Code transcripts", "Alte Claude-Code-Verläufe")
        default: return id
        }
    }

    /// Categories with their own delete button (`deploys disk clear <id>`).
    static let clearable: Set<String> = ["docker", "caches", "pip", "bun", "trash", "worktrees-merged"]
    static func clearWhat(_ id: String) -> String {
        switch id {
        case "docker": return L("Every unused Docker image and the whole build cache. Containers and volumes stay; images come back with the next pull or build.", "Alle ungenutzten Docker-Images und der ganze Build-Cache. Container und Volumes bleiben; Images kommen beim nächsten Pull oder Build wieder.")
        case "caches": return L("App caches in ~/Library/Caches, except those of running apps and Apple's. Apps rebuild them; the first start may be slower.", "App-Caches in ~/Library/Caches, außer denen laufender Apps und Apples. Apps legen sie neu an; der erste Start kann langsamer sein.")
        case "pip": return L("pip's download cache. Packages are downloaded again when needed.", "Der Download-Cache von pip. Pakete werden bei Bedarf neu geladen.")
        case "bun": return L("bun's download cache. Packages are downloaded again when needed.", "Der Download-Cache von bun. Pakete werden bei Bedarf neu geladen.")
        case "trash": return L("Everything in the Trash, for good. This cannot be undone.", "Alles im Papierkorb, endgültig. Das lässt sich nicht rückgängig machen.")
        case "worktrees-merged": return L("Worktree folders next to your projects whose PR is merged on GitHub with exactly this commit, without changes and not in use. Only the folder goes; branches and commits stay.", "Worktree-Ordner neben deinen Projekten, deren PR auf GitHub mit genau diesem Stand gemergt ist, ohne Änderungen und nicht in Benutzung. Nur der Ordner geht; Branches und Commits bleiben.")
        default: return ""
        }
    }

    static func rule(_ c: DiskReport.Category) -> String {
        switch c.id {
        case "trash": return L("Empty it in Finder", "Im Finder leeren")
        case "claude-projects": return L("Older than 14 days: the button (cleanupPeriodDays sets the days); memory stays", "Älter als 14 Tage: räumt der Knopf (cleanupPeriodDays legt die Tage fest); Memory bleibt")
        case "worktrees-merged": return L("PR merged on GitHub, no changes, not in use; branches stay", "PR auf GitHub gemergt, keine Änderungen, nicht in Benutzung; Branches bleiben")
        case "claude-app": return L("Sessions' folders: delete old sessions in the Claude app", "Ordner der Sessions: alte Sessions in der Claude-App löschen")
        case "huggingface", "applications", "library": return L("Stays", "Bleibt")
        case "snapshots": return L("macOS keeps them; installing or cancelling a pending update frees one", "macOS behält sie; ein anstehendes Update installieren oder abbrechen gibt einen frei")
        case "tmp": return L("Entries older than 3 days that no process uses", "Einträge älter als 3 Tage, die kein Prozess nutzt")
        case "docker": return L("Build cache and dangling images; volumes stay", "Build-Cache und verwaiste Images; Volumes bleiben")
        default: return c.action == "auto" ? L("Freed by the button", "Räumt der Knopf") : L("You decide", "Entscheidest du")
        }
    }
}

/// Shared disk state: free space polled every minute (cheap, from the volume), the category report
/// and the free-space run, so the header pill and the window show the same numbers.
@MainActor
final class DiskModel: ObservableObject {
    static let shared = DiskModel()
    @Published var freeBytes: Int64?
    @Published var totalBytes: Int64?
    @Published var report: DiskReport?
    @Published var plan: DiskFreeResult?
    @Published var measuring = false
    @Published var freeing = false
    @Published var preparing = false
    @Published var clearing: String?
    /// Merged worktrees next to the projects (`disk clear worktrees-merged`), checked against GitHub; slow, so on its own.
    @Published var merged: DiskReport.Category?
    @Published var checkingMerged = false
    @Published var error: String?
    @Published var done: String?
    private var timer: Timer?

    enum Level { case ok, low, critical }
    /// Below 15 GB macOS and builds start failing; below 40 GB it fills within days here.
    var level: Level {
        guard let f = freeBytes else { return .ok }
        let gb = Double(f) / 1_073_741_824
        return gb < 15 ? .critical : (gb < 40 ? .low : .ok)
    }
    var color: Color { level == .critical ? .red : (level == .low ? .orange : .green) }
    var freeText: String { freeBytes.map { String(format: "%.1f GB", Double($0) / 1_073_741_824) } ?? "–" }
    var usedFraction: Double {
        guard let f = freeBytes, let t = totalBytes, t > 0 else { return 0 }
        return min(1, max(0, 1 - Double(f) / Double(t)))
    }
    /// What the button frees, per the last report.
    var autoKB: Int { report?.categories.filter { $0.action == "auto" }.reduce(0) { $0 + ($1.freeableKB ?? $1.kb) } ?? 0 }

    func start() {
        guard timer == nil else { return }
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in Task { @MainActor in DiskModel.shared.poll() } }
    }

    func poll() {
        // The plain available capacity, as df shows it: purgeable space is not counted as free.
        let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey])
        if let a = v?.volumeAvailableCapacity { freeBytes = Int64(a) }
        if let t = v?.volumeTotalCapacity { totalBytes = Int64(t) }
    }

    func load(refresh: Bool) async {
        measuring = true; error = nil; defer { measuring = false }
        do { report = try JSONDecoder().decode(DiskReport.self, from: try await Tool.run(["disk", "--json"] + (refresh ? ["--refresh"] : []), timeout: 600)) }
        catch { self.error = "\(error.localizedDescription)" }
        poll()
    }

    /// The plan for the confirmation; true when there is one to show.
    func prepare() async -> Bool {
        preparing = true; error = nil; done = nil; defer { preparing = false }
        do {
            plan = try JSONDecoder().decode(DiskFreeResult.self, from: try await Tool.run(["disk", "free", "--json"], timeout: 600))
            return true
        } catch { self.error = "\(error.localizedDescription)"; return false }
    }

    struct ClearPlan: Decodable { let kb: Int; let count: Int? }
    func loadMerged() async {
        guard !checkingMerged else { return }
        checkingMerged = true; defer { checkingMerged = false }
        if let p = try? JSONDecoder().decode(ClearPlan.self, from: try await Tool.run(["disk", "clear", "worktrees-merged", "--json"], timeout: 900)) {
            merged = DiskReport.Category(id: "worktrees-merged", kb: p.kb, action: "manual", timedOut: nil, stale: nil, freeableKB: nil, parts: nil)
        }
    }

    /// One category on its own: `deploys disk clear <id> --yes`.
    func clear(_ id: String) async {
        clearing = id; error = nil; done = nil
        do {
            let r = try JSONDecoder().decode(DiskFreeResult.self, from: try await Tool.run(["disk", "clear", id, "--yes", "--json"], timeout: 3600))
            let gb = DiskText.gb(r.freedKB ?? 0)
            done = DiskText.name(id) + ": " + L("\(gb) freed", "\(gb) freigegeben") + ((r.failed ?? 0) > 0 ? L(" (not everything could be removed)", " (nicht alles ließ sich entfernen)") : "")
        } catch { self.error = DiskText.name(id) + ": " + error.localizedDescription }
        clearing = nil
        poll()
        if id == "worktrees-merged" { merged = nil; await loadMerged() }
        await load(refresh: false)
    }

    func free() async {
        freeing = true; error = nil; done = nil
        do {
            let r = try JSONDecoder().decode(DiskFreeResult.self, from: try await Tool.run(["disk", "free", "--yes", "--json"], timeout: 3600))
            let gb = DiskText.gb(r.freedKB ?? 0)
            done = L("Freed \(gb)", "\(gb) freigegeben") + ((r.failed ?? 0) > 0 ? L(", \(r.failed!) steps failed", ", \(r.failed!) Schritte fehlgeschlagen") : "")
            Notify.post(L("Disk space freed", "Speicher freigegeben"),
                        L("\(gb) freed, \(DiskText.gb(r.freeKB ?? 0)) free now.", "\(gb) freigegeben, jetzt \(DiskText.gb(r.freeKB ?? 0)) frei."))
        } catch { self.error = L("Freeing failed: ", "Freigeben fehlgeschlagen: ") + error.localizedDescription }
        freeing = false
        poll()
        await load(refresh: false)
    }
}

/// The confirmation before anything is deleted: the plan, step by step.
struct DiskFreeConfirm: View {
    @ObservedObject var disk = DiskModel.shared
    @Binding var shown: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Free disk space?", "Platz freigeben?")).font(.title3.bold())
            Text(L("What comes back on the next install or build, plus Claude Code transcripts older than 14 days (those sessions can no longer be resumed). The Trash, Docker volumes, Claude memory and your code stay.",
                   "Was beim nächsten Installieren oder Bauen wiederkommt, dazu Claude-Code-Verläufe älter als 14 Tage (diese Sessions lassen sich nicht mehr fortsetzen). Papierkorb, Docker-Volumes, Claude-Memory und dein Code bleiben."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(disk.plan?.steps ?? []) { s in
                HStack { Text(DiskText.name(s.id)); Text(s.what ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1); Spacer(); Text(DiskText.gb(s.kb ?? 0)).monospacedDigit() }
            }
            Divider()
            HStack { Text(L("About", "Etwa")).bold(); Spacer(); Text(DiskText.gb(disk.plan?.estimateKB ?? 0)).bold().monospacedDigit() }
            HStack {
                Spacer()
                Button(L("Cancel", "Abbrechen"), role: .cancel) { shown = false }.keyboardShortcut(.cancelAction)
                Button(L("Free space", "Platz freigeben"), role: .destructive) { shown = false; Task { await disk.free() } }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 480)
    }
}

/// Header of the main window: free space, always visible, coloured by how tight it is, with the button.
struct DiskPill: View {
    @ObservedObject var disk = DiskModel.shared
    @Environment(\.openWindow) private var openWindow
    @State private var confirming = false

    var body: some View {
        HStack(spacing: 8) {
            Button { openWindow(id: "clean"); NSApp.activate(ignoringOtherApps: true) } label: {
                HStack(spacing: 6) {
                    Image(systemName: disk.level == .ok ? "internaldrive" : "exclamationmark.triangle.fill")
                    Text(L("Disk: \(disk.freeText) free", "Speicher: \(disk.freeText) frei")).monospacedDigit().fontWeight(.semibold)
                }
                .foregroundStyle(disk.level == .ok ? Color.primary : Color.white)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(disk.level == .ok ? disk.color.opacity(0.18) : disk.color))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(L("Free space on this Mac, checked every minute. Click for the details.", "Freier Platz auf diesem Mac, jede Minute geprüft. Klick zeigt die Details."))

            if disk.freeing {
                ProgressView().controlSize(.small)
                Text(L("Freeing …", "Wird freigegeben …")).foregroundStyle(.secondary)
            } else {
                Button {
                    Task { if await disk.prepare() { confirming = true } }
                } label: {
                    Label(L("Free space", "Freigeben"), systemImage: "trash")
                }
                .buttonStyle(.borderedProminent)
                .tint(disk.level == .ok ? .accentColor : disk.color)
                .controlSize(.small)
                .disabled(disk.preparing)
            }
        }
        .font(.callout)
        .padding(.trailing, 8)
        .task { disk.start() }
        .sheet(isPresented: $confirming) { DiskFreeConfirm(shown: $confirming) }
    }
}

/// The "Disk space" section: how full, what the button frees (on top), then the categories by who decides.
struct DiskSpaceSection: View {
    @ObservedObject var disk = DiskModel.shared
    @State private var confirming = false
    @State private var toClear: DiskReport.Category?

    private func cats(_ r: DiskReport, _ actions: Set<String>) -> [DiskReport.Category] {
        r.categories.filter { actions.contains($0.action) && ($0.kb > 0 || ($0.id == "snapshots" && !($0.parts ?? []).isEmpty)) }.sorted { $0.kb > $1.kb }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // How full: big number and bar.
            HStack(alignment: .firstTextBaseline) {
                Text(L("Disk space", "Speicher")).font(.title2.bold())
                Spacer()
                Text(disk.freeText).font(.system(size: 28, weight: .bold)).monospacedDigit().foregroundStyle(disk.color)
                Text(L("free", "frei")).foregroundStyle(.secondary)
            }
            ProgressView(value: disk.usedFraction).tint(disk.color)
            if let t = disk.totalBytes {
                Text(L("of \(String(format: "%.0f GB", Double(t) / 1_073_741_824)), checked every minute",
                       "von \(String(format: "%.0f GB", Double(t) / 1_073_741_824)), jede Minute geprüft"))
                    .font(.caption).foregroundStyle(.secondary)
            }

            // What the button does, first.
            HStack(spacing: 12) {
                Image(systemName: "sparkles").font(.title2).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    if disk.report != nil {
                        Text(L("The button frees at least \(DiskText.gb(disk.autoKB))", "Der Knopf räumt mindestens \(DiskText.gb(disk.autoKB)) frei")).font(.headline)
                    } else {
                        Text(L("Measuring what can go …", "Wird gemessen, was weg kann …")).font(.headline)
                    }
                    Text(L("Plus finished Claude worktrees (PR merged on GitHub, no changes, not in use), node_modules of idle projects and Claude transcripts older than 14 days. Shows the list and asks first.", "Dazu fertige Claude-Worktrees (PR auf GitHub gemergt, keine Änderungen, nicht in Benutzung), node_modules ruhender Projekte und Claude-Verläufe älter als 14 Tage. Zeigt die Liste und fragt vorher."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if disk.freeing || disk.preparing { ProgressView().controlSize(.small) }
                Button(L("Free space …", "Platz freigeben …")) { Task { if await disk.prepare() { confirming = true } } }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(disk.freeing || disk.preparing)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.10)))

            if let e = disk.error { Text(e).foregroundStyle(Color.dangerText).font(.callout) }
            if let d = disk.done { Label(d, systemImage: "checkmark.circle.fill").foregroundStyle(.green) }

            if let r = disk.report {
                group(L("Freed by the button", "Räumt der Knopf"), "arrow.3.trianglepath", cats(r, ["auto"]))
                group(L("You decide", "Entscheidest du"), "hand.raised", (disk.merged.map { [$0] } ?? []) + cats(r, Set(r.categories.map(\.action)).subtracting(["auto", "never"])))
                if disk.checkingMerged {
                    ProgressView(L("Checking worktrees against GitHub …", "Worktrees werden mit GitHub abgeglichen …")).controlSize(.small)
                }
                group(L("Stays", "Bleibt"), "lock", cats(r, ["never"]))
                if let u = r.unassignedKB, u > r.usedKB / 10 {
                    Label(L("Not assigned: \(DiskText.gb(u)) (other users, system data, snapshots, folders not measured here)",
                            "Nicht zugeordnet: \(DiskText.gb(u)) (andere Benutzer, Systemdaten, Snapshots, hier nicht gemessene Ordner)"),
                          systemImage: "questionmark.folder")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let a = r.cached, a, let age = r.ageSec {
                    Text(L("Measured \(age / 60) min ago", "Vor \(age / 60) Min. gemessen")).font(.caption).foregroundStyle(.secondary)
                }
            } else if disk.measuring {
                ProgressView(L("Measuring … (up to 2 minutes)", "Wird gemessen … (bis zu 2 Minuten)"))
            }
            Button(L("Measure again", "Neu messen")) { Task { await disk.load(refresh: true) } }.disabled(disk.measuring || disk.freeing)
        }
        .task { disk.start(); if disk.report == nil { await disk.load(refresh: false) } }
        .task { if disk.merged == nil { await disk.loadMerged() } }
        .sheet(isPresented: $confirming) { DiskFreeConfirm(shown: $confirming) }
        .alert(toClear.map { L("Delete \(DiskText.name($0.id))?", "\(DiskText.name($0.id)) löschen?") } ?? "",
               isPresented: Binding(get: { toClear != nil }, set: { if !$0 { toClear = nil } }), presenting: toClear) { c in
            Button(L("Delete about \(DiskText.gb(c.kb))", "Etwa \(DiskText.gb(c.kb)) löschen"), role: .destructive) { Task { await disk.clear(c.id) } }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: { c in Text(DiskText.clearWhat(c.id)) }
    }

    @ViewBuilder private func group(_ title: String, _ icon: String, _ items: [DiskReport.Category]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label(title, systemImage: icon).font(.headline)
                    Spacer()
                    Text(DiskText.gb(items.reduce(0) { $0 + $1.kb })).font(.headline).monospacedDigit().foregroundStyle(.secondary)
                }
                ForEach(items) { c in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(DiskText.name(c.id))
                            Text(DiskText.rule(c)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(c.id == "snapshots" ? L("\(c.parts?.count ?? 0) snapshots", "\(c.parts?.count ?? 0) Snapshots") : DiskText.gb(c.kb) + ((c.timedOut ?? false) ? (c.stale ?? false ? " ⏱" : "+") : ""))
                            .monospacedDigit()
                            .help((c.timedOut ?? false) ? L("Time ran out while measuring: an older or partial number", "Beim Messen lief die Zeit ab: eine ältere oder unvollständige Zahl") : "")
                        if DiskText.clearable.contains(c.id) && c.kb > 0 {
                            if disk.clearing == c.id {
                                ProgressView().controlSize(.small).frame(width: 110)
                            } else {
                                Button(c.id == "docker" ? L("Delete all unused …", "Alles Ungenutzte …") : L("Delete …", "Löschen …"), role: .destructive) { toClear = c }
                                    .controlSize(.small).frame(width: 110, alignment: .trailing)
                                    .disabled(disk.clearing != nil || disk.freeing)
                            }
                        }
                    }
                    .padding(.leading, 24)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.06)))
        }
    }
}
