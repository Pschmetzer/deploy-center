// Deploy Center for iPhone — A number with its word, in the app's language (L). Foundation only: ios/Tests/team-rules.sh
// compiles it on Linux too.

import Foundation

/// "1 commit", "3 commits", "100+ PRs": the number with the singular or plural word.
func plural(_ n: Int, _ one: (String, String), _ many: (String, String), atLeast: Bool = false) -> String {
    "\(n)\(atLeast ? "+" : "") " + (n == 1 && !atLeast ? L(one.0, one.1) : L(many.0, many.1))
}
