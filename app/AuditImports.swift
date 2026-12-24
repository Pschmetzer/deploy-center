// Deploy Center — Deploy history: the audit log of the last 90 days with the imported iPhone logs
// (`deploys audit list`, after `deploys audit import`). Read only.

import SwiftUI

struct AuditImportsButton: View {
    @State private var open = false

    var body: some View {
        Button(L("With iPhone logs …", "Mit iPhone-Protokollen …")) { open = true }
            .help(L("The audit log with the iPhone logs imported on this Mac (deploys audit import)",
                    "Das Audit-Protokoll mit den auf diesem Mac importierten iPhone-Protokollen (deploys audit import)"))
            .sheet(isPresented: $open) { AuditImportsSheet() }
    }
}

struct AuditImportsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("Audit log, 90 days", "Audit-Protokoll, 90 Tage")).font(.headline)
                Spacer()
                Button(L("Done", "Fertig")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let text {
                ScrollView([.vertical, .horizontal]) {
                    Text(text.isEmpty ? L("No entries.", "Keine Einträge.") : text)
                        .font(.callout.monospaced()).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding()
        .frame(width: 720, height: 460)
        .task {
            do {
                let out = String(decoding: try await Tool.run(["audit", "list", "--days", "90"], timeout: 60), as: UTF8.self)
                text = LogTools.maskSecrets(out.trimmingCharacters(in: .whitespacesAndNewlines))
            } catch { text = LogTools.maskSecrets(error.localizedDescription) }
        }
    }
}
