// Deploy Center for iPhone — Read-only extras of the store (pull requests, previews, build time). They change nothing.

import Foundation

extension PhoneStore {
    func openPulls(_ p: PhoneProject) async throws -> [OpenPull] {
        if demo { return DemoData.pulls(p) }
        guard let repo = p.repo, let branch = p.branch else { return [] }
        return try await GitHub(token: token(.github)).openPulls(repo: repo, branch: branch)
    }
    func previews(_ p: PhoneProject) async throws -> [PreviewDeploy] {
        if demo { return DemoData.previews() }
        return try await vercel().previews(p)
    }
    func buildTime(since: Date, before: Date? = nil) async throws -> BuildUsage {
        if demo { return before == nil ? DemoData.usage() : DemoData.usageLastMonth() }
        return try await vercel().buildTime(since: since, before: before)
    }
}
