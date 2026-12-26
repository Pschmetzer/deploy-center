// Deploy Center — the Mac side of talking through the iPhone (docs/REMOTE.md, "Talk"): after `talk.open` it takes what the
// phone heard (`say.<id>`), asks the chat and writes the answers and the updates into `talk.feed`, which the phone reads out.

import CryptoKit
import Foundation

@MainActor final class HeadphonePhone {
    static let shared = HeadphonePhone()
    private struct Grant { let dev: String, key: P256.Signing.PublicKey, until: Date; var last = 0 }
    private var grant: Grant?
    private var feed = TalkFeed(session: "")
    private var queue: Task<Void, Never>?

    /// Ends by itself after some hours, and at once when the phone is unpaired or its sessions are switched off.
    var open: Bool {
        guard let g = grant else { return false }
        let m = RemoteModel.shared
        if g.until < Date() || m.classes["session"] == false || !m.devices.contains(where: { $0.id == g.dev }) { close(); return false }
        return true
    }

    /// `id`: the command that opened it, checked by `deploys remote exec` (signature, class, age).
    func start(id: String, dev: String, key: String?) async {
        guard let k = key.flatMap(TalkSay.key) else { return }
        await RemoteModel.shared.refresh()
        queue?.cancel()
        grant = Grant(dev: dev, key: k, until: Date().addingTimeInterval(Double(TalkSay.maxHours) * 3600))
        feed = TalkFeed(session: id)
        add(L("Connected to your Mac.", "Mit deinem Mac verbunden."), lang: L("en-US", "de-DE"), answer: false)
    }
    func close() { grant = nil; queue?.cancel(); queue = nil }

    func add(_ text: String, lang: String, answer: Bool) {
        guard grant != nil else { return }
        feed.add(text, lang: lang, answer: answer, now: Int(Date().timeIntervalSince1970))
        if let d = try? JSONEncoder().encode(feed) { PhoneLink.writeItem(TalkFeed.item, d, label: "Deploy Center: read out on the iPhone") }
    }

    func take(_ account: String) {
        guard open, let g = grant, let d = PhoneLink.readItem(account),
              let s = TalkSay.open(d, session: feed.session, key: g.key, after: g.last, now: Int(Date().timeIntervalSince1970)) else { return }
        grant?.last = s.n
        PhoneLink.deleteItem(account)
        // One after the other: the chat takes one message at a time.
        let before = queue
        queue = Task {
            await before?.value
            guard !Task.isCancelled else { return }
            let de = s.lang.hasPrefix("de")
            guard let (text, action) = await HeadphoneTalk.shared.ask(s.text) else {
                add(de ? "Der Chat antwortet noch. Versuch es gleich noch einmal." : "The chat is still answering. Try again in a moment.", lang: s.lang, answer: true); return
            }
            // Live needs its own signed command with the exact commit; a voice from the phone does not replace it.
            let hint = action.map { de ? " Für \($0.project) bestätigst du das in der App, in der Projektliste." : " For \($0.project), confirm that in the app, in the project list." } ?? ""
            add(TalkText.plain(text) + hint, lang: s.lang, answer: true)
        }
    }
}
