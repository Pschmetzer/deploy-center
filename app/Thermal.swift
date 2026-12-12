import Foundation
import IOKit

/// The CPU temperature of an Apple-silicon Mac, read from the HID temperature sensors (no root needed).
/// IOHIDEventSystemClient is private API, so every symbol is looked up at run time: a missing one
/// (another macOS, an Intel Mac) gives nil and the tile stays hidden instead of crashing.
final class ThermalSensor {
    static let shared = ThermalSensor()

    private typealias CreateFn = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias MatchFn = @convention(c) (AnyObject, CFDictionary) -> Void
    private typealias CopyServicesFn = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias PropertyFn = @convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?
    private typealias EventFn = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias FloatFn = @convention(c) (AnyObject, Int32) -> Double

    private let client: AnyObject?
    private let copyServices: CopyServicesFn?
    private let property: PropertyFn?
    private let event: EventFn?
    private let floatValue: FloatFn?

    private static let temperatureEvent: Int64 = 15  // kIOHIDEventTypeTemperature
    private static let temperatureField: Int32 = 15 << 16

    private init() {
        let h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW)
        func sym<T>(_ name: String, _: T.Type) -> T? {
            guard let h, let p = dlsym(h, name) else { return nil }
            return unsafeBitCast(p, to: T.self)
        }
        let create = sym("IOHIDEventSystemClientCreate", CreateFn.self)
        let match = sym("IOHIDEventSystemClientSetMatching", MatchFn.self)
        copyServices = sym("IOHIDEventSystemClientCopyServices", CopyServicesFn.self)
        property = sym("IOHIDServiceClientCopyProperty", PropertyFn.self)
        event = sym("IOHIDServiceClientCopyEvent", EventFn.self)
        floatValue = sym("IOHIDEventGetFloatValue", FloatFn.self)
        if let create, let match, let c = create(kCFAllocatorDefault)?.takeRetainedValue() {
            // Usage page 0xff00 (Apple vendor), usage 5: the temperature sensors.
            match(c, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
            client = c
        } else {
            client = nil
        }
    }

    /// The hottest CPU die sensor in °C, or nil when nothing plausible can be read.
    func cpuCelsius() -> Double? {
        guard let client, let copyServices, let property, let event, let floatValue,
              let services = copyServices(client)?.takeRetainedValue() as? [AnyObject] else { return nil }
        var readings: [(String, Double)] = []
        for s in services {
            let name = property(s, "Product" as CFString)?.takeRetainedValue() as? String ?? ""
            guard let e = event(s, Self.temperatureEvent, 0, 0)?.takeRetainedValue() else { continue }
            let v = floatValue(e, Self.temperatureField)
            if v > 10, v < 125 { readings.append((name, v)) }  // some sensors report about −9200
        }
        let cpu = readings.filter { $0.0.contains("tdie") }
        let named = readings.filter { n in ["CPU", "MTR", "SOC"].contains { n.0.contains($0) } }
        let other = readings.filter { !$0.0.contains("NAND") && !$0.0.contains("Battery") }
        return (cpu.isEmpty ? (named.isEmpty ? other : named) : cpu).map(\.1).max()
    }

    /// The average speed of the fans in RPM from the SMC (keys FNum, F0Ac, F1Ac …), nil on a Mac without fans
    /// or when the SMC does not answer.
    func fanRPM() -> Double? { SMC.shared.fanRPM() }

    /// macOS's own judgement of the heat: nominal, fair, serious, critical.
    static var state: ProcessInfo.ThermalState { ProcessInfo.processInfo.thermalState }

    static func stateText(_ s: ProcessInfo.ThermalState) -> String {
        switch s {
        case .nominal: return L("normal", "normal")
        case .fair: return L("warm", "warm")
        case .serious: return L("hot, slowing down", "heiß, drosselt")
        case .critical: return L("critical", "kritisch")
        @unknown default: return L("unknown", "unbekannt")
        }
    }
}

