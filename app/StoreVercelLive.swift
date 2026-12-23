// Deploy Center — Store: putting a finished Vercel build live and resuming a paused project, both asked on the row first.

import Foundation

extension Store {
    /// Puts a finished, not yet serving Vercel build live (asked on the row first), after the owner check.
    func promote(_ asked: Item) {
        Task {
            if OwnerCheck.on, await !OwnerCheck.confirm(L("put \(asked.name) live", "\(asked.name) live schalten")) { return }
            // Going live like a deploy does: migrations get their tick, a critical project its typed name.
            guard !refusedAsObserver(), let row = itemNow(asked), row.staged != nil, namesTyped([row], preview: false),
                  let item = itemNow(asked), let id = item.staged, !item.state.isActive else { return }
            do {
                _ = try await Tool.run([item.platform.cli, "promote", item.id, id, "--yes"], timeout: 120)
                show(Toast(text: L("\(item.name) is being put live", "\(item.name) wird live geschaltet"), ok: true))
                await load(item.platform, fresh: true)
            } catch {
                say(L("Could not put \(item.name) live", "\(item.name) ließ sich nicht live schalten"), error.localizedDescription, ok: false, project: Self.key(item))
            }
        }
    }

    /// Resumes a paused Vercel project (asked on the row first), after the owner check.
    func unpause(_ asked: Item) {
        Task {
            if OwnerCheck.on, await !OwnerCheck.confirm(L("resume \(asked.name)", "\(asked.name) fortsetzen")) { return }
            guard !refusedAsObserver(), let item = itemNow(asked), item.paused else { return }
            do {
                _ = try await Tool.run([item.platform.cli, "unpause", item.id, "--yes"], timeout: 120)
                show(Toast(text: L("\(item.name) is resumed", "\(item.name) läuft wieder"), ok: true))
                await load(item.platform, fresh: true)
            } catch {
                say(L("Could not resume \(item.name)", "\(item.name) ließ sich nicht fortsetzen"), error.localizedDescription, ok: false, project: Self.key(item))
            }
        }
    }
}
