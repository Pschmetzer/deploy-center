// Deploy Center — Store: starts the security check of one project (`deploys check start`).

import Foundation

extension Store {
    /// "Security check": OSV-Scanner, gitleaks and Semgrep on the repo, read-only, in the background.
    func securityCheck(_ i: Item) async {
        guard let repo = i.repo, canCheck(i) else { return }
        let key = Self.key(i), name = Demo.mask(i.name)
        guard Self.safeArg(repo), Self.safeArg(i.ref ?? "main") else {
            tell(L("\(name): security check not started", "\(name): Sicherheits-Check nicht gestartet"), L("The repo or branch name starts with \"-\".", "Repo- oder Branchname beginnt mit \"-\"."), ok: false, key: key)
            return
        }
        scanStarting.insert("check:" + repo); defer { scanStarting.remove("check:" + repo) }
        do {
            _ = try await Tool.run(["check", "start", repo, i.ref ?? "main"], timeout: 60)
            tell(L("\(name): security check started", "\(name): Sicherheits-Check gestartet"),
                 L("OSV-Scanner, gitleaks and Semgrep, read-only", "OSV-Scanner, gitleaks und Semgrep, nur lesend"), ok: true, key: key)
        } catch {
            tell(L("\(name): security check not started", "\(name): Sicherheits-Check nicht gestartet"), error.localizedDescription, ok: false, key: key)
        }
        await loadScanStatus()
    }
}
