// Deploy Center for iPhone — the build costs card in Insights (IDEEN-74 M): 7 and 30 days with the change against the
// time before, and the cost centers of the week, from the Mac's feed. An unknown price gives no number, never 0.

import SwiftUI

struct CostSection: View {
    let costs: PhoneFeed.Costs
    let hideNames: Bool

    private func money(_ v: Double) -> String { CostLogic.money(v, currency: costs.currency) }

    private func line(_ title: String, _ usd: Double?, _ trend: CostLogic.Trend?) -> some View {
        LabeledContent(title) {
            VStack(alignment: .trailing) {
                Text(usd.map(money) ?? "–")
                if let trend { Text(CostLogic.says(trend)).font(.footnote).foregroundStyle(.secondary) }
            }
        }
    }

    var body: some View {
        let week = CostLogic.week(costs.perDayUsd).flatMap { CostLogic.trend(now: $0.now, before: $0.before) }
        // Without builds in the 30 days before there is nothing to compare with.
        let month = (costs.prev30?.builds ?? 0) > 0 ? CostLogic.trend(now: CostLogic.clean(costs.days30?.usd), before: CostLogic.clean(costs.prev30?.usd)) : nil
        let centers = CostLogic.centers(costs.top)
        if CostLogic.clean(costs.usd) != nil || CostLogic.clean(costs.days30?.usd) != nil {
            Section {
                line(L("Last 7 days", "Letzte 7 Tage"), CostLogic.clean(costs.usd), week)
                line(L("Last 30 days", "Letzte 30 Tage"), CostLogic.clean(costs.days30?.usd), month)
                if !hideNames && !centers.isEmpty {
                    ForEach(centers, id: \.center) { c in
                        LabeledContent(c.center, value: "\(money(c.usd)) (\(c.share) %)")
                    }
                    ShareLink(item: CostLogic.centerReport(centers, currency: costs.currency)) {
                        Label(L("Share the cost centers", "Kostenstellen teilen"), systemImage: "square.and.arrow.up")
                    }.managedShare()
                    ShareLink(item: CostLogic.csv(costs.top)) { Label(L("Share as CSV", "Als CSV teilen"), systemImage: "tablecells") }.managedShare()
                }
            } header: { Text(L("Build costs", "Build-Kosten")) } footer: {
                Text(L("From your Mac's deploy journal and its price per minute; the cost centers cover the five dearest projects of the week.",
                       "Aus dem Deploy-Journal deines Macs und seinem Minutenpreis; die Kostenstellen umfassen die fünf teuersten Projekte der Woche."))
            }
        }
    }
}
