// Deploy Center — The order of the platform tabs, dragged in Settings → Platforms. It also decides ⌘1, ⌘2 …

import Foundation

enum TabOrder {
    static let key = "platformTabOrder"
    static var saved: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    /// The dragged ones first in their order, the others after them as they came.
    static func apply(_ list: [ProviderInfo], _ order: [String] = saved) -> [ProviderInfo] {
        order.compactMap { id in list.first { $0.id == id } } + list.filter { !order.contains($0.id) }
    }

    /// `ids` with `id` dropped on `target`: it takes that place, from above or from below.
    static func moved(_ ids: [String], _ id: String, onto target: String) -> [String] {
        guard id != target, let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: target) else { return ids }
        var out = ids
        out.remove(at: from)
        out.insert(id, at: to)
        return out
    }
}

extension Store {
    func moveTab(_ id: String, onto target: String) {
        let ids = TabOrder.apply(providers).map(\.id), new = TabOrder.moved(ids, id, onto: target)
        guard new != ids else { return }
        objectWillChange.send()
        UserDefaults.standard.set(new, forKey: TabOrder.key)
    }
}
