// Deploy Center — one button for a practice project: a small example repository with a Vercel project, to try
// deploy, rollback and autofix on. `deploys practice` does the work; it only runs after the question here.

import SwiftUI

struct PracticeSection: View {
    @StateObject private var job = ScriptJob()
    @ObservedObject var store: Store
    @State private var name = "deploy-practice"
    @State private var asking = false

    var body: some View {
        Section(L("Practice project", "Übungsprojekt")) {
            TextField(L("Name", "Name"), text: $name)
                .disableAutocorrection(true)
            HStack {
                Button(L("Create practice project …", "Übungsprojekt anlegen …")) { asking = true }
                    .disabled(job.busy || !Self.valid(name))
                if job.busy { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
            }
            Text(L("A tiny example site to try deploy, rollback and autofix without touching a real project. Lower case letters, digits and hyphens.",
                   "Eine kleine Beispielseite, um Deploy, Rollback und Autofix auszuprobieren, ohne ein echtes Projekt anzufassen. Kleinbuchstaben, Ziffern und Bindestriche."))
                .font(.caption).foregroundStyle(.secondary)
            if let m = job.message {
                if job.failed { ErrorText(m) } else { Text(m).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
            }
        }
        .id("practice")
        .confirmationDialog(L("Create the practice project?", "Übungsprojekt anlegen?"), isPresented: $asking, titleVisibility: .visible) {
            Button(L("Create", "Anlegen")) { create() }
            Button(L("Cancel", "Abbrechen"), role: .cancel) {}
        } message: {
            Text(L("Creates the folder “\(name)” in your home folder, a private GitHub repository under your account and a Vercel project linked to it. No build or deploy is started.",
                   "Legt den Ordner „\(name)“ in deinem Benutzerordner an, ein privates GitHub-Repository unter deinem Konto und ein damit verbundenes Vercel-Projekt. Kein Build und kein Deploy wird gestartet."))
        }
    }

    /// What `deploys practice` takes: lower case letters, digits and hyphens, not at either end.
    static func valid(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 60 && !name.hasPrefix("-") && !name.hasSuffix("-")
            && name.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") }
    }

    private func create() {
        Task {
            await job.run {
                try await ScriptJob.output(["practice", name, "--yes"], timeout: 180)
            } then: {
                await store.load(.vercel, fresh: true)
            }
        }
    }
}
