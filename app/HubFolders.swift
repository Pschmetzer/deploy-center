// The sidebar of All Sessions as in the Claude app: folders, pinned, renamed and archived chats and sessions.
// Only this Mac knows about it (~/.config/deploys/hub-folders.json); nothing is changed at claude.ai.

import SwiftUI

/// What the person did with the list. Pure; the store below keeps it.
struct HubShelf: Codable, Equatable {
    struct Folder: Codable, Equatable, Identifiable { var id = UUID(); var name: String; var open = true }
    /// A cloud session leaves the list of the cloud after a while; in a folder it stays.
    struct Saved: Codable, Equatable { var name: String; var account: String; var url: URL; var started: Double }
    struct Mark: Codable, Equatable {
        var folder: UUID?, name: String?, pinned = false, archived = false, saved: Saved?
        var isEmpty: Bool { folder == nil && name == nil && !pinned && !archived }
    }
    var folders: [Folder] = []
    var marks: [String: Mark] = [:]

    enum Place: Equatable { case pinned, folder(UUID), archive, list }
    /// Where an entry shows, in one place only. One that asks something never hides in the archive.
    func place(_ key: String, asks: Bool = false) -> Place {
        guard let m = marks[key] else { return .list }
        if m.archived, !asks { return .archive }
        if m.pinned { return .pinned }
        if let f = m.folder, folders.contains(where: { $0.id == f }) { return .folder(f) }
        return .list
    }

    mutating func change(_ key: String, saved: Saved? = nil, _ edit: (inout Mark) -> Void) {
        var m = marks[key] ?? Mark()
        edit(&m)
        if let saved { m.saved = saved }
        marks[key] = m.isEmpty ? nil : m
    }
    mutating func rename(_ key: String, _ name: String, saved: Saved? = nil) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        change(key, saved: saved) { $0.name = n.isEmpty ? nil : n }
    }
    /// The id of the folder; a name that is taken gives the folder that has it.
    @discardableResult mutating func addFolder(_ name: String) -> UUID? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return nil }
        if let f = folders.first(where: { $0.name.caseInsensitiveCompare(n) == .orderedSame }) { return f.id }
        let f = Folder(name: n); folders.append(f)
        return f.id
    }
    /// What was in it goes back to the list.
    mutating func removeFolder(_ id: UUID) {
        folders.removeAll { $0.id == id }
        for k in marks.keys where marks[k]?.folder == id { change(k) { $0.folder = nil } }
    }
    /// The kept cloud sessions the cloud list no longer has.
    func missing(from have: Set<String>) -> [HubSession] {
        marks.compactMap { k, m in
            guard let s = m.saved, !have.contains(k) else { return nil }
            return HubSession(id: k, name: s.name, folder: "", status: .idle, job: nil, account: s.account, cloudURL: s.url, started: s.started)
        }
    }
}

@MainActor
final class HubShelfStore: ObservableObject {
    static let shared = HubShelfStore()
    @Published var shelf = HubShelf() { didSet { if shelf != oldValue { save() } } }
    private let file = QuitApps.configDir.appendingPathComponent("hub-folders.json")

    init() {
        guard let d = try? Data(contentsOf: file) else { return }
        if let s = try? JSONDecoder().decode(HubShelf.self, from: d) { shelf = s }
        // Kept aside: the next change would write over folders this version cannot read.
        else { try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970))")) }
    }
    private func save() {
        try? FileManager.default.createDirectory(at: QuitApps.configDir, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(shelf) { try? d.write(to: file, options: [.atomic]) }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

/// A chat or a session in the sidebar.
struct HubEntry: Identifiable {
    enum What { case chat(DeployChatThread), session(HubSession) }
    let what: What
    static func key(_ chat: UUID) -> String { "chat-" + chat.uuidString }
    var id: String { switch what { case .chat(let t): return Self.key(t.id); case .session(let s): return s.id } }
    var title: String { switch what { case .chat(let t): return t.title; case .session(let s): return s.name } }
    var asks: Bool { if case .session(let s) = what { return s.status == .asks }; return false }
    var pick: SessionsHubView.Pick { switch what { case .chat(let t): return .chat(t.id); case .session(let s): return .session(s.id) } }
    var saved: HubShelf.Saved? {
        guard case .session(let s) = what, let u = s.cloudURL else { return nil }
        return .init(name: s.name, account: s.account, url: u, started: s.started)
    }
}

/// What the name field is for.
enum HubNaming: Equatable {
    case folder(UUID), entry(String, HubShelf.Saved?), newFolder(String?, HubShelf.Saved?)
    var title: String {
        switch self {
        case .folder: return L("Rename folder", "Ordner umbenennen")
        case .entry: return L("Rename", "Umbenennen")
        case .newFolder: return L("New folder", "Neuer Ordner")
        }
    }
    func apply(_ name: String, to s: inout HubShelf) {
        switch self {
        case .folder(let id):
            let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !n.isEmpty, let i = s.folders.firstIndex(where: { $0.id == id }) { s.folders[i].name = n }
        case .entry(let key, let saved): s.rename(key, name, saved: saved)
        case .newFolder(let key, let saved):
            if let f = s.addFolder(name), let key { s.change(key, saved: saved) { $0.folder = f; $0.pinned = false; $0.archived = false } }
        }
    }
}

struct HubEntryRow: View {
    let entry: HubEntry
    var unread = false
    let ask: (HubNaming) -> Void
    let delete: (UUID) -> Void
    @ObservedObject private var store = HubShelfStore.shared
    @ObservedObject private var chats = DeployChatStore.shared

    var body: some View {
        let mark = store.shelf.marks[entry.id]
        Group {
            switch entry.what {
            case .chat(let t):
                HStack {
                    Text(Demo.mask(mark?.name ?? t.title)).lineLimit(1)
                    if chats.busy.contains(t.id) { Spacer(minLength: 4); ProgressView().controlSize(.mini) }
                }
            case .session(var s):
                HubRow(s: { s.name = mark?.name ?? s.name; return s }(), unread: unread)
            }
        }
        .tag(entry.pick)
        .draggable(entry.id)
        .contextMenu {
            Button(mark?.pinned == true ? L("Unpin", "Loslösen") : L("Pin", "Anheften")) { change { $0.pinned.toggle(); $0.archived = false } }
            Button(L("Rename…", "Umbenennen…")) { ask(.entry(entry.id, entry.saved)) }
            Menu(L("Move to folder", "In Ordner verschieben")) {
                ForEach(store.shelf.folders) { f in
                    Button(Demo.mask(f.name)) { change { $0.folder = f.id; $0.pinned = false; $0.archived = false } }.disabled(mark?.folder == f.id)
                }
                Divider()
                Button(L("New folder…", "Neuer Ordner…")) { ask(.newFolder(entry.id, entry.saved)) }
            }
            if mark?.folder != nil { Button(L("Take out of the folder", "Aus dem Ordner nehmen")) { change { $0.folder = nil } } }
            Button(mark?.archived == true ? L("Take out of the archive", "Aus dem Archiv holen") : L("Archive", "Archivieren")) { change { $0.archived.toggle() } }
            if case .chat(let t) = entry.what {
                Divider()
                Button(L("Delete", "Löschen"), role: .destructive) { delete(t.id) }
            }
        }
    }
    private func change(_ edit: (inout HubShelf.Mark) -> Void) { store.shelf.change(entry.id, saved: entry.saved, edit) }
}
