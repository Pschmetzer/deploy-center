// What the chat may do by itself, and the card that asks the person for everything else.
// The CLI asks over its standard output (control_request) and waits for the answer on its standard input.

import SwiftUI

/// One question of the CLI: may this command run, may this be read?
struct ChatAsk: Identifiable, Equatable {
    enum Reply { case once, always, no }

    let id: String, tool: String
    /// The exact command or path, as the person sees it.
    let what: String
    /// What the CLI sent, given back unchanged.
    let input: Data
    /// What "Always allow" remembers; nil: this is asked every time.
    let rule: String?

    init?(_ o: [String: Any]) {
        guard o["type"] as? String == "control_request", let id = o["request_id"] as? String, let r = o["request"] as? [String: Any],
              r["subtype"] as? String == "can_use_tool", let tool = r["tool_name"] as? String, let input = r["input"] as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys]) else { return nil }
        self.id = id; self.tool = tool; self.input = data
        let path = input["file_path"] as? String ?? input["path"] as? String
        what = input["command"] as? String ?? path ?? String(decoding: data, as: UTF8.self)
        switch tool {
        case "Bash": rule = (input["command"] as? String).flatMap(Self.rule(command:))
        case "Read", "Grep", "Glob": rule = path.flatMap { Self.rule(path: $0) }
        default: rule = nil
        }
    }

    /// Words that put something live, delete, send, spend, or run what the card does not show. Asked every time.
    private static let grave = try! NSRegularExpression(pattern: #"\b(deploy|rollback|promote|release|publish|ship|merge|rm|rmdir|delete|remove|erase|drop|prune|purge|clean|reset|push|force|send|mail|message|comment|buy|pay|curl|wget|ssh|scp|sudo|osascript|eval|exec|source|sh|bash|zsh|python[0-9.]*|node|npx|ruby|perl|xargs|launchctl|defaults|security|chmod|chown|kill|killall|pkill|gh api|autodeploy|autoship|speed|creds|token|secret|permission|settings)\b"#, options: .caseInsensitive)

    /// Only this very command. One with a star or a line break could stand for more than what was read.
    static func rule(command: String) -> String? {
        guard !command.isEmpty, !command.contains(where: { $0 == "*" || $0.isNewline }),
              grave.firstMatch(in: command, range: NSRange(command.startIndex..., in: command)) == nil else { return nil }
        return "Bash(\(command))"
    }

    /// The whole project (its git folder) a path is in; nothing outside a project.
    static func rule(path: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String? {
        guard path.hasPrefix("/") else { return nil }
        var dir = URL(fileURLWithPath: path).standardizedFileURL
        while dir.path != "/", dir.path != home.standardizedFileURL.path {
            if FileManager.default.fileExists(atPath: dir.appendingPathComponent(".git").path) {
                return dir.path.contains(where: { "*?[]{}()!\\".contains($0) }) ? nil : "Read(/\(dir.path)/**)"
            }
            dir.deleteLastPathComponent()
        }
        return nil
    }

    /// The line the CLI gets.
    func answer(_ reply: Reply) -> Data {
        var r: [String: Any] = ["behavior": "deny", "message": "The person declined this. Do not try it another way; say what is missing."]
        if reply != .no {
            r = ["behavior": "allow", "updatedInput": (try? JSONSerialization.jsonObject(with: input)) ?? [:]]
            if reply == .always, let rule, let open = rule.firstIndex(of: "(") {
                r["updatedPermissions"] = [["type": "addRules", "behavior": "allow", "destination": "session",
                                            "rules": [["toolName": String(rule[..<open]), "ruleContent": String(rule[rule.index(after: open)...].dropLast())]]] as [String: Any]]
            }
        }
        let o: [String: Any] = ["type": "control_response", "response": ["subtype": "success", "request_id": id, "response": r] as [String: Any]]
        return ((try? JSONSerialization.data(withJSONObject: o)) ?? Data()) + Data("\n".utf8)
    }
}

/// The CLI's rules for the chat: refused, asked every time, and what the person allowed for good.
enum ChatRights {
    static let key = "deployChatAllowed"
    static let secrets = ["//**/.env", "//**/.env.*", "//**/*.pem", "//**/*.key", "//**/*.p8", "//**/*.p12", "//**/.credentials.json", "//**/.netrc", "//**/.npmrc",
                          "~/.ssh/**", "~/.aws/**", "~/.gnupg/**", "~/.config/gh/**", "~/.config/deploys/claude-profiles/**", "~/Library/Keychains/**"].map { "Read(\($0))" }
    /// Stronger than any rule that allows, also one from the settings of the account.
    static let everyTime = ["deploys deploy", "deploys rollback", "deploys vercel deploy", "deploys render deploy", "vercel", "git push", "gh pr merge", "gh api", "rm"].map { "Bash(\($0):*)" }

    static func settings(_ allowed: [String]) -> String {
        let o = ["permissions": ["allow": allowed, "ask": everyTime, "deny": secrets]]
        return (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}

/// The standard input of a running turn, open until the CLI is done. Written on its own queue: a pipe holds 64 KB, a picture is larger.
final class ChatLine: @unchecked Sendable {
    private let pipe = Pipe(), queue = DispatchQueue(label: "deploy-chat.stdin")
    var input: FileHandle { pipe.fileHandleForReading }
    func write(_ d: Data) { queue.async { [pipe] in try? pipe.fileHandleForWriting.write(contentsOf: d) } }
    func close() { queue.async { [pipe] in try? pipe.fileHandleForWriting.close() } }
    /// After the CLI ended: takes what it left unread, so that no write waits for good.
    func finish() {
        close()
        DispatchQueue.global().async { [pipe] in while let d = try? pipe.fileHandleForReading.read(upToCount: 65_536), !d.isEmpty {} }
    }
}

struct ChatAskCard: View {
    let ask: ChatAsk
    let reply: (ChatAsk.Reply) -> Void

    private var title: String {
        ask.tool == "Bash" ? L("May the chat run this command?", "Darf der Chat diesen Befehl ausführen?")
            : ["Read", "Grep", "Glob"].contains(ask.tool) ? L("May the chat read this?", "Darf der Chat das lesen?")
            : L("May the chat use \(ask.tool)?", "Darf der Chat \(ask.tool) benutzen?")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            ScrollView {
                Text(verbatim: Demo.on ? L("Hidden in demo mode", "Im Demo-Modus ausgeblendet") : ask.what)
                    .font(.system(size: 12.5, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 140).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(L("Allow", "Erlauben")) { reply(.once) }.buttonStyle(.borderedProminent)
                if let rule = ask.rule {
                    Button(L("Always allow", "Immer erlauben")) { reply(.always) }.help(Demo.on ? "" : rule)
                }
                Button(L("Decline", "Ablehnen")) { reply(.no) }
                Spacer()
                if ask.rule == nil { Text(L("Asked every time", "Wird jedes Mal gefragt")).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .padding(14).background(ChatLook.field, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(ChatLook.line))
        .frame(maxWidth: ChatLook.width).padding(.horizontal, 24).padding(.top, 10)
        .accessibilityElement(children: .contain)
    }
}
