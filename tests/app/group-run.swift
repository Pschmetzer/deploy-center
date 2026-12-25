// Deploy groups in the command palette (GroupRun.swift, CommandPalette.swift).
import Foundation

@MainActor
func suite_group_run() {
    let script = GroupRun.script(deploys: "/Applications/Deploy Center.app/deploys", searchPath: "/usr/bin:/it's", name: "web") ?? ""
    expect("group: the script runs the group", script.contains("'/Applications/Deploy Center.app/deploys' group run web\n"), true)
    expect("group: it never answers the question itself", script.contains("--yes"), false)
    expect("group: a quote in the PATH stays quoted", script.contains("export PATH='/usr/bin:/it'\\''s'"), true)
    expect("group: no shell text as a name", ["a;b", "$(x)", "a b", "-x", ""].filter(GroupRun.isName), [String]())
    let cmds = PaletteCommands.groupTargets(["web": ["vercel:api", "vercel:shop"], "bad name": ["vercel:x"], "empty": []])
    expect("group: one line per usable group", cmds.map(\.id), ["group.web"])
    expect("group: it says how many", cmds.first?.detail?.hasPrefix("2 ") == true, true)
}
