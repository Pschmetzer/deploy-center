// Deploy Center — Tolerant decoding helpers shared by the models: a missing or odd field is
// "unknown", never a failed sheet.

import Foundation

/// One element of a list that may not decode; the rest of the list still does.
struct Lossy<T: Decodable>: Decodable {
    let value: T?; let error: String?
    init(from decoder: Decoder) throws {
        do { value = try T(from: decoder); error = nil } catch { value = nil; self.error = briefDecodingError(error) }
    }
}

/// What went wrong and where, for the log: not the whole dump with its underlying errors.
func briefDecodingError(_ error: Error) -> String {
    guard let e = error as? DecodingError else { return String(describing: type(of: error)) }
    let what: String, context: DecodingError.Context
    switch e {
    case .typeMismatch(let t, let c): what = "not a \(t)"; context = c
    case .valueNotFound(let t, let c): what = "no \(t)"; context = c
    case .keyNotFound(let k, let c): what = "missing \(k.stringValue)"; context = c
    case .dataCorrupted(let c): what = "corrupted"; context = c
    @unknown default: return "DecodingError"
    }
    let path = context.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
    return path.isEmpty ? what : "\(what) at \(path)"
}

struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ s: String) { stringValue = s }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

/// An element that could not be read becomes nil and is dropped, instead of failing the whole list.
struct Skippable<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

struct Lax {
    let c: KeyedDecodingContainer<AnyKey>?
    init(_ d: Decoder) { c = try? d.container(keyedBy: AnyKey.self) }
    init(container: KeyedDecodingContainer<AnyKey>?) { c = container }

    func num(_ k: String) -> Double? {
        guard let c else { return nil }
        if let d = try? c.decodeIfPresent(Double.self, forKey: AnyKey(k)) { return d }
        // A number sent as text still counts.
        if let s = try? c.decodeIfPresent(String.self, forKey: AnyKey(k)) { return Double(s) }
        return nil
    }
    func str(_ k: String) -> String? {
        guard let c else { return nil }
        return try? c.decodeIfPresent(String.self, forKey: AnyKey(k))
    }
    func bool(_ k: String) -> Bool? {
        guard let c else { return nil }
        return try? c.decodeIfPresent(Bool.self, forKey: AnyKey(k))
    }
    func obj<T: Decodable>(_ k: String) -> T? {
        guard let c else { return nil }
        return try? c.decodeIfPresent(T.self, forKey: AnyKey(k))
    }
    func list<T: Decodable>(_ k: String) -> [T] {
        guard let c, let raw = try? c.decodeIfPresent([Skippable<T>].self, forKey: AnyKey(k)) else { return [] }
        return raw.compactMap { $0.value }
    }
    func sub(_ k: String) -> Lax {
        guard let c else { return Lax(container: nil) }
        return Lax(container: try? c.nestedContainer(keyedBy: AnyKey.self, forKey: AnyKey(k)))
    }
}
