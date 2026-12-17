// Fixes from the list "Mac app A-L" (17.12.2026), batch 8: disk report errors.
import Foundation

func suite_ideen_al8() {
    do { _ = try DiskDecode.decode(DiskReport.self, from: Data("warning: old script".utf8)); expect("al8: garbage fails", true, false) }
    catch { expect("al8: the error shows the start of the answer", error.localizedDescription.contains("warning: old script"), true) }
    do { _ = try DiskDecode.decode(DiskReport.self, from: Data()); expect("al8: empty fails", true, false) }
    catch { expect("al8: an empty answer is named", error.localizedDescription.contains(L("(nothing)", "(nichts)")), true) }
}
