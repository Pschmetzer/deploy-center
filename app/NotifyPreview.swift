// Deploy Center — Settings > Notifications: a preview of what a notification says ([dc-task:1127541886]).
// Shows the lock-screen text for a finished and a failed deploy (neutral or not, as set) with made-up names,
// and a button that sends one test notification.

import SwiftUI

struct NotifyPreview: View {
    let neutral: Bool
    @State private var sent: Bool?

    /// Made-up names only: the preview never shows a real project.
    static func samples(neutral: Bool) -> [(title: String, body: String)] {
        [Notify.neutralText(L("example-shop is live", "example-shop ist live"), L("Deployed in 1 min 12 s", "Deployt in 1 Min 12 s"), failed: false, neutral: neutral),
         Notify.neutralText(L("example-api failed", "example-api fehlgeschlagen"), L("Build error in step 3", "Build-Fehler in Schritt 3"), failed: true, neutral: neutral)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("Preview", "Vorschau")).font(.caption).foregroundStyle(.secondary)
            ForEach(Array(Self.samples(neutral: neutral).enumerated()), id: \.offset) { _, n in
                VStack(alignment: .leading, spacing: 1) {
                    Text(n.title).font(.callout.weight(.semibold))
                    Text(n.body).font(.caption).foregroundStyle(.secondary)
                }
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityElement(children: .combine)
            }
            HStack {
                Button(L("Send a test notification", "Test-Mitteilung senden")) {
                    Notify.remind(L("Deploy Center: test", "Deploy Center: Test"), L("This is how a notification looks.", "So sieht eine Mitteilung aus.")) { sent = $0 }
                }
                if let sent {
                    Text(sent ? L("Sent.", "Gesendet.") : L("Not shown: allow Deploy Center in System Settings › Notifications, or quiet hours are on.",
                                                            "Nicht gezeigt: Deploy Center in den Systemeinstellungen › Mitteilungen erlauben, oder die Ruhezeit ist an."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
