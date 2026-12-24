// Deploy Center — "Check connection" in Settings → Claude: starts the MCP server the way Claude would, asks it to
// introduce itself and to list its tools, and says how long the answer took. No tool is called, nothing is read from
// an account.

import SwiftUI
import Foundation

enum ClaudeProbe {
    static let request = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"deploy-center-test","version":"1"}}}"#

    /// Whether the output holds the answer to our request.
    static func answered(_ out: String) -> Bool {
        out.split(separator: "\n").contains { line in
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return false }
            return (o["id"] as? Int) == 1 && o["result"] != nil
        }
    }

    /// Sent after the introduction was answered.
    static let toolsRequest = #"{"jsonrpc":"2.0","method":"notifications/initialized"}"# + "\n" + #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#

    /// The tool names in the answer to `tools/list`; nil while the output holds no complete answer.
    static func toolNames(_ out: String) -> [String]? {
        for line in out.split(separator: "\n") {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  (o["id"] as? Int) == 2, let r = o["result"] as? [String: Any],
                  let tools = r["tools"] as? [[String: Any]] else { continue }
            return tools.compactMap { $0["name"] as? String }
        }
        return nil
    }

    /// One line on what the server is started with: Node, the server file and the `deploys` it is given (DEPLOYS_BIN).
    static func setup(node: String, server: String, deploys: String, isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> (ok: Bool, text: String) {
        let name = { (p: String) in (p as NSString).lastPathComponent }
        let bin = isExecutable(deploys)
        let text = L("Node: \(node) · Server: \(name(server)) · DEPLOYS_BIN: \(deploys)\(bin ? "" : " (not executable)")",
                     "Node: \(node) · Server: \(name(server)) · DEPLOYS_BIN: \(deploys)\(bin ? "" : " (nicht ausführbar)")")
        return (bin, text)
    }

    /// `seconds` until the introduction was answered; `tools` is nil when the list did not come.
    struct Answer: Sendable { let seconds: Double; let tools: [String]? }

    /// Nil when no introduction came in `timeout` seconds or the program did not start.
    static func run(node: String, server: String, deploys: String, timeout: Double = 10) async -> Answer? {
        await Task.detached(priority: .userInitiated) { () -> Answer? in
            let p = Process(), inPipe = Pipe(), outPipe = Pipe()
            p.executableURL = URL(fileURLWithPath: node)
            p.arguments = [server]
            p.environment = ProcessInfo.processInfo.environment.merging(["DEPLOYS_BIN": deploys]) { _, new in new }
            p.standardInput = inPipe; p.standardOutput = outPipe; p.standardError = FileHandle.nullDevice
            let start = Date()
            do { try p.run() } catch { return nil }
            // The end of the wait is the end of the process: the read below then returns.
            let stop = DispatchWorkItem { if p.isRunning { p.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
            defer { stop.cancel(); if p.isRunning { p.terminate() } }
            try? inPipe.fileHandleForWriting.write(contentsOf: Data((request + "\n").utf8))
            var seen = Data()
            var seconds: Double?
            while true {
                let chunk = outPipe.fileHandleForReading.availableData
                if chunk.isEmpty { return seconds.map { Answer(seconds: $0, tools: nil) } }
                seen += chunk
                let text = String(decoding: seen, as: UTF8.self)
                if seconds == nil, answered(text) {
                    seconds = Date().timeIntervalSince(start)
                    try? inPipe.fileHandleForWriting.write(contentsOf: Data((toolsRequest + "\n").utf8))
                }
                if let s = seconds, let names = toolNames(text) { return Answer(seconds: s, tools: names) }
            }
        }.value
    }
}

struct ClaudeProbeButton: View {
    @State private var busy = false
    @State private var result: (ok: Bool, text: String)?

    var body: some View {
        HStack {
            Button(busy ? L("Checking …", "Prüfe …") : L("Check connection", "Verbindung prüfen")) {
                busy = true
                Task { await test(); busy = false }
            }
            .disabled(busy)
            .help(L("Starts the MCP server and measures how long it takes to answer.", "Startet den MCP-Server und misst, wie lange die Antwort dauert."))
            if let result {
                Text(result.text).font(.caption).foregroundStyle(result.ok ? Color.secondary : Color.dangerText).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func test() async {
        let server = ClaudeEnv.server()
        guard let path = server.path else { result = (false, server.problem ?? ""); return }
        guard let node = await ClaudeEnv.node() else { result = (false, L("Node.js was not found.", "Node.js wurde nicht gefunden.")); return }
        let setup = ClaudeProbe.setup(node: node, server: path, deploys: Tool.path)
        if let a = await ClaudeProbe.run(node: node, server: path, deploys: Tool.path) {
            let t = DiskText.number(a.seconds)
            let answered = L("The server answered in \(t) s.", "Der Server hat in \(t) s geantwortet.")
            if let names = a.tools, !names.isEmpty {
                let first = names.prefix(5).joined(separator: ", ") + (names.count > 5 ? ", …" : "")
                result = (setup.ok, answered + " " + L("Tools: \(names.count) (\(first))", "Werkzeuge: \(names.count) (\(first))") + "\n" + setup.text)
            } else {
                result = (false, answered + " " + L("But it listed no tools.", "Es hat aber keine Werkzeuge genannt.") + "\n" + setup.text)
            }
        } else {
            result = (false, L("The server did not answer within 10 seconds.", "Der Server hat nicht innerhalb von 10 Sekunden geantwortet.") + "\n" + setup.text)
        }
    }
}
