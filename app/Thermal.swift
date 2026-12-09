import Foundation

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
