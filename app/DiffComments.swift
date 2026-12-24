// Deploy Center — comments on lines of a session's diff (SessionGit.swift): collected here and sent as one message with
// file, line and quoted text through `deploys control send`, only on the person's click.

import SwiftUI

struct DiffPlace: Equatable {
    /// The line in the file as it is now; for a removed line, in the file as it was.
    let line: Int
    let removed: Bool
}

struct DiffComment: Identifiable, Equatable {
    let id = UUID()
    let path: String
    let place: DiffPlace
    let quote: String
    let text: String

    var spot: String { "\(path):\(place.line)" + (place.removed ? L(" (removed)", " (entfernt)") : "") }

    /// Where each line of a unified diff is in its file, by its index; headers have no place. Pure.
    static func places(_ lines: [String]) -> [Int: DiffPlace] {
        var out: [Int: DiffPlace] = [:]
        var old = 0, new = 0, inHunk = false
        for (i, l) in lines.enumerated() {
            if l.hasPrefix("@@") {
                let parts = l.split(separator: " ")
                let start = { (p: Substring) in Int(p.dropFirst().prefix { $0 != "," }) ?? 0 }
                inHunk = parts.count > 2
                if inHunk { old = start(parts[1]); new = start(parts[2]) }
            } else if l.hasPrefix("diff ") {
                inHunk = false
            } else if inHunk {
                if l.hasPrefix("-") { out[i] = DiffPlace(line: old, removed: true); old += 1 }
                else if l.hasPrefix("+") { out[i] = DiffPlace(line: new, removed: false); new += 1 }
                else if l.hasPrefix(" ") || l.isEmpty { out[i] = DiffPlace(line: new, removed: false); old += 1; new += 1 }
            }
        }
        return out
    }

    /// The one message; quoted code is masked, so a key in the diff does not travel with it. Pure.
    static func message(_ comments: [DiffComment]) -> String {
        L("Comments on your changes:", "Kommentare zu deinen Änderungen:") + comments.map { c in
            let q = LogTools.maskSecrets(c.quote).trimmingCharacters(in: .whitespaces)
            return "\n\n\(c.spot)\n> \(q.count > 120 ? String(q.prefix(120)) + "…" : q)\n\(c.text)"
        }.joined()
    }
}

/// Under the diff: the field for the chosen line, the collected comments and the send button.
struct DiffCommentBar: View {
    @Binding var comments: [DiffComment]
    /// The clicked line, with no text yet; nil: none.
    @Binding var target: DiffComment?
    let send: @MainActor (String) async -> Bool
    let sent: () -> Void
    @State private var text = ""
    @State private var sending = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let t = target {
                HStack {
                    Text(t.spot).font(.caption.monospaced()).lineLimit(1).truncationMode(.head)
                    TextField(L("Comment on this line", "Kommentar zu dieser Zeile"), text: $text).onSubmit { add(t) }
                    Button(L("Add", "Hinzufügen")) { add(t) }.disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } else if comments.isEmpty {
                Text(L("Click a line to comment on it.", "Zum Kommentieren eine Zeile anklicken.")).font(.caption).foregroundStyle(.secondary)
            }
            if !comments.isEmpty {
                ScrollView {
                    ForEach(comments) { c in
                        HStack {
                            Text("\(c.spot)  \(c.text)").font(.caption).lineLimit(1).truncationMode(.middle).help(c.text)
                            Spacer()
                            Button { comments.removeAll { $0.id == c.id } } label: { Image(systemName: "xmark.circle") }
                                .buttonStyle(.plain).accessibilityLabel(L("Remove the comment", "Kommentar entfernen"))
                        }
                    }
                }
                .frame(maxHeight: 60)
                let message = DiffComment.message(comments)
                HStack {
                    if let n = SessionControlText.lengthNote(message) { Text(n).font(.caption).foregroundStyle(.secondary) }
                    if failed { Text(L("Not sent; the comments stay here.", "Nicht gesendet; die Kommentare bleiben hier.")).font(.caption).foregroundStyle(.red) }
                    Spacer()
                    Button(L("Send to the session (\(comments.count))", "An die Session senden (\(comments.count))")) {
                        sending = true; failed = false
                        Task {
                            if await send(message) { sent() } else { failed = true }
                            sending = false
                        }
                    }
                    .disabled(sending || !SessionControlText.canSend(message))
                }
            }
        }
    }

    private func add(_ t: DiffComment) {
        let c = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty else { return }
        comments.append(DiffComment(path: t.path, place: t.place, quote: t.quote, text: c))
        text = ""; target = nil
    }
}
