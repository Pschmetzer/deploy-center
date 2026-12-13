// "About 4 min" (DeployETA.swift): median build times from the journal and the line under the deploy question.
import Foundation

func suite_deploy_eta() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func e(_ name: String, _ platform: String, _ result: String, _ s: Double?, ago: Double = 3600) -> JournalEntry {
        JournalEntry(at: now.addingTimeInterval(-ago), platform: platform, name: name, result: result, seconds: s, detail: nil)
    }
    let j = [e("web", "Vercel", "live", 60), e("web", "vercel", "live", 100), e("web", "Vercel", "live", 80),
             e("api", "Render", "live", 300), e("api", "Render", "failed", 999), e("old", "Vercel", "live", 50, ago: 200 * 86400),
             e("web", "Vercel", "live", nil)]
    let m = DeployETA.medians(j, now: now)
    expect("eta: medians, failures and old or untimed builds left out", m.keys.sorted(), ["render/api", "vercel/web"])
    expect("eta: the median of web", m["vercel/web"] ?? -1, 80.0)
    let both = DeployETA.estimate(["vercel/web", "render/api"], medians: m)
    expect("eta: one after the other", both?.sequential ?? -1, 380.0)
    expect("eta: all at once", both?.parallel ?? -1, 300.0)
    expect("eta: an untimed project counts with the median of the others", DeployETA.estimate(["vercel/web", "vercel/blog"], medians: m)?.sequential ?? -1, 380.0)
    expect("eta: nothing known, nothing said", DeployETA.estimate(["vercel/blog"], medians: m) == nil, true)
    expect("eta: minutes", [DeployETA.minutes(45), DeployETA.minutes(380)], ["45 s", L("6 min", "6 Min.")])
    let web = item(.vercel), two = [item(.vercel), item(.render)]
    let mm = ["vercel/app": 60.0, "render/app": 240.0]
    expect("eta: the note for one", DeployETA.note([web], medians: mm), L("\n\nThe build takes about 60 s (its median).", "\n\nDer Build dauert etwa 60 s (sein Median)."))
    expect("eta: the note for two", DeployETA.note(two, medians: mm),
           L("\n\nAbout 4 min when they build at once (one after the other: 5 min).", "\n\nEtwa 4 Min., wenn sie gleichzeitig bauen (nacheinander: 5 Min.)."))
    expect("eta: no note without times", DeployETA.note([web], medians: [:]), "")
}
