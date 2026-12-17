// Deploy Center for iPhone — Made-up pull requests, previews and build time for the demo mode.

import Foundation

extension DemoData {
    static func pulls(_ p: PhoneProject) -> [OpenPull] {
        [OpenPull(number: 42, title: "Faster start", author: "sam", checks: .passed),
         OpenPull(number: 41, title: "Tidy the tests", author: "kim", draft: true, checks: .running)]
    }
    static func previews(now: Date = Date()) -> [PreviewDeploy] {
        [PreviewDeploy(id: "demo-preview", url: URL(string: "https://preview.example.com")!, branch: "new-header",
                       title: "New header", at: now.addingTimeInterval(-3600))]
    }
    static func usage() -> BuildUsage { BuildUsage(seconds: ["Atlas-214": 1260, "Harbor-307": 780, "Nova-820": 240], builds: 19) }
}
