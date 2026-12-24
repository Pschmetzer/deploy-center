// Deploy Center — A note can end on a day ("valid until"): afterwards it is gone from the row by itself.

import SwiftUI

enum NoteExpiry {
    static let key = "noteUntil"

    static func until(_ row: String, defaults: UserDefaults = .standard) -> Date? {
        (defaults.dictionary(forKey: key) as? [String: Double])?[row].map { Date(timeIntervalSince1970: $0) }
    }

    /// A moment on the picked day, for the dialog: the stored end is already the start of the next one, and saving
    /// that again would add a day each time.
    static func lastDay(_ row: String, defaults: UserDefaults = .standard) -> Date? {
        until(row, defaults: defaults)?.addingTimeInterval(-1)
    }

    /// Valid to the end of the picked day; nil keeps the note for good.
    static func set(_ row: String, _ day: Date?, defaults: UserDefaults = .standard, calendar: Calendar = .current) {
        var all = (defaults.dictionary(forKey: key) as? [String: Double]) ?? [:]
        all[row] = day.flatMap { calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: $0))?.timeIntervalSince1970 }
        defaults.set(all, forKey: key)
    }

    static func expired(_ row: String, now: Date = Date(), defaults: UserDefaults = .standard) -> Bool {
        until(row, defaults: defaults).map { $0 <= now } ?? false
    }
}

struct NoteUntilPicker: View {
    @Binding var until: Date?

    var body: some View {
        HStack {
            Toggle(L("Valid until", "Gilt bis"), isOn: Binding(get: { until != nil }, set: { until = $0 ? Date().addingTimeInterval(7 * 86400) : nil }))
            if until != nil {
                DatePicker("", selection: Binding(get: { until ?? Date() }, set: { until = $0 }), displayedComponents: .date)
                    .labelsHidden().accessibilityLabel(L("Last day of the note", "Letzter Tag der Notiz"))
            }
        }
    }
}
