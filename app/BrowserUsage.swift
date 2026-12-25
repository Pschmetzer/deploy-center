// Deploy Center — the usage page of the browser: per Claude account its limit and reset (`deploys prs claude accounts`,
// the same data as the footer chip), and next to it the ChatGPT sign-in state. It only shows; nothing is changed, and
// no password, token or cookie value is read.

import SwiftUI

enum BrowserUsageText {
    /// "Week 42 % · resets in 2 d 3 h", or a dash when there are no figures. Pure.
    static func line(_ u: ClaudeProfile.Usage?, now: Double = Date().timeIntervalSince1970) -> String {
        guard let u, u.week != nil else { return "–" }
        let left = ClaudeLimitText.until(u.resetsAt, now: now)
        return L("Week \(ClaudeLimitText.percent(u.week))", "Woche \(ClaudeLimitText.percent(u.week))")
            + (left.isEmpty ? "" : L(" · resets \(left)", " · Reset \(left)"))
    }
}

struct BrowserUsageMenu: View {
    @State private var open = false
    var body: some View {
        Button(L("Usage …", "Nutzung …")) { open = true }
            .popover(isPresented: $open, arrowEdge: .bottom) { BrowserUsageView() }
    }
}

struct BrowserUsageView: View {
    @ObservedObject var account = ClaudeAccountWatch.shared
    @ObservedObject var chat = ChatGPTStatus.shared
    @ObservedObject var cleaner = CloudCleaner.shared
    @State private var profiles: [ClaudeProfile] = []
    @State private var loaded = false

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Claude accounts", "Claude-Konten")).font(.headline)
                if profiles.isEmpty {
                    Text(loaded ? L("No saved account.", "Kein gespeichertes Konto.") : L("Loading …", "Lädt …")).font(.caption).foregroundStyle(.secondary)
                }
                ForEach(profiles) { p in
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Image(systemName: p.active == true ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(p.active == true ? Color.good : Color.secondary)
                            Text(Demo.mask(p.name == "default" ? L("Default", "Standard") : p.name))
                            if let plan = p.plan, !plan.isEmpty { Text(plan).font(.caption).foregroundStyle(.secondary) }
                        }
                        Text(BrowserUsageText.line(p.usage)).font(.caption).foregroundStyle(.secondary)
                        if p.loggedIn == false { Text(L("not signed in", "nicht angemeldet")).font(.caption).foregroundStyle(.orange) }
                    }
                }
                if let l = account.info?.limit, let w = l.unifiedWindows, !w.isEmpty {
                    Divider()
                    Text(L("Signed-in account now", "Jetzt angemeldetes Konto")).font(.subheadline.bold())
                    ForEach(w.keys.sorted(), id: \.self) { k in
                        Text("\(ClaudeLimitText.window(k)): \(ClaudeLimitText.percent(w[k]?.utilization))"
                             + (ClaudeLimitText.until(w[k]?.resetsAt).isEmpty ? "" : " · " + ClaudeLimitText.until(w[k]?.resetsAt)))
                            .font(.caption)
                    }
                }
                if !cleaner.accounts.isEmpty {
                    Divider()
                    Text(L("claude.ai in the browser", "claude.ai im Browser")).font(.subheadline.bold())
                    ForEach(cleaner.accounts) { a in
                        Text(Demo.mask(a.label) + " · " + (cleaner.signedIn(a.id) ? L("signed in", "angemeldet") : L("not signed in", "nicht angemeldet")))
                            .font(.caption)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("ChatGPT").font(.headline)
                Text(chat.text).font(.caption).foregroundStyle(chat.signedIn == true ? Color.successText : Color.secondary)
                Button(L("Check again", "Neu prüfen")) { Task { await chat.refresh() } }
            }
            .frame(width: 200, alignment: .leading)
        }
        .controlSize(.small)
        .padding(12)
        .frame(width: 640, alignment: .leading)
        .task {
            await chat.refresh()
            profiles = (try? await Tool.json(["prs", "claude", "accounts", "--json"], as: [ClaudeProfile].self, timeout: 60)) ?? []
            loaded = true
        }
    }
}
