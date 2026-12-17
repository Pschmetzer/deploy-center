// Fixes from the list "Mac app A-L" (17.12.2026), batch 6: duplicates.
import Foundation

func suite_ideen_al6() {
    let ps = ["/Users/me/aaaaaaaaaaaa/f.bin", "/a/b/c/d/f.bin"]
    expect("al6: the shortest path is the shallowest, not the fewest characters",
           DupeRules.toTrash(ps, rule: .shortestPath, mtimes: [:]), ["/a/b/c/d/f.bin"])
}
