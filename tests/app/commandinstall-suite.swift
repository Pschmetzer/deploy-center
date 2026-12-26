import Foundation

// "Install the deploys command" (CommandInstall.swift): where the link goes and that nothing is ever replaced.
// Everything happens in a temporary folder; the real /usr/local/bin is never looked at.
func suite_commandInstall() {
    let fm = FileManager.default
    let root = NSTemporaryDirectory() + "dc-command-\(UUID().uuidString)"
    defer { try? fm.removeItem(atPath: root) }
    let home = root + "/home", brew = root + "/brew/bin", local = home + "/.local/bin"
    let script = root + "/Deploy Center.app/Contents/Resources/deploys"
    try? fm.createDirectory(atPath: (script as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try? fm.createDirectory(atPath: brew, withIntermediateDirectories: true)
    fm.createFile(atPath: script, contents: Data("#!/bin/bash\n".utf8))
    func state(_ path: [String], _ from: String? = nil) -> CommandInstall.State {
        CommandInstall.state(script: from ?? script, path: path, home: home, systemDirs: [brew])
    }

    expect("command: a writable system folder in the PATH", state([brew]), CommandInstall.State.free(brew + "/deploys", inPath: true))
    expect("command: a folder Terminal does not search is not used", state(["/usr/bin"]), CommandInstall.State.free(local + "/deploys", inPath: false))
    expect("command: ~/.local/bin in the PATH needs no line", state([local]), CommandInstall.State.free(local + "/deploys", inPath: true))
    expect("command: a translocated app gets no link", state([brew], "/private/var/x/AppTranslocation/y/d/Deploy Center.app/Contents/Resources/deploys"), CommandInstall.State.temporary)

    try? CommandInstall.link(local + "/deploys", to: script)
    expect("command: the folder is made and the link found", state(["/usr/bin"]), CommandInstall.State.installed(local + "/deploys", inPath: false))
    expect("command: in the PATH", state([local]), CommandInstall.State.installed(local + "/deploys", inPath: true))

    fm.createFile(atPath: brew + "/deploys", contents: Data("other".utf8))
    expect("command: another deploys earlier in the PATH is named", state([brew, local]), CommandInstall.State.taken(brew + "/deploys"))
    let refused = (try? CommandInstall.link(brew + "/deploys", to: script)) == nil
    expect("command: a file is never replaced", refused, true)
    expect("command: and keeps its content", fm.contents(atPath: brew + "/deploys") ?? Data(), Data("other".utf8))

    try? fm.removeItem(atPath: brew + "/deploys")
    try? fm.removeItem(atPath: local + "/deploys")
    try? fm.createSymbolicLink(atPath: brew + "/deploys", withDestinationPath: root + "/gone")
    expect("command: a dangling link counts as there", state([brew]), CommandInstall.State.taken(brew + "/deploys"))
}
