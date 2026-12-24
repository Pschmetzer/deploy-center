// Deploy Center — a cut of the video editor (VideoEditor.swift) can belong to a project the app knows: the cut says
// which (`metadata.project`, "vercel/<id>"), and the project's details list it with a link that opens it.

import SwiftUI

extension VideoProject {
    /// The cuts that were assigned here, beyond the twelve recent ones.
    static let assignedKey = "videoProjectCuts"

    var assignedProject: String { (doc["metadata"] as? [String: Any])?["project"] as? String ?? "" }
    func assign(_ project: String) {
        guard project != assignedProject else { return }
        edit {
            var meta = doc["metadata"] as? [String: Any] ?? [:]
            meta["project"] = project.isEmpty ? nil : project
            doc["metadata"] = meta.isEmpty ? nil : meta
        }
        let old = UserDefaults.standard.stringArray(forKey: Self.assignedKey) ?? []
        if !project.isEmpty, !old.contains(url.path) { UserDefaults.standard.set(old + [url.path], forKey: Self.assignedKey) }
    }
    /// The cuts among `paths` whose saved file names this project.
    nonisolated static func cuts(of project: String, among paths: [String]) -> [String] {
        var seen: Set<String> = []
        return paths.filter { path in
            guard seen.insert(path).inserted, let data = FileManager.default.contents(atPath: path),
                  let doc = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
            return (doc["metadata"] as? [String: Any])?["project"] as? String == project
        }
    }
}

/// "Project" inside the Cards menu.
struct VideoProjectPicker: View {
    @ObservedObject var p: VideoProject

    var body: some View {
        Picker(L("Belongs to project", "Gehört zum Projekt"), selection: Binding(get: { p.assignedProject }, set: { p.assign($0) })) {
            Text(L("None", "Keinem")).tag("")
            ForEach(Store.current?.allItems ?? []) { i in Text(Demo.mask(i.name)).tag(i.platform.rawValue + "/" + i.id) }
            // A project the app does not list right now stays chosen.
            if !p.assignedProject.isEmpty, !(Store.current?.allItems ?? []).contains(where: { $0.platform.rawValue + "/" + $0.id == p.assignedProject }) {
                Text(Demo.mask(p.assignedProject)).tag(p.assignedProject)
            }
        }
        .pickerStyle(.menu)
    }
}

/// The videos of a project, in its details; nothing without one.
struct ProjectCuts: View {
    let project: String
    @Environment(\.openWindow) private var openWindow
    @State private var cuts: [String] = []

    /// The folder; two cuts in one folder are told apart by their file name too.
    nonisolated static func name(_ path: String, among all: [String]) -> String {
        let folder = (path as NSString).deletingLastPathComponent
        let name = Demo.mask((folder as NSString).lastPathComponent)
        guard all.filter({ ($0 as NSString).deletingLastPathComponent == folder }).count > 1 else { return name }
        return name + " · " + Demo.mask(((path as NSString).lastPathComponent as NSString).deletingPathExtension)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(cuts, id: \.self) { path in
                Button {
                    openWindow(id: "video", value: path)
                } label: {
                    Label(L("Video: ", "Video: ") + Self.name(path, among: cuts), systemImage: "film")
                }.buttonStyle(.link)
            }
        }
        .padding(.horizontal, cuts.isEmpty ? 0 : 16).padding(.vertical, cuts.isEmpty ? 0 : 4)
        .task(id: project) {
            let project = project, paths = VideoProject.recent() + (UserDefaults.standard.stringArray(forKey: VideoProject.assignedKey) ?? [])
            cuts = await Task.detached { VideoProject.cuts(of: project, among: paths) }.value
        }
    }
}
