// Deploy Center — The notice above the list when GitHub cannot be read, so the waiting counts are missing.

import SwiftUI
import AppKit

struct GitHubBanner: View {
    @ObservedObject var store: Store
    @AppStorage("mainGithubHintHiddenAt") private var hintHiddenAt = 0.0
    private var hintClosed: Bool { Date().timeIntervalSince1970 - hintHiddenAt < 7 * 86400 }
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    private var ground: Color { Color.orange.opacity(Tint.opacity(0.08, dark: scheme == .dark, highContrast: contrast == .increased)) }

    private var close: some View {
        Button { hintHiddenAt = Date().timeIntervalSince1970 } label: { Image(systemName: "xmark") }
            .buttonStyle(.borderless).help(L("Hide this hint for 7 days", "Hinweis für 7 Tage ausblenden")).accessibilityLabel(L("Hide this hint for 7 days", "Hinweis für 7 Tage ausblenden"))
    }

    /// Without gh or a GitHub login, or with its hourly budget spent, the counts are missing. Say why.
    @ViewBuilder var body: some View {
        if !hintClosed, store.ghMissing {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).accessibilityHidden(true)
                Text(TerminalRun.hasBrew
                     ? L("The GitHub CLI is missing, so the waiting commits and PRs are not counted. In Terminal: brew install gh && gh auth login",
                         "Die GitHub-CLI fehlt, darum werden wartende Commits und PRs nicht gezählt. Im Terminal: brew install gh && gh auth login")
                     : L("The GitHub CLI is missing, so the waiting commits and PRs are not counted. Get Homebrew first (brew.sh), then: brew install gh && gh auth login",
                         "Die GitHub-CLI fehlt, darum werden wartende Commits und PRs nicht gezählt. Hole zuerst Homebrew (brew.sh), dann: brew install gh && gh auth login"))
                    .font(.caption).textSelection(.enabled)
                Spacer()
                CopyButton(title: L("Copy brew install gh && gh auth login", "brew install gh && gh auth login kopieren")) { "brew install gh && gh auth login" }.controlSize(.small)
                if TerminalRun.hasBrew {
                    Button(L("Run brew install gh", "brew install gh ausführen")) { TerminalRun.open("brew install gh") }.controlSize(.small)
                } else {
                    Button(L("Open brew.sh", "brew.sh öffnen")) { SafeLink.open(TerminalRun.brewSite) }.controlSize(.small)
                }
                close
            }
            .modifier(BannerStyle(fill: ground, spoken: L("Warning", "Warnung")))
        } else if !hintClosed, let d = store.doctor, d.githubCli, d.githubLoggedIn == false {
            HStack(spacing: 10) {
                Image(systemName: "person.crop.circle.badge.exclamationmark").foregroundStyle(.orange).accessibilityHidden(true)
                Text(L("GitHub CLI is not logged in, so the waiting commits and PRs cannot be counted. In Terminal: gh auth login",
                       "Die GitHub-CLI ist nicht angemeldet, darum fehlen die Zahlen wartender Commits und PRs. Im Terminal: gh auth login"))
                    .font(.caption).textSelection(.enabled)
                Spacer()
                CopyButton(title: L("Copy gh auth login", "gh auth login kopieren")) { "gh auth login" }.controlSize(.small)
                Button(L("Run in Terminal", "Im Terminal ausführen")) { TerminalRun.open("gh auth login") }.controlSize(.small)
                Button(L("Open Terminal", "Terminal öffnen")) {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"))
                }.controlSize(.small)
                close
            }
            .modifier(BannerStyle(fill: ground, spoken: L("Warning", "Warnung")))
        } else if let b = store.githubBudget, b.remaining < 300 {
            HStack(spacing: 10) {
                Image(systemName: "gauge.with.dots.needle.0percent").foregroundStyle(.orange).accessibilityHidden(true)
                // The time left, counted down once a minute, next to the clock time.
                TimelineView(.everyMinute) { ctx in
                    let reset = Date(timeIntervalSince1970: b.reset)
                    let mins = max(0, Int(ceil(reset.timeIntervalSince(ctx.date) / 60)))
                    Text(L("GitHub's hourly budget is nearly spent (\(b.remaining) of \(b.limit) left). Counts pause until ",
                           "GitHubs Stunden-Kontingent ist fast aufgebraucht (\(b.remaining) von \(b.limit) übrig). Die Zahlen pausieren bis ")
                         + uiTime(reset)
                         + (mins > 0 ? L(" (in \(mins) min).", " (in \(mins) Min).") : L(", back at the next reload.", ", zurück beim nächsten Neuladen.")))
                        .font(.caption)
                }
                Spacer()
            }
            .modifier(BannerStyle(fill: ground, spoken: L("Warning", "Warnung")))
        }
    }
}
