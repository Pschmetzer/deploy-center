// Deploy Center for iPhone — what a provider's own role allows (ideas 74 A34, B121): a Vercel team role, a Render
// workspace role or GitHub's repository permissions decide whether a deploy can work at all, so a button that would
// only earn a 403 is hidden instead. The provider stays the real limit; this only saves a useless tap. Pure.

import Foundation

enum ProviderRole {
    /// Vercel team roles that may create deployments. VIEWER, BILLING and the like may not.
    static let vercelDeploy: Set<String> = ["OWNER", "MEMBER", "DEVELOPER", "ADMIN"]
    /// Vercel roles that may promote and roll back production.
    static let vercelProduction: Set<String> = ["OWNER", "MEMBER", "ADMIN"]

    /// nil role (personal account or not known): yes, the provider decides.
    static func vercelMayDeploy(_ role: String?, production: Bool = false) -> Bool {
        guard let r = role?.uppercased(), !r.isEmpty else { return true }
        return production ? vercelProduction.contains(r) : vercelDeploy.contains(r)
    }

    /// Render workspace roles: Admin and Developer deploy, Viewer does not.
    static func renderMayDeploy(_ role: String?) -> Bool {
        guard let r = role?.lowercased(), !r.isEmpty else { return true }
        return r == "admin" || r == "developer" || r == "owner"
    }

    /// GitHub `permissions` of a repository: push merges and re-runs, admin changes rules.
    static func githubMayPush(_ permissions: [String: Bool]?) -> Bool {
        guard let p = permissions else { return true }
        return p["push"] == true || p["maintain"] == true || p["admin"] == true
    }

    /// The most a key can do, in the app's words: "viewer", "deployer" or "admin".
    static func keyLevel(provider: String, role: String?) -> String? {
        guard let r = role, !r.isEmpty else { return nil }
        switch provider {
        case "vercel": return r.uppercased() == "OWNER" ? "admin" : vercelMayDeploy(r) ? "deployer" : "viewer"
        case "render": return r.lowercased() == "admin" || r.lowercased() == "owner" ? "admin" : renderMayDeploy(r) ? "deployer" : "viewer"
        default: return nil
        }
    }

    /// When the key can do more than the role on this phone needs (B121): a hint, never a block.
    static func excessHint(appRole: String, provider: String, providerRole: String?) -> String? {
        guard let level = keyLevel(provider: provider, role: providerRole) else { return nil }
        let rank = ["viewer": 0, "emergency": 1, "developer": 1, "deployer": 1, "releaseManager": 1, "admin": 2]
        guard let need = rank[appRole], let have = rank[level], have > need else { return nil }
        if appRole == "viewer" {
            return L("This phone only looks, but the \(provider) key can deploy (\(providerRole ?? "")). A key of a Viewer role is enough.",
                     "Dieses iPhone schaut nur, aber der \(provider)-Schlüssel kann deployen (\(providerRole ?? "")). Ein Schlüssel mit Viewer-Rolle reicht.")
        }
        return L("The \(provider) key has the \(providerRole ?? "") role, more than deploying needs. A Member/Developer key is enough.",
                 "Der \(provider)-Schlüssel hat die Rolle \(providerRole ?? ""), mehr als Deployen braucht. Ein Member-/Developer-Schlüssel reicht.")
    }

    static func hiddenReason(provider: String, role: String) -> String {
        L("Your \(provider) role (\(role)) cannot deploy, so the button is hidden.",
          "Deine \(provider)-Rolle (\(role)) kann nicht deployen, darum ist der Knopf ausgeblendet.")
    }
}
