// How a chat looks: warm colours, answers as plain text with their Markdown drawn, the person's messages in a bubble.
// Used by every chat of the app: the chat of Deploy Center, the sessions and the agents.

import SwiftUI

enum ChatLook {
    private static func color(_ light: Int, _ dark: Int) -> Color {
        func ns(_ v: Int) -> NSColor {
            NSColor(srgbRed: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255, alpha: 1)
        }
        return Color(nsColor: NSColor(name: nil) { ns($0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light) })
    }
    static let page = color(0xFAF9F5, 0x262624)
    static let sidebar = color(0xF5F4ED, 0x1F1E1D)
    static let field = color(0xFFFFFF, 0x30302E)
    static let bubble = color(0xF0EEE6, 0x141413)
    static let accent = color(0xC6613F, 0xD97757)
    static let line = Color.primary.opacity(0.12)
    static let answer = Font.system(size: 15.5, design: .serif)
    /// The text column of a chat, as wide as its input field.
    static let width: CGFloat = 760

    static func greeting(hour: Int = Calendar.current.component(.hour, from: Date())) -> String {
        switch hour {
        case 5..<12: return L("Good morning", "Guten Morgen")
        case 12..<18: return L("Good afternoon", "Guten Tag")
        default: return L("Good evening", "Guten Abend")
        }
    }
}

/// The parts of an answer that are drawn differently. Inside a part, `ClaudeAI.rendered` does bold, code and links.
enum ChatBlock: Equatable {
    struct Item: Equatable { let indent: Int; let marker: String; var text: String }
    case text(String), heading(Int, String), code(String, String), list([Item]), quote(String), table([[String]]), rule

    static func parse(_ text: String) -> [ChatBlock] {
        var out: [ChatBlock] = [], para: [String] = []
        func flush() { if !para.isEmpty { out.append(.text(para.joined(separator: "\n"))); para = [] } }
        let lines = text.components(separatedBy: "\n")
        var i = 0
        while i < lines.count {
            let line = lines[i], t = line.trimmingCharacters(in: .whitespaces)
            i += 1
            if t.hasPrefix("```") {
                flush()
                var code: [String] = []
                // Without its end while the answer is still being written.
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces) != "```" { code.append(lines[i]); i += 1 }
                i += 1
                out.append(.code(String(t.dropFirst(3)), code.joined(separator: "\n")))
            } else if t.isEmpty {
                flush()
            } else if let m = t.firstMatch(of: #/^(\#{1,6})\s+(.+)$/#) {
                flush(); out.append(.heading(m.1.count, String(m.2)))
            } else if ["---", "***", "___"].contains(t) {
                flush(); out.append(.rule)
            } else if t.hasPrefix(">") {
                flush()
                let q = t.dropFirst().trimmingCharacters(in: .whitespaces)
                if case .quote(let before)? = out.last { out[out.count - 1] = .quote(before + "\n" + q) } else { out.append(.quote(q)) }
            } else if let m = t.firstMatch(of: #/^([-*+•]|\d{1,3}[.)])\s+(.+)$/#) {
                flush()
                let indent = line.prefix { $0 == " " || $0 == "\t" }.count / 2
                let item = Item(indent: min(indent, 4), marker: m.1.first!.isNumber ? String(m.1) : "•", text: String(m.2))
                if case .list(let l)? = out.last { out[out.count - 1] = .list(l + [item]) } else { out.append(.list([item])) }
            } else if t.hasPrefix("|"), i < lines.count, lines[i].contains("-"), lines[i].allSatisfy({ "|-: \t".contains($0) }) {
                flush()
                var rows = [cells(t)]
                i += 1
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") { rows.append(cells(lines[i])); i += 1 }
                out.append(.table(rows))
            } else if para.isEmpty, line.hasPrefix("  "), case .list(var l)? = out.last {
                l[l.count - 1].text += "\n" + t; out[out.count - 1] = .list(l)
            } else {
                para.append(line)
            }
        }
        flush()
        return out
    }

    private static func cells(_ line: String) -> [String] {
        line.trimmingCharacters(in: CharacterSet(charactersIn: "| \t")).components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

struct ChatText: View {
    let text: String
    var body: some View {
        // In demo mode one line stands for all of it.
        let blocks: [ChatBlock] = Demo.on ? [.text(text)] : ChatBlock.parse(text)
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in block(b) }
        }
        .font(ChatLook.answer).lineSpacing(5).textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func block(_ b: ChatBlock) -> some View {
        switch b {
        case .text(let t): Text(ChatList.shown(t))
        case .heading(let n, let t):
            let size: CGFloat = n == 1 ? 21 : (n == 2 ? 18 : 16)
            Text(ChatList.shown(t)).font(.system(size: size, weight: .semibold, design: .serif)).padding(.top, 4)
        case .code(let lang, let code): ChatCode(lang: lang, code: code)
        case .rule: Divider()
        case .quote(let t):
            Text(ChatList.shown(t)).foregroundStyle(.secondary).padding(.leading, 14)
                .overlay(alignment: .leading) { Rectangle().fill(ChatLook.line).frame(width: 3) }
        case .list(let items): list(items)
        case .table(let rows): table(rows)
        }
    }

    private func list(_ items: [ChatBlock.Item]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, i in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: i.marker).foregroundStyle(.secondary).frame(minWidth: 16, alignment: .trailing)
                    Text(ChatList.shown(i.text))
                }.padding(.leading, CGFloat(i.indent) * 20)
            }
        }
    }

    private func table(_ rows: [[String]]) -> some View {
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                ForEach(Array(rows.enumerated()), id: \.offset) { n, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, c in Text(ChatList.shown(c)).fontWeight(n == 0 ? .semibold : .regular) }
                    }
                    if n < rows.count - 1 { Divider() }
                }
            }.font(.system(size: 13.5)).padding(.bottom, 6)
        }
    }
}

