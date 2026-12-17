// Sample mode (app/SampleTour.swift): made-up projects, what waits, and a simulated deploy.
import Foundation

func suite_sample_tour() {
    let all = SampleTour.projects
    expect("sample: what waits", all.filter(SampleTour.waits).map(\.name), ["atlas-web", "cedar-docs", "juno-worker", "willow-blog"])
    let ids: Set<String> = ["Vercel/atlas-web", "Render/juno-worker", "Render/nova-api"]
    let b = SampleTour.building(all, ticked: ids)
    expect("sample: only ticked waiting ones build", b.filter { $0.state == .building }.map(\.name), ["atlas-web", "juno-worker"])
    let d = SampleTour.deployed(all, ticked: ids)
    expect("sample: deployed ones are live with nothing waiting", d.filter(SampleTour.waits).map(\.name), ["cedar-docs", "willow-blog"])
    expect("sample: their commits are gone", d.first { $0.name == "atlas-web" }?.commits ?? -1, 0)
    let s = SampleTour.weekSaving(all)
    expect("sample: builds a week that do not run (auto-deploy on saves nothing)", s.builds, 13 + 5 + 8 + 4 + 7)
    expect("sample: their minutes", s.minutes, 13 * 4 + 5 * 7 + 8 * 2 + 4 * 5 + 7 * 3.0)
    expect("sample: unique ids", Set(all.map(\.id)).count, all.count)
}
