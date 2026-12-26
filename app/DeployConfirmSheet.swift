// Deploy Center — "Put this live now?": one question for every way a deploy starts by hand
// (the footer, a row, the palette). A red risk (`Item.risk`, said by `riskNote`) never holds a deploy back, it only makes Cancel the default: the person decides.
// The sheet knows no CI result; branch CI is shown in the project details, not here.

import SwiftUI

/// The question before a deploy. It never deploys by itself: Deploy calls `onDeploy`, and the caller
/// starts the deploy once the sheet is gone (its `onDismiss`), so a question that follows (a closed
/// deploy window) is not lost while this sheet is still closing.
struct DeployConfirmSheet: View {
    let items: [Item]
    /// Under "All": the same name can be on Vercel and on Render.
    let platforms: Bool
    /// What the builds cost and whether the budget holds (`Store.costNote`, already led by a blank line); empty when unknown.
    var costNote: @MainActor ([Item]) -> String = { _ in "" }
    /// The person's own marks on these projects (a note, "critical"); `Store.confirmMarks`. Empty when there are none.
    var marks: @MainActor ([Item]) -> String = { _ in "" }
    /// Said first, before the usual message (a commit that goes live, say).
    var note: String = ""
    let onDeploy: () -> Void
    /// "Preview instead": set where the platforms can build a preview; the sheet then closes and the caller builds one.
    var onPreview: (() -> Void)? = nil
    /// Which of the projects can be previewed: the others are left out by "Preview instead".
    var canPreview: (Item) -> Bool = { _ in true }
    /// Called with the projects taken off the list just before Deploy / Preview (the window unticks them).
    var onRemoved: ([Item]) -> Void = { _ in }
    /// Set where the newest commit of each project goes live: the waiting pull requests and "tonight" make sense only then.
    var atHead = false
    /// The one commit that goes live where it is not the newest (full sha).
    var upTo: String? = nil
    /// "Tonight at 18:00": plans the deploy (`deploys deploy-at`) instead of starting it.
    var onLater: (([Item]) -> Void)? = nil
    /// Where main is red: go live with the last commit that built instead (offered for a single project only).
    var onLastGreen: ((Item, String) -> Void)? = nil
    /// Which projects the person marked critical (`Store.isCritical`): for one of them, with "Check critical projects" on
    /// in Settings, Claude's "Is this safe to ship?" is asked as the dialog opens. A traffic light, never a stop.
    var critical: (Item) -> Bool = { _ in false }
    @Environment(\.dismiss) private var dismiss
    /// Projects taken off this one deploy; the ticks themselves stay as they are.
    @State private var removed: Set<String> = []
    private var kept: [Item] { items.filter { !removed.contains(Store.key($0)) } }
    private var previewCount: Int { kept.filter(canPreview).count }
    /// Median build seconds per project from the journal (DeployETA), read off the main thread when the sheet opens.
    @State private var medians: [String: Double] = [:]
    /// The middle half of the build times (P25 to P75), for the range beside the median.
    @State private var spreads: [String: ClosedRange<Double>] = [:]
    @ScaledMetric private var rowHeight: CGFloat = 22

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Put this live now?", "Jetzt live schalten?")).font(.headline).accessibilityAddTraits(.isHeader)
            // One line per project, each with a way to leave it out of this deploy (a list of 12 is a list of 12 decisions).
            if items.count > 1 {
                ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(items, id: \.id) { i in
                        let key = Store.key(i)
                        HStack(spacing: 6) {
                            Text(Demo.mask(i.name) + (platforms ? " (\(i.platform.rawValue))" : ""))
                                .strikethrough(removed.contains(key)).foregroundStyle(removed.contains(key) ? .secondary : .primary)
                            Spacer()
                            Button(removed.contains(key) ? L("Add back", "Wieder dazu") : L("Remove", "Entfernen")) {
                                if removed.contains(key) { removed.remove(key) } else { removed.insert(key) }
                            }
                            .buttonStyle(.link).font(.caption)
                            .accessibilityLabel(removed.contains(key) ? L("Add \(Demo.mask(i.name)) back", "\(Demo.mask(i.name)) wieder dazunehmen")
                                                                      : L("Remove \(Demo.mask(i.name)) from this deploy", "\(Demo.mask(i.name)) aus diesem Deploy entfernen"))
                        }
                    }
                }
                }
                // The whole list, scrollable: every project can be seen and taken out.
                .frame(height: min(CGFloat(items.count) * rowHeight, 220))
            }
            ScrollView {
                Text(note + DeployConfirm.message(kept, platforms: platforms) + DeployConfirm.headNote(kept) + DeployConfirm.riskNote(kept) + DeployConfirm.freshnessNote(kept) + DeployConfirm.unchangedNote(kept) + costNote(kept) + marks(kept) + DeployETA.note(kept, medians: medians, spreads: spreads))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 300)
            if atHead || upTo != nil { ParkedHint(items: kept, upTo: upTo) }
            DeployWindowHint()
            EnvChangedConfirm(items: kept)
            DeployChecklist(items: kept)
            ConfirmExtras(items: kept, atHead: atHead)
            if atHead, kept.count == 1, let one = kept.first, critical(one), ClaudeAI.enabled, ShipVerdict.auto {
                ShipVerdictView(item: one)
            }
            // A soft hint, never a stop: the times come from Settings > Deploy window (RiskyTimes).
            if let risky = RiskyTimes.hint(UserDefaults.standard.string(forKey: RiskyTimes.key) ?? "") {
                Label(risky, systemImage: "clock.badge.exclamationmark").font(.callout).foregroundStyle(.orange)
            }
            if atHead {
                MainRedNote(items: kept, onLastGreen: items.count == 1 && onLastGreen != nil ? { i, sha in
                    onLastGreen?(i, sha); dismiss()
                } : nil)
            }
            if atHead, let onLater, !kept.isEmpty {
                let t = DeployLater.next()
                Button(t.tomorrow ? L("Tomorrow at \(t.time) instead", "Stattdessen morgen um \(t.time)") : L("Tonight at \(t.time) instead", "Stattdessen heute Abend um \(t.time)")) {
                    onRemoved(items.filter { removed.contains(Store.key($0)) }); onLater(kept); dismiss()
                }
                .buttonStyle(.link).font(.caption)
                .help(L("Plans one deploy of the commit seen now (deploys deploy-at); it starts only if the branch has not moved by then.",
                        "Plant einen Deploy des jetzt gesehenen Commits (deploys deploy-at); er startet nur, wenn der Branch bis dahin unverändert ist."))
            }
            HStack {
                CopyButton(title: L("Copy list", "Liste kopieren")) { DeployConfirm.message(kept, platforms: platforms) }
                .buttonStyle(.link).font(.caption)
                .help(L("Copies the projects of this deploy as text", "Kopiert die Projekte dieses Deploys als Text"))
                Spacer()
                if let onPreview {
                    Button(previewCount < kept.count ? L("Preview \(previewCount) of \(kept.count) instead", "Stattdessen Vorschau für \(previewCount) von \(kept.count)") : L("Preview instead", "Stattdessen Vorschau")) { onRemoved(items.filter { removed.contains(Store.key($0)) }); onPreview(); dismiss() }
                        .help(L("Builds a preview that is not live", "Baut eine Vorschau, die nicht live ist"))
                }
                // From the list as it opened (items), not what is left: removing a project must not move Return onto "Go live".
                let careful = DeployConfirm.careful(items, marks: marks(items))
                Button(L("Cancel", "Abbrechen")) { dismiss() }.keyboardShortcut(careful ? .defaultAction : .cancelAction)
                Button(items.count > 1 ? L("Go live: \(kept.count)", "\(kept.count) live schalten") : Wording.goLive) { onRemoved(items.filter { removed.contains(Store.key($0)) }); onDeploy(); dismiss() }
                    .disabled(kept.isEmpty)
                    .keyboardShortcut(careful ? KeyboardShortcut("d", modifiers: .command) : .defaultAction)
                    .accessibilityHint(careful ? L("Shortcut Command D", "Kurzbefehl Befehl D") : "")
                // Cancel is the default button then, so Esc needs its own: a hidden twin.
                if careful {
                    Button("") { dismiss() }.keyboardShortcut(.cancelAction)
                        .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
                }
                // ⌘↩ again confirms what ⌘↩ opened (not when the question is a careful one).
                if !careful && !kept.isEmpty {
                    Button("") { onRemoved(items.filter { removed.contains(Store.key($0)) }); onDeploy(); dismiss() }
                        .keyboardShortcut(.return, modifiers: .command)
                        .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
                }
            }
        }
        .padding(20)
        .frame(minWidth: 440, idealWidth: 440)
        .task {
            let (m, s) = await Task.detached(priority: .utility) { DeployETA.table() }.value
            medians = m; spreads = s
        }
    }
}
