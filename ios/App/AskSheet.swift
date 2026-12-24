// Deploy Center for iPhone — The deploy question: the target environment large and in colour, then every hint and every
// name in a list that scrolls, then the button. A button only hands over: Face ID or the device code still comes before
// any start.

import SwiftUI

struct AskSheet: View {
    let title: String
    /// What goes to production: a project and its host, or how many projects.
    let target: String
    /// The text of the question, one entry per line; lines starting with "Note:" get a warning sign.
    let lines: [String]
    /// The projects, all of them (no "and 7 more").
    let names: [String]
    /// nil: the deploy is refused, so only "Cancel" is left.
    let confirm: String?
    let disabled: Bool
    /// A second way to start (Render: without the build cache).
    let extra: (String, () -> Void)?
    let onConfirm: () -> Void
    let onCancel: () -> Void
    /// What has to be typed before the buttons work (the "type to confirm" switch or MDM); nil: nothing.
    let mustType: (prompt: String, matches: (String) -> Bool)?
    @State private var typed = ""
    @Environment(\.dynamicTypeSize) private var typeSize

    init(title: String, target: String, lines: [String], names: [String], confirm: String?, disabled: Bool = false,
         extra: (String, () -> Void)? = nil, mustType: (prompt: String, matches: (String) -> Bool)? = nil,
         onConfirm: @escaping () -> Void, cancel: @escaping () -> Void) {
        self.title = title; self.target = target; self.lines = lines; self.names = names; self.confirm = confirm
        self.disabled = disabled; self.extra = extra; self.mustType = mustType; self.onConfirm = onConfirm; self.onCancel = cancel
    }

    var body: some View {
        NavigationStack {
            List {
                // Every deploy from this iPhone goes to production. The word says it, the red is on top of that.
                Section {
                    VStack(spacing: 4) {
                        Label(L("Production", "Produktion"), systemImage: "globe").font(.largeTitle.bold())
                        Text(target).font(.headline)
                    }
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .listRowBackground(Color(Contrast.error.ui))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(L("Target environment: production. \(target)", "Zielumgebung: Produktion. \(target)"))
                    .accessibilityAddTraits(.isHeader)
                }
                if !names.isEmpty {
                    Section(L("Projects (\(names.count))", "Projekte (\(names.count))")) {
                        ForEach(Array(names.enumerated()), id: \.offset) { _, n in Text(n) }
                    }
                }
                Section {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                        let note = l.hasPrefix(L("Note: ", "Hinweis: "))
                        Label { Text(l) } icon: {
                            Image(systemName: note ? "exclamationmark.triangle.fill" : "info.circle")
                                .foregroundStyle(note ? Color.warningText : Color.secondary)
                        }
                    }
                }
                // Only where there is something to start.
                if let mustType, confirm != nil, !disabled {
                    Section(mustType.prompt) {
                        TextField(mustType.prompt, text: $typed)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Cancel", "Abbrechen"), action: onCancel).keyboardShortcut(.cancelAction) }
            }
            .safeAreaInset(edge: .bottom) {
                if let confirm {
                    VStack(spacing: 8) {
                        Button(action: onConfirm) { Text(confirm).frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent)
                        if let extra {
                            Button(action: extra.1) { Text(extra.0).frame(maxWidth: .infinity) }
                                .buttonStyle(.bordered)
                        }
                    }
                    .controlSize(.large).disabled(disabled || mustType.map { !$0.matches(typed) } ?? false)
                    .padding().background(.bar)
                }
            }
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
    }
}
