// Deploy Center — the weekly quota of all saved Claude accounts at the foot of the chat's sidebar: one ring for all together,
// a click shows each account with its new quota.

import SwiftUI

struct HubQuota: View {
    let accounts: [StarterAccount]
    @State private var open = false

    /// Free share of the week over all accounts that name their use, each counted the same; nil when none does.
    static func free(_ l: [StarterAccount]) -> Double? {
        let w = l.compactMap(\.week)
        return w.isEmpty ? nil : w.map { 1 - min(max($0, 0), 1) }.reduce(0, +) / Double(w.count)
    }
    static func percent(_ d: Double) -> String { "\(Int((d * 100).rounded(.down))) %" }
    static func line(_ l: [StarterAccount]) -> String {
        let what = l.count == 1 ? L("1 account", "1 Konto") : L("\(l.count) accounts", "\(l.count) Konten")
        return free(l).map { L("\(what): \(percent($0)) of the week free", "\(what): \(percent($0)) der Woche frei") } ?? L("\(what): quota unknown", "\(what): Kontingent unbekannt")
    }

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 8) {
                Text(Self.line(accounts)).font(.callout).lineLimit(1)
                Spacer(minLength: 4)
                let used = 1 - (Self.free(accounts) ?? 1)
                ZStack {
                    Circle().stroke(ChatLook.line, lineWidth: 3)
                    Circle().trim(from: 0, to: used).stroke(Self.colour(used), style: .init(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                }.frame(width: 16, height: 16).accessibilityHidden(true)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(L("Weekly quota of every account", "Wochenkontingent jedes Kontos"))
        .popover(isPresented: $open, arrowEdge: .top) { HubQuotaList(accounts: accounts) }
    }

    static func colour(_ used: Double) -> Color { used >= 0.95 ? .red : used >= 0.8 ? .orange : .blue }
}

struct HubQuotaList: View {
    let accounts: [StarterAccount]
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("Weekly quota", "Wochenkontingent")).font(.headline)
            ForEach(accounts) { a in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(Demo.mask(a.email ?? a.name)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 12)
                        Text(a.week.map { L("\(HubQuota.percent(max(0, 1 - $0))) free", "\(HubQuota.percent(max(0, 1 - $0))) frei") } ?? L("unknown", "unbekannt")).monospacedDigit()
                    }
                    ProgressView(value: min(max(a.week ?? 0, 0), 1)).tint(HubQuota.colour(a.week ?? 0)).accessibilityHidden(true)
                    if let r = a.resetsAt {
                        let when = Date(timeIntervalSince1970: r).formatted(.dateTime.weekday(.abbreviated).hour().minute())
                        Text(L("New quota \(when)", "Neues Kontingent \(when)")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Text(L("Together: the average of all accounts, whatever their plan.", "Zusammen: der Durchschnitt aller Konten, unabhängig vom Abo.")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).frame(width: 320)
    }
}
