// Deploy Center — Window "App Updates": what has an update waiting, from `deploys updates --json` (lib/x-updates.sh).
// Read on opening and on "Check again" only; nothing is installed, each row's command is there to copy.

import AppKit
import SwiftUI

struct UpdateList: Decodable {
    struct Item: Decodable, Identifiable {
        let source: String; let name: String; let installed: String; let latest: String; let command: String
        var id: String { source + "/" + name }
    }
    let items: [Item]
    let notes: [String]
}

struct AppUpdatesView: View {
    @State private var list: UpdateList?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Updates from Homebrew and the App Store. Nothing is installed here: copy the command and run it.",
                   "Updates aus Homebrew und dem App Store. Hier wird nichts installiert: Befehl kopieren und ausführen."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let e = error { Text(e).foregroundStyle(Color.dangerText).font(.callout) }
            List(list?.items ?? []) { i in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Demo.mask(i.name))
                        Text("\(i.installed) → \(i.latest)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(L("Copy command", "Befehl kopieren")) {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(i.command, forType: .string)
                    }
                }
            }
            if let l = list {
                if l.items.isEmpty { Text(L("Nothing to update.", "Nichts zu aktualisieren.")).foregroundStyle(.secondary) }
                ForEach(l.notes, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
            }
            HStack {
                Button(L("Check again", "Neu prüfen")) { Task { await load() } }.disabled(busy)
                if busy { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
            }
        }
        .padding(16)
        .frame(minWidth: 480, minHeight: 400)
        .task { await load() }
    }

    private func load() async {
        busy = true; defer { busy = false }
        do { list = try await Tool.json(["updates", "--json"], as: UpdateList.self, timeout: 180); error = nil }
        catch { self.error = "\(error.localizedDescription)" }
    }
}

/// Deploy menu → "App Updates …".
struct AppUpdatesCommand: Commands {
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button(L("App Updates …", "App-Updates …")) { openWindow(id: "updates"); NSApp.activate(ignoringOtherApps: true) }
        }
    }
}
