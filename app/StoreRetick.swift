// Deploy Center — "Cancel all" in the undo window gives the ticks back.

extension Store {
    /// Ticks these rows (by `Store.key`) again after their queued deploys were cancelled. A row that
    /// is under way stays as it is: there is nothing to start again.
    func retick(_ keys: Set<String>) {
        for key in keys {
            guard let row = item(key: key), !row.state.isActive,
                  let i = items[row.platform]?.firstIndex(where: { $0.id == row.id }) else { continue }
            items[row.platform]?[i].selected = true
        }
    }
}
