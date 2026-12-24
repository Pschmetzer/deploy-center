// Deploy Center for iPhone — Shortcuts action "Approval status": asks the deploy gate for one project and answers in
// words. It starts nothing and records nothing. (No own Siri phrase: iOS takes ten App Shortcuts, all in use.)

import AppIntents
import Foundation

struct ApprovalStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Approval status"
    static let description = IntentDescription("Whether a project's next deploy has the approvals it needs, as text.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Project") var project: ProjectEntity

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        let store = PhoneStore.shared
        if store.loadedAt == nil { _ = await store.reload() }
        guard let p = store.projects.first(where: { $0.key == project.id }) else {
            throw IntentRejected(text: L("This project is not in the list any more.", "Dieses Projekt ist nicht mehr in der Liste."))
        }
        guard let o = await store.gateAnswer(p, until: Date().addingTimeInterval(20)) else {
            throw IntentRejected(text: L("No answer in time. Open Deploy Center.", "Keine Antwort in der Zeit. Öffne Deploy Center."))
        }
        let names = o.have.map(\.user).joined(separator: ", ")
        let text: String
        if !o.allowed {
            text = ([L("\(p.shownName) is not approved for a deploy:", "\(p.shownName) ist nicht für einen Deploy frei:")] + o.lines).joined(separator: "\n")
        } else if o.need == 0 {
            text = L("\(p.shownName) needs no approval.", "\(p.shownName) braucht keine Freigabe.")
        } else if NameMask.on || PhoneStore.hideNames {
            text = L("\(p.shownName) is approved.", "\(p.shownName) ist freigegeben.")
        } else {
            text = L("\(p.shownName) is approved by \(names).", "\(p.shownName) ist freigegeben von \(names).")
        }
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}
