// Deploy Center — the part of the video editor (VideoEditor.swift) under the list that has to do with Claude.

import SwiftUI

struct VideoClaudeBar: View {
    @ObservedObject var p: VideoProject
    @State private var request = ""
    /// The session that works on this cut.
    @State private var worker: String?
    /// The file as it is on disk now, when that is another cut than the one on screen.
    @State private var incoming: Incoming?
    /// The version "Keep mine" was said to.
    @State private var kept: Data?
    /// The cuts beside this one, the one picked, and what it would change.
    @State private var variants: [String] = []
    @State private var variant = ""
    @State private var other: Incoming?
    @Environment(\.openWindow) private var openWindow

    private struct Incoming: Equatable { let data: Data, changes: [CutChange] }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let worker {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(L("Claude is working on this cut (session \(worker))", "Claude arbeitet an diesem Schnitt (Sitzung \(worker))")).font(.callout)
                }
                .accessibilityElement(children: .combine)
            }
            if let incoming { changed(incoming) }
            if !variants.isEmpty { picker }
            HStack {
                TextField(L("Tell Claude what to change", "Sag Claude, was sich ändern soll"), text: $request)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(ask)
                Menu(L("Examples", "Beispiele")) {
                    ForEach(ClaudePrompt.examples, id: \.self) { e in Button(e) { request = e } }
                }
                .fixedSize()
                Button(L("Ask Claude", "Claude fragen"), action: ask)
                    .disabled(wish.isEmpty || !p.readable)
                    .help(L("Opens Claude with your wish and the name of this file; you send it there.",
                            "Öffnet Claude mit deinem Wunsch und dem Namen dieser Datei; abgeschickt wird er dort."))
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .task {
            // By content and not by a file handle: that survives a file that is replaced as a whole.
            SessionControlStore.shared.start()
            var turn = 0
            while !Task.isCancelled {
                look()
                lookBeside()
                if turn % 5 == 0 { await lookAtSessions() }
                turn += 1
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onDisappear { VideoClaudeWork.on[p.url.path] = nil }
    }

    private func lookAtSessions() async {
        let path = p.url.path, sessions = ClaudeOnCut.working()
        let who = await Task.detached(priority: .utility) { ClaudeOnCut.who(path, sessions) }.value
        if Task.isCancelled { return }
        VideoClaudeWork.on[path] = who
        if who != worker { worker = who }
    }

    private func look() {
        guard let data = try? Data(contentsOf: p.url), data != p.diskData, data != kept else {
            if incoming != nil { incoming = nil }
            return
        }
        guard let doc = CutDiff.parse(data) else { return }   // half written: the next look has it whole
        let changes = CutDiff.changes(p.claudeDoc, doc)
        let now = changes.isEmpty ? nil : Incoming(data: data, changes: changes)
        if now != incoming { incoming = now }
    }

    private func lookBeside() {
        let folder = p.url.deletingLastPathComponent()
        let found = CutFiles.variants(of: p.url.lastPathComponent, in: (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        if found != variants { variants = found }
        if !variant.isEmpty, !found.contains(variant) { variant = "" }
        var now: Incoming?
        if !variant.isEmpty, let data = try? Data(contentsOf: folder.appendingPathComponent(variant)), let doc = CutDiff.parse(data) {
            now = Incoming(data: data, changes: CutDiff.changes(p.claudeDoc, doc))
        }
        if now != other { other = now }
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Picker(L("Variants", "Varianten"), selection: $variant) {
                    Text(L("Choose …", "Wählen …")).tag("")
                    ForEach(variants, id: \.self) { Text($0).tag($0) }
                }
                .frame(maxWidth: 360)
                if !variant.isEmpty {
                    Button(L("Watch it", "Ansehen")) { openWindow(id: "video", value: p.url.deletingLastPathComponent().appendingPathComponent(variant).path) }
                    Button(L("Take over", "Übernehmen")) {
                        guard let data = other?.data, let doc = CutDiff.parse(data) else { return }
                        p.takeOver(doc)
                        variant = ""
                    }
                    .disabled(other?.changes.isEmpty ?? true)
                }
            }
            if !variant.isEmpty {
                if let other {
                    if other.changes.isEmpty { Text(L("The same as your cut.", "Gleich wie dein Schnitt.")).font(.callout).foregroundStyle(.secondary) }
                    else { CutChangeList(changes: other.changes) }
                } else {
                    Text(L("This file is not a cut.", "Diese Datei ist kein Schnitt.")).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: variant) { lookBeside() }
    }

    private func changed(_ i: Incoming) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("\(p.url.lastPathComponent) changed on disk. From your cut to the file:", "\(p.url.lastPathComponent) wurde geändert. Von deinem Schnitt zur Datei:")).bold()
            CutChangeList(changes: i.changes)
            if p.dirty {
                Text(L("You have unsaved changes. Accept keeps them in a file beside the cut, and ⌘Z brings them back.",
                       "Du hast ungesicherte Änderungen. „Übernehmen“ bewahrt sie in einer Datei daneben auf, und ⌘Z holt sie zurück."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button(L("Accept", "Übernehmen")) { p.acceptFromDisk(); look() }.buttonStyle(.borderedProminent)
                Button(L("Keep mine", "Meinen behalten")) {
                    kept = i.data; incoming = nil; p.dirty = true
                    p.note = L("Kept yours. Save writes it over the changed file.", "Deiner bleibt. „Sichern“ schreibt ihn über die geänderte Datei.")
                }
            }
        }
        .padding(8)
        .background(Color.yellow.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
    }

    private var wish: String { request.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func ask() {
        let w = wish
        guard !w.isEmpty else { return }
        p.askClaude { ClaudePrompt.change($0, w) }
    }
}
