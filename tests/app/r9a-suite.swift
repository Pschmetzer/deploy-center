// Round r9a: roadmap leftovers. All names are made up; nothing real is called.

import Foundation

@MainActor func suite_r9a() {
    r9aTimeChoices()
}

private func r9aTimeChoices() {
    expect("time choices: half hours of a day", TimeChoices.list(end: false, current: nil).count, 48)
    expect("time choices: an end may be 24:00", TimeChoices.list(end: true, current: nil).last ?? "", "24:00")
    expect("time choices: a time of the file stays", Array(TimeChoices.list(end: false, current: "00:15").prefix(3)), ["00:00", "00:15", "00:30"])
}