/// "The Mac has been slowing down for 5 minutes": macOS says `serious` or `critical` without a break for
/// `after` seconds. One message per stretch; a break (state below serious) starts a new one. Pure; the
/// caller feeds it the state every time it reads it.
struct ThrottleWatch: Equatable {
    static let after: TimeInterval = 5 * 60
    private(set) var since: Date?
    private(set) var told = false

    /// The message to show now, or nil.
    mutating func observe(_ state: ProcessInfo.ThermalState, now: Date = Date()) -> String? {
        guard state.rawValue >= ProcessInfo.ThermalState.serious.rawValue else { since = nil; told = false; return nil }
        if since == nil { since = now }
        guard !told, let s = since, now.timeIntervalSince(s) >= Self.after else { return nil }
        told = true
        let min = Int(now.timeIntervalSince(s) / 60)
        return L("The Mac has been slowing down for \(min) min.", "Der Mac drosselt seit \(min) Min.")
    }
}

/// A minimal reader for the System Management Controller: read-only, no root. The struct must match the
/// kernel's SMCKeyData_t byte for byte (80 bytes), hence the explicit padding after `attr`.
final class SMC {
    static let shared = SMC()

    private struct Vers { var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0; var release: UInt16 = 0 }
    private struct PLimit { var version: UInt16 = 0, length: UInt16 = 0; var cpu: UInt32 = 0, gpu: UInt32 = 0, mem: UInt32 = 0 }
    private struct KeyInfo { var dataSize: UInt32 = 0; var dataType: UInt32 = 0; var attr: UInt8 = 0; var pad: (UInt8, UInt8, UInt8) = (0, 0, 0) }
    private struct KeyData {
        var key: UInt32 = 0; var vers = Vers(); var pLimit = PLimit(); var info = KeyInfo()
        var result: UInt8 = 0, status: UInt8 = 0, data8: UInt8 = 0; var data32: UInt32 = 0
        var bytes: (UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0)
    }

    private var conn: io_connect_t = 0

    private init() {
        guard MemoryLayout<KeyData>.stride == 80 else { return }
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard svc != 0 else { return }
        defer { IOObjectRelease(svc) }
        if IOServiceOpen(svc, mach_task_self_, 0, &conn) != KERN_SUCCESS { conn = 0 }
    }

    private static func code(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    private func call(_ input: inout KeyData) -> KeyData? {
        var out = KeyData(); var size = MemoryLayout<KeyData>.stride
        let r = IOConnectCallStructMethod(conn, 2, &input, MemoryLayout<KeyData>.stride, &out, &size)
        return r == KERN_SUCCESS && out.result == 0 ? out : nil
    }

    func read(_ key: String) -> [UInt8]? {
        guard conn != 0 else { return nil }
        var ask = KeyData(); ask.key = Self.code(key); ask.data8 = 9  // read key info
        guard let info = call(&ask), info.info.dataSize > 0, info.info.dataSize <= 32 else { return nil }
        var rd = KeyData(); rd.key = Self.code(key); rd.info.dataSize = info.info.dataSize; rd.data8 = 5  // read bytes
        guard let o = call(&rd) else { return nil }
        return Array(withUnsafeBytes(of: o.bytes) { Array($0) }.prefix(Int(info.info.dataSize)))
    }

    /// Apple silicon stores fan speeds as little-endian floats.
    func fanRPM() -> Double? {
        guard let n = read("FNum")?.first, n > 0 else { return nil }
        let speeds: [Double] = (0..<Int(min(n, 4))).compactMap { i in
            guard let b = read("F\(i)Ac"), b.count == 4 else { return nil }
            let v = Double(b.withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
            return v >= 0 && v < 20_000 ? v : nil
        }
        return speeds.isEmpty ? nil : speeds.reduce(0, +) / Double(speeds.count)
    }
}
