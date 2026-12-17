// Fixes from the list "Mac app A-L" (17.12.2026), batch 10: cooling log.
import Foundation

func suite_ideen_al10() {
    expect("al10: junk lines are counted", CoolingLog.skipped(text: "not json\n\n{\"also\": \n"), 2)
    expect("al10: an empty log has none", CoolingLog.skipped(text: ""), 0)
}
