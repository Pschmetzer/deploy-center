// Deploy Center — several clips of the video editor (VideoEditor.swift) at once: ⌘-click and ⇧-click in the list and on
// the timeline, then delete, duplicate, copy, speed and mute for all of them, each one step for ⌘Z.

import SwiftUI
import AppKit

enum ClipSelection {
    /// What a click on `uid` chooses, and which clip leads: ⌘ adds or takes away, ⇧ takes all from the leading one.
    static func click(_ uid: UUID, chosen: Set<UUID>, lead: UUID?, order: [UUID], command: Bool, shift: Bool) -> (chosen: Set<UUID>, lead: UUID?) {
        if shift, let lead, let a = order.firstIndex(of: lead), let b = order.firstIndex(of: uid) {
            return (Set(order[min(a, b)...max(a, b)]).union(command ? chosen : []), lead)
        }
        guard command else { return ([uid], uid) }
        var now = chosen
        if now.remove(uid) == nil { now.insert(uid); return (now, uid) }
        return (now, lead != uid ? lead : order.first(where: now.contains))
    }
    /// The leading clip after the list changed its choice: the one just added, else the old one while it is still chosen.
    static func lead(_ old: UUID?, was: Set<UUID>, now: Set<UUID>, order: [UUID]) -> UUID? {
        let added = now.subtracting(was)
        if added.count == 1 { return added.first }
        if let old, now.contains(old) { return old }
        return order.first(where: now.contains)
    }
}

extension VideoProject {
    /// The chosen clips when `lead` is one of several, else it alone.
    func chosen(_ lead: UUID?) -> Set<UUID> {
        guard let lead else { return [] }
        let all = picked.intersection(cuts.map(\.uid))
        return all.count > 1 && all.contains(lead) ? all : [lead]
    }
    func click(_ uid: UUID, lead: inout UUID?) {
        let flags = NSEvent.modifierFlags
        let to = ClipSelection.click(uid, chosen: chosen(lead), lead: lead, order: cuts.map(\.uid), command: flags.contains(.command), shift: flags.contains(.shift))
        picked = to.chosen; lead = to.lead
    }
    /// What the list shows as chosen and what a click there changes.
    func listSelection(_ lead: Binding<UUID?>) -> Binding<Set<UUID>> {
        Binding(get: { self.chosen(lead.wrappedValue) }, set: { now in
            let next = ClipSelection.lead(lead.wrappedValue, was: self.chosen(lead.wrappedValue), now: now, order: self.cuts.map(\.uid))
            self.picked = now; lead.wrappedValue = next
        })
    }

    private func last(_ ids: Set<UUID>) -> UUID? { cuts.last { ids.contains($0.uid) }?.uid }

    func remove(_ ids: Set<UUID>) {
        guard cuts.contains(where: { ids.contains($0.uid) }) else { return }
        edit { cuts.removeAll { ids.contains($0.uid) } }
    }
    /// Each copy right behind its own clip.
    func duplicate(_ ids: Set<UUID>) {
        var used = Set(cuts.map(\.id)), out: [VideoCut] = []
        for c in cuts {
            out.append(c)
            guard ids.contains(c.uid) else { continue }
            var raw = c.raw
            let id = Self.freeID(c.id, used); raw["id"] = id; used.insert(id)
            out.append(VideoCut(raw: raw))
        }
        guard out.count > cuts.count else { return }
        edit { cuts = out }
    }
    func setSpeed(_ ids: Set<UUID>, _ speed: Double) {
        guard cuts.contains(where: { ids.contains($0.uid) && $0.speed != speed }) else { return }
        edit { for i in cuts.indices where ids.contains(cuts[i].uid) && cuts[i].speed != speed { cuts[i].speed = speed } }
    }
    /// Silences the clips on the main track, or brings the silenced ones back.
    func mute(_ ids: Set<UUID>, _ on: Bool) {
        let hit = cuts.indices.filter { ids.contains(cuts[$0].uid) && cuts[$0].primary && (cuts[$0].volume == 0) != on }
        guard !hit.isEmpty else { return }
        edit { for i in hit {
            // Heard again as loud as it was.
            let was = cuts[i].raw["volume"]
            cuts[i].raw["volume"] = on ? 0.0 : cuts[i].raw["volume_unmuted"]
            cuts[i].raw["volume_unmuted"] = on ? was : nil
        } }
    }

    /// The timeline's keys while several clips are chosen; nil leaves the key to the usual handling.
    func keyForMany(_ e: NSEvent, lead: UUID?) -> Bool? {
        let ids = chosen(lead)
        guard ids.count > 1 else { return nil }
        if e.modifierFlags.contains(.command) {
            switch e.charactersIgnoringModifiers {
            case "c": copy(ids)
            case "x": copy(ids); remove(ids)
            case "v": return paste(after: last(ids))
            case "d": duplicate(ids)
            default: return nil
            }
            return true
        }
        guard e.keyCode == 51, deleteKey == nil else { return nil }
        remove(ids)
        return true
    }
}

/// What a right click offers on one of several chosen clips.
struct ManyClipActions: View {
    let p: VideoProject
    let ids: Set<UUID>
    var body: some View {
        Button(L("Duplicate \(ids.count) clips", "\(ids.count) Clips duplizieren")) { p.duplicate(ids) }
        Button(L("Copy \(ids.count) clips", "\(ids.count) Clips kopieren")) { p.copy(ids) }
        Menu(L("Speed", "Tempo")) { ForEach([0.5, 0.75, 1, 1.25, 1.5, 2, 4], id: \.self) { s in Button(s.formatted() + "×") { p.setSpeed(ids, s) } } }
        Button(L("Mute", "Stumm")) { p.mute(ids, true) }
        Button(L("Unmute", "Ton wieder an")) { p.mute(ids, false) }
        Divider()
        Button(L("Delete \(ids.count) clips", "\(ids.count) Clips löschen"), role: .destructive) { p.remove(ids) }
    }
}
