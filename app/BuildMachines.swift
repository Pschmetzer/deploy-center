// Deploy Center — The mark in the Costs sheet for a Vercel project with a costly build setting (`deploys build-machines`).
import SwiftUI

struct BuildMachine: Decodable, Sendable {
    let project: String
    let costly: [String]
    let url: String?

    /// The marked projects by name. Read once per opening of the sheet; a failed read marks nothing and is logged.
    static func costlyByName() async -> [String: BuildMachine] {
        guard !Demo.on else { return [:] }
        do {
            let all = try await Tool.json(["build-machines", "--json"], as: [BuildMachine].self, timeout: 120, background: true)
            return Dictionary(all.filter { !$0.costly.isEmpty }.map { ($0.project, $0) }, uniquingKeysWith: { a, _ in a })
        } catch {
            Log.write("build-machines: \(error.localizedDescription)")
            return [:]
        }
    }

    /// The setting in the reader's words; the CLI's words are English.
    static func word(_ setting: String) -> String {
        switch setting {
        case "enhanced machine": return L("Enhanced build machine", "Enhanced-Build-Maschine")
        case "turbo machine": return L("Turbo build machine", "Turbo-Build-Maschine")
        case "elastic machine": return L("Elastic build machine", "Elastic-Build-Maschine")
        case "on-demand concurrent builds": return L("On-demand concurrent builds", "Parallele Builds on demand")
        default: return setting
        }
    }
}

struct BuildMachineMark: View {
    let machine: BuildMachine
    var body: some View {
        let what = machine.costly.map(BuildMachine.word).joined(separator: ", ")
        if let u = machine.url.flatMap(URL.init(string:)) {
            Link(destination: u) { Image(systemName: "bolt.fill") }
                .foregroundStyle(Color.orange).imageScale(.small)
                .help(L("\(what): billed on top. Opens the setting at Vercel.", "\(what): kostet zusätzlich. Öffnet die Einstellung bei Vercel."))
                .accessibilityLabel(L("Costly build setting: \(what)", "Teure Build-Einstellung: \(what)"))
        } else {
            Image(systemName: "bolt.fill").foregroundStyle(Color.orange).imageScale(.small)
                .help(L("\(what): billed on top.", "\(what): kostet zusätzlich."))
                .accessibilityLabel(L("Costly build setting: \(what)", "Teure Build-Einstellung: \(what)"))
        }
    }
}
