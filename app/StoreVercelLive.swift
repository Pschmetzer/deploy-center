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
            let p = item.platform, key = Self.key(item)
            // Busy until Vercel serves it: no second promote and no deploy on the same project meanwhile.
            vercelRollbacks.insert(key)
            defer { vercelRollbacks.remove(key) }
            set(p, item.id, .starting)
            set(p, item.id, .running(L("being put live", "wird live geschaltet")))
            do {
                _ = try await Tool.run([p.cli, "promote", item.id, id, "--yes"], timeout: 120)
            } catch {
                let unsure = (error as? ToolError)?.timedOut == true   // Vercel may have been asked anyway
                set(p, item.id, .idle)
                say(unsure ? L("\(item.name): status unknown", "\(item.name): Status unbekannt")
                           : L("Could not put \(item.name) live", "\(item.name) ließ sich nicht live schalten"),
                    error.localizedDescription, ok: false, project: key, unknown: unsure)
                if unsure { await load(p, fresh: true) }
                return
            }
            // The script leaves the history to the app (DEPLOYS_CALLER=app).
            Journal.append(JournalEntry(platform: p.rawValue, name: item.name, result: "live", seconds: nil,
                                        detail: L("Put the finished build live", "Den fertigen Build live geschaltet"), deployId: id))
            show(Toast(text: L("\(item.name) is being put live", "\(item.name) wird live geschaltet"), ok: true))
            // Vercel was only asked: the page is checked once the build no longer waits, and never rolled back by itself.
            let moved = await servesStaged(item)
            set(p, item.id, .idle)
            if moved, let l = item.link { await checkSite(item, Self.checkLinks(l, healthPaths(item)), mayRollBack: false) }
        }
    }

    /// Reads the list until the finished build no longer waits; false after about three minutes.
    private func servesStaged(_ item: Item) async -> Bool {
        // By the clock: one read of a big account takes minutes, and the row stays busy meanwhile.
        let end = Date().addingTimeInterval(180)
        repeat {
            await load(item.platform, fresh: true)
            guard let now = itemNow(item) else { return false }
            if now.staged == nil, !now.partial { return true }   // a partly read list says nothing about it
            try? await Task.sleep(nanoseconds: Self.pollNanos ?? 10_000_000_000)
        } while Date() < end
        return false
    }

    /// Resumes a paused Vercel project (asked on the row first), after the owner check.
    func unpause(_ asked: Item) {
        Task {
            if OwnerCheck.on, await !OwnerCheck.confirm(L("resume \(asked.name)", "\(asked.name) fortsetzen")) { return }
            guard !refusedAsObserver(), let item = itemNow(asked), item.paused else { return }
            do {
                _ = try await Tool.run([item.platform.cli, "unpause", item.id, "--yes"], timeout: 120)
                Journal.append(JournalEntry(platform: item.platform.rawValue, name: item.name, result: "live", seconds: nil,
                                            detail: L("Resumed the paused project", "Pausiertes Projekt fortgesetzt")))
                show(Toast(text: L("\(item.name) is resumed", "\(item.name) läuft wieder"), ok: true))
                await load(item.platform, fresh: true)
            } catch {
                say(L("Could not resume \(item.name)", "\(item.name) ließ sich nicht fortsetzen"), error.localizedDescription, ok: false, project: Self.key(item))
            }
        }
    }
}
