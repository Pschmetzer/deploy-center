// Fixes from the list "Mac app A-L" (17.12.2026), batch 5: autoship.
import Foundation

func suite_ideen_al5() {
    for p in [".", ".*", "^", ".+", "^.*$"] { expect("al5: \(p) approves everything", AutoshipConfig.approvesEverything(p), true) }
    for p in ["^fix:", "release", "\\[auto\\]"] { expect("al5: \(p) does not", AutoshipConfig.approvesEverything(p), false) }
    expect("al5: a broken pattern is not a catch-all", AutoshipConfig.approvesEverything("("), false)
    var c = AutoshipConfig(); c.patterns = ["^fix:", ".*"]
    expect("al5: the warning names it", c.warning?.contains(".*") ?? false, true)
    c.patterns = ["^fix:"]
    expect("al5: no warning for a normal pattern", c.warning == nil, true)
}
