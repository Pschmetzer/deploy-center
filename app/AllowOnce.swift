// Deploy Center — "Allow auto-deploy for 1 hour" from a row's menu, without opening Settings. The
// script turns it on and takes it back; the guard list shows what is left.

import SwiftUI

extension Store {
    nonisolated static func allowHourArgs(_ item: Item) -> [String]? {
        safeArg(item.name) ? ["autodeploy", "allow", item.platform.cli, item.name, "1"] : nil
    }

    /// Asks for the owner first, like the form in Settings → Guard.
    func allowAutoDeployForAnHour(_ item: Item) async {
        guard let args = Self.allowHourArgs(item),
              await OwnerCheck.confirm(L("allow auto-deploy for 1 h", "Auto-Deploy für 1 h erlauben")) else { return }
        let name = Demo.mask(item.name), key = Self.key(item)
        do {
            _ = try await Tool.run(args, timeout: 120)
            tell(L("\(name): auto-deploy allowed for 1 hour", "\(name): Auto-Deploy 1 Stunde erlaubt"),
                 L("Pushes build by themselves until then.", "Bis dahin bauen Pushes von selbst."), ok: true, key: key)
        } catch {
            tell(L("\(name): auto-deploy not allowed", "\(name): Auto-Deploy nicht erlaubt"),
                 LogTools.maskSecrets(error.localizedDescription), ok: false, key: key)
        }
        await loadAgentStatus()
        await load(item.platform)
    }
}
