// Deploy Center — "Open questions" in the control room: what every Claude session asks you, the longest wait first,
// each with a field to answer (deploys questions, lib/x-questions.sh). Nothing is sent without a click on "Send".

import SwiftUI

struct OpenQuestionList: Decodable, Equatable {
    struct Question: Decodable, Equatable, Identifiable {
        let id: String
        var title: String
        var folder: String?
        var waitingMin: Int?
        var text: String
        var options: [String]?
        /// An answer is saved for the session and it has not read it yet.
        var unread: Bool?
    }
    var questions: [Question]

    /// "8 min", "3 h", "2 d"; nil when unknown.
    static func age(_ minutes: Int?) -> String? {
        guard let m = minutes, m >= 0 else { return nil }
        return m < 60 ? "\(m) min" : m < 48 * 60 ? "\(m / 60) h" : "\(m / 1440) d"
    }
}

@MainActor final class OpenQuestionsStore: ObservableObject {
    static let shared = OpenQuestionsStore()
    @Published private(set) var list: [OpenQuestionList.Question] = []
    @Published var drafts: [String: String] = [:]
    @Published private(set) var sending: String?
    /// What the last answer did, in the CLI's words, or why it failed.
    @Published private(set) var note: String?

    func load() async {
        guard !Demo.on else { return }
        // A failed read keeps the last list: a question does not vanish because one look failed.
        if let l = try? await Tool.json(["questions", "--json"], as: OpenQuestionList.self, timeout: 30, background: true) { list = l.questions }
    }

    func answer(_ id: String) async {
        let text = (drafts[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard sending == nil, SessionControlText.canSend(text) else { return }
        sending = id; defer { sending = nil }
        do {
            let out = try await Tool.run(["questions", "--answer", id, text, "--yes"], timeout: 30)
            note = LogTools.maskSecrets(String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            drafts[id] = nil
        } catch {
            note = LogTools.maskSecrets(error.localizedDescription)   // the draft stays
        }
        await load()
    }
}

struct OpenQuestionsView: View {
    /// Observer mode: the questions show, nothing is answered from here.
    let readOnly: Bool
    @ObservedObject private var store = OpenQuestionsStore.shared
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !store.list.isEmpty {
                DisclosureGroup(isExpanded: $open) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) { ForEach(store.list) { card($0) } }
                    }
                    .frame(maxHeight: 260)
                } label: {
                    Text(L("Open questions (\(store.list.count))", "Offene Fragen (\(store.list.count))"))
                        .font(.caption.weight(.semibold)).foregroundStyle(Color.warningText)
                }
            }
            if let n = store.note { Text(verbatim: n).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
        }
        .task {
            while !Task.isCancelled { await store.load(); try? await Task.sleep(nanoseconds: 60_000_000_000) }
        }
    }

    private func card(_ q: OpenQuestionList.Question) -> some View {
        let draft = Binding(get: { store.drafts[q.id] ?? "" }, set: { store.drafts[q.id] = $0 })
        return VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: [q.title, q.folder, OpenQuestionList.age(q.waitingMin)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption.weight(.semibold)).lineLimit(1)
            Text(verbatim: q.text).font(.callout).lineLimit(6).textSelection(.enabled).help(q.text)
            if let options = q.options, !options.isEmpty {
                HStack(spacing: 6) {
                    // A choice only fills the field: sending stays a click of its own.
                    ForEach(Array(options.enumerated()), id: \.offset) { _, o in Button(o) { draft.wrappedValue = o }.controlSize(.small) }
                }
            }
            if q.unread == true {
                Text(L("A message is saved and not read yet: send something in that session.",
                       "Eine Nachricht liegt bereit und ist noch nicht gelesen: schick in dieser Sitzung etwas."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !readOnly {
                HStack(spacing: 6) {
                    TextField(L("Answer …", "Antwort …"), text: draft).textFieldStyle(.roundedBorder)
                        .onSubmit { Task { await store.answer(q.id) } }
                    Button(L("Send", "Senden")) { Task { await store.answer(q.id) } }
                        .disabled(store.sending != nil || !SessionControlText.canSend(draft.wrappedValue))
                        .help(L("Saves the answer for the session, copies it and opens the session in Claude.",
                                "Speichert die Antwort für die Sitzung, kopiert sie und öffnet die Sitzung in Claude."))
                }
            }
        }
    }
}