private struct ChatCode: View {
    let lang: String, code: String
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: lang).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                CopyIcon(text: code)
            }.padding(.horizontal, 12).padding(.top, 8)
            ScrollView(.horizontal) { Text(verbatim: code).font(.system(size: 12.5, design: .monospaced)).lineSpacing(3).padding(12) }
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(ChatLook.field))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(ChatLook.line))
    }
}

/// Copies and shows for a moment that it did.
struct CopyIcon: View {
    let text: String
    @State private var done = false
    var body: some View {
        Button {
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
            done = true
            Task { try? await Task.sleep(nanoseconds: 1_500_000_000); done = false }
        } label: { Image(systemName: done ? "checkmark" : "square.on.square").font(.system(size: 12)).frame(width: 24, height: 24).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(.secondary).disabled(Demo.on)
            .help(L("Copy", "Kopieren")).accessibilityLabel(L("Copy", "Kopieren"))
    }
}

struct ChatList: View {
    let messages: [AgentMessage]
    let waiting: Bool
    /// What the running turn is doing, next to the sign that it runs.
    var step: String? = nil
    /// The button under a failed last answer.
    var retry: (() -> Void)? = nil
    /// The button under a sent message that still waits.
    var withdraw: (() -> Void)? = nil
    @State private var atEnd = true

    /// An answer may quote a log or a web page (prompt injection): only web links stay clickable, each with its domain.
    /// Chat texts quote files, paths and names, too many to replace one by one: demo mode hides them.
    static func shown(_ text: String, demo: Bool = Demo.on) -> AttributedString {
        demo ? AttributedString(L("Hidden in demo mode", "Im Demo-Modus ausgeblendet")) : ClaudeAI.rendered(text)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(Array(messages.enumerated()), id: \.offset) { i, m in
                        Group { if m.role == "user" { mine(m) } else { answer(m, last: i == messages.count - 1) } }.id(i)
                    }
                    if waiting { working }
                    Color.clear.frame(height: 1).id(-1)
                }
                .frame(maxWidth: ChatLook.width).padding(.horizontal, 24).padding(.top, 24).frame(maxWidth: .infinity)
            }
            // Follows what is being written, unless the person scrolled up to read.
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .onScrollGeometryChange(for: Bool.self) { $0.contentSize.height - $0.visibleRect.maxY < 80 } action: { _, now in atEnd = now }
            .onChange(of: messages.last) { _, m in if m?.role == "user" || atEnd { proxy.scrollTo(-1, anchor: .bottom) } }
            .overlay(alignment: .bottom) {
                if !atEnd {
                    Button { withAnimation { proxy.scrollTo(-1, anchor: .bottom) } } label: {
                        Image(systemName: "arrow.down").font(.system(size: 13, weight: .medium)).frame(width: 32, height: 32)
                            .background(Circle().fill(ChatLook.field)).overlay(Circle().stroke(ChatLook.line)).contentShape(Circle())
                    }
                    .buttonStyle(.plain).padding(.bottom, 10)
                    .help(L("To the end", "Zum Ende")).accessibilityLabel(L("To the end", "Zum Ende"))
                }
            }
        }
        .environment(\.openURL, OpenURLAction { SafeLink.ok($0) ? .systemAction : .discarded })
    }

    /// Who wrote a message, for VoiceOver: on screen only the side and the background tell.
    static func speaker(_ role: String) -> String { role == "user" ? L("You:", "Du:") : L("Agent:", "Agent:") }

    private var working: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkle").font(.system(size: 18)).foregroundStyle(ChatLook.accent).symbolEffect(.pulse, options: .repeating)
            if let step { Text(step).font(.callout).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(step ?? L("Working", "Arbeitet"))
    }

    private func mine(_ m: AgentMessage) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            let parts = ChatImages.split(m.text)
            if !parts.paths.isEmpty { ChatThumbs(paths: parts.paths).fixedSize().padding(.bottom, 4) }
            if !parts.text.isEmpty {
                Text(Self.shown(parts.text)).font(.system(size: 14.5)).lineSpacing(4).textSelection(.enabled)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 14).fill(ChatLook.bubble))
                    .accessibilityLabel(Text(Self.speaker(m.role) + " ") + Text(Self.shown(parts.text)))
            }
            if let state = m.mail {
                HStack(spacing: 6) {
                    Text(ChatMail.line(state, at: m.at)).font(.caption2).foregroundStyle(.secondary)
                    if state == .waiting, let withdraw { Button(L("Withdraw …", "Zurückziehen …"), action: withdraw).buttonStyle(.link).font(.caption2) }
                }
            } else { CopyIcon(text: m.text) }
        }
        .padding(.leading, 100).frame(maxWidth: .infinity, alignment: .trailing)
        .help(m.at.formatted(date: .abbreviated, time: .shortened))
    }

    private func answer(_ m: AgentMessage, last: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ChatText(text: m.text)
            if !(last && waiting) {
                HStack(spacing: 2) {
                    CopyIcon(text: m.text)
                    if last, let retry, m.text.hasPrefix("⚠︎ ") {
                        Button(action: retry) { Label(L("Try again", "Nochmal versuchen"), systemImage: "arrow.clockwise").font(.callout) }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                }.padding(.leading, -6)
            }
        }
        // An answer is several views (text, code, buttons): the group is named, its parts stay readable one by one.
        .accessibilityElement(children: .contain).accessibilityLabel(Self.speaker(m.role))
    }
}
