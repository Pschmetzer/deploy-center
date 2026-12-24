// Deploy Center — the question before "Other app caches" are deleted: every folder with its size and a tick.
// An unticked folder stays, also next time (`deploys disk cache-keep`).

import SwiftUI

/// `deploys disk clear caches --json`.
struct DiskCachesPlan: Decodable, Equatable {
    struct Item: Decodable, Equatable, Identifiable {
        let name: String
        /// Nil: not measured in time.
        let kb: Int?
        let keep: Bool
        var id: String { name }
    }
    let items: [Item]

    /// What goes: every folder that is not kept.
    func kb(keeping: Set<String>) -> Int { items.reduce(0) { keeping.contains($1.name) ? $0 : $0 + ($1.kb ?? 0) } }

    /// Ticked folders that could not be measured: the total is a floor then.
    func partial(keeping: Set<String>) -> Bool { items.contains { $0.kb == nil && !keeping.contains($0.name) } }

    /// The `cache-keep` calls that save new ticks. A kept folder that is not listed now (its app runs) stays kept.
    func changes(to keeping: Set<String>) -> [[String]] {
        let before = Set(items.filter(\.keep).map(\.name))
        return [("add", keeping.subtracting(before)), ("remove", before.subtracting(keeping))]
            .filter { !$0.1.isEmpty }
            .map { ["disk", "cache-keep", $0.0] + $0.1.sorted() }
    }
}

@MainActor
struct DiskCachesSheet: View {
    @ObservedObject var disk = DiskModel.shared
    @Binding var shown: Bool
    var atMap = false
    @State private var plan: DiskCachesPlan?
    @State private var keeping: Set<String> = []
    @State private var error: String?
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(DiskText.clearTitle("caches")).font(.title3.bold())
            Text(DiskText.clearWhat("caches") + " " + L("An unticked folder stays, also next time.", "Ein abgewählter Ordner bleibt, auch beim nächsten Mal."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let e = error { Text(Demo.fileError(e)).foregroundStyle(Color.dangerText).font(.callout) }
            if let p = plan {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(p.items) { i in row(i) }
                    }
                }
                .frame(height: 320)
                Divider()
                HStack { Text(p.partial(keeping: keeping) ? L("At least", "Mindestens") : L("About", "Etwa")).bold(); Spacer(); Text(DiskText.gb(p.kb(keeping: keeping))).bold().monospacedDigit() }
            } else if error == nil {
                ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt"))
            }
            HStack {
                Spacer()
                Button(L("Cancel", "Abbrechen"), role: .cancel) { shown = false }.keyboardShortcut(.cancelAction)
                if let p = plan {
                    Button(DiskText.clearConfirm("caches", p.kb(keeping: keeping)), role: .destructive) { Task { await delete(p) } }
                        .disabled(saving || disk.clearing != nil || disk.freeing || p.items.allSatisfy { keeping.contains($0.name) })
                }
            }
        }
        .padding(20).frame(width: 520)
        .task { await load() }
    }

    private func row(_ i: DiskCachesPlan.Item) -> some View {
        Toggle(isOn: Binding(get: { !keeping.contains(i.name) },
                             set: { if $0 { keeping.remove(i.name) } else { keeping.insert(i.name) } })) {
            HStack {
                Text(Demo.file(i.name)).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(i.kb.map { DiskText.gb($0) } ?? DiskText.unknown).monospacedDigit()
            }
        }
    }

    private func load() async {
        do {
            let p = try JSONDecoder().decode(DiskCachesPlan.self, from: try await Tool.run(["disk", "clear", "caches", "--json"], timeout: 600))
            keeping = Set(p.items.filter(\.keep).map(\.name))
            plan = p
        } catch { self.error = error.localizedDescription }
    }

    private func delete(_ p: DiskCachesPlan) async {
        saving = true
        do {
            for args in p.changes(to: keeping) { _ = try await Tool.run(args, timeout: 60) }
        } catch {
            // The ticks are not saved: nothing is deleted.
            self.error = error.localizedDescription
            saving = false
            return
        }
        shown = false
        await disk.clear("caches", atMap: atMap)
    }
}
