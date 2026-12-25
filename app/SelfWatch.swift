// Deploy Center — the app watches its own memory: every minute its footprint. After a jump (or past 1 GB) it writes
// once per start what was open to the log, with `footprint` and `sample` of itself, so the cause is not lost.
// The web pages run in processes of their own and are not counted. It ends and changes nothing.

import AppKit

enum SelfWatch {
    static let most: UInt64 = 1 << 30
    static let jump: UInt64 = 500 << 20

    /// The newest reading is at or over 1 GB, or 500 MB above one of the last two minutes. Pure.
    static func alarming(_ readings: [(at: Date, bytes: UInt64)]) -> Bool {
        guard let last = readings.last else { return false }
        if last.bytes >= most { return true }
        let low = readings.filter { last.at.timeIntervalSince($0.at) <= 130 }.map(\.bytes).min() ?? last.bytes
        return last.bytes >= low + jump
    }

    static func footprint() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return status == KERN_SUCCESS ? info.phys_footprint : nil
    }

    @MainActor private static var loop: Task<Void, Never>?
    @MainActor static func start() {
        guard loop == nil else { return }
        loop = Task.detached(priority: .utility) {
            var readings: [(at: Date, bytes: UInt64)] = []
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60), tolerance: .seconds(5))
                guard let now = footprint() else { continue }
                readings = Array((readings + [(Date(), now)]).suffix(4))
                if alarming(readings) { await record(now); return }
            }
        }
    }

    private static func record(_ bytes: UInt64) async {
        let state = await MainActor.run {
            let windows = NSApp.windows.filter(\.isVisible).map { $0.title.isEmpty ? String(describing: type(of: $0)) : $0.title }
            return "windows: \(windows.joined(separator: ", ")); deploys running: \(Store.current?.running ?? 0); browser tabs: \(AppBrowser.shared.tabs.count)"
        }
        Log.write("memory: \(bytes >> 20) MB. \(state)")
        let pid = String(ProcessInfo.processInfo.processIdentifier)
        Log.write("memory: footprint\n" + output("/usr/bin/footprint", [pid]))
        Log.write("memory: sample\n" + output("/usr/bin/sample", [pid, "3"]))
    }

    /// The first 20,000 characters a tool of macOS says.
    private static func output(_ tool: String, _ args: [String]) -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return error.localizedDescription }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(String(decoding: data, as: UTF8.self).prefix(20_000))
    }
}
