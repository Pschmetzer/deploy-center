// Fixes from the list "Mac app A-L" (17.12.2026), batch 10: cooling log.
import Foundation

func suite_ideen_al10() {
    expect("al10: junk lines are counted", CoolingLog.skipped(text: "not json\n\n{\"also\": \n"), 2)
    expect("al10: an empty log has none", CoolingLog.skipped(text: ""), 0)
    let both = CoolingLog.parse(text: "not json\n\n{\"also\": \n")
    expect("al10: one pass counts the junk lines too", both.skipped, 2)
    expect("al10: one pass reads no sample from junk", both.samples.count, 0)
}
