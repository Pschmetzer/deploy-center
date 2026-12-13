// Deploy Center — "Test question" in Settings → Claude: starts the MCP server the way Claude would, asks it to
// introduce itself and says how long the answer took. No tool is called, nothing is read from an account.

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

    /// Seconds until the answer; nil when none came in `timeout` seconds or the program did not start.
    static func run(node: String, server: String, deploys: String, timeout: Double = 10) async -> Double? {
        await Task.detached(priority: .userInitiated) { () -> Double? in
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
            while true {
                let chunk = outPipe.fileHandleForReading.availableData
                if chunk.isEmpty { return nil }
                seen += chunk
                if answered(String(decoding: seen, as: UTF8.self)) { return Date().timeIntervalSince(start) }
            }
        }.value
    }
}

struct ClaudeProbeButton: View {
    @State private var busy = false
    @State private var result: (ok: Bool, text: String)?

    var body: some View {
        HStack {
            Button(busy ? L("Asking …", "Frage …") : L("Test question", "Testfrage")) {
                busy = true
                Task { await test(); busy = false }
            }
            .disabled(busy)
            .help(L("Starts the MCP server and measures how long it takes to answer.", "Startet den MCP-Server und misst, wie lange die Antwort dauert."))
            if let result { Text(result.text).font(.caption).foregroundStyle(result.ok ? Color.secondary : Color.dangerText).textSelection(.enabled) }
        }
    }

    private func test() async {
        let server = ClaudeEnv.server()
        guard let path = server.path else { result = (false, server.problem ?? ""); return }
        guard let node = await ClaudeEnv.node() else { result = (false, L("Node.js was not found.", "Node.js wurde nicht gefunden.")); return }
        if let s = await ClaudeProbe.run(node: node, server: path, deploys: Tool.path) {
            let t = DiskText.number(s)
            result = (true, L("The server answered in \(t) s.", "Der Server hat in \(t) s geantwortet."))
        } else {
            result = (false, L("The server did not answer within 10 seconds.", "Der Server hat nicht innerhalb von 10 Sekunden geantwortet."))
        }
    }
}
