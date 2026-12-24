// File paths in a build log as links (LogLinks.swift).
import Foundation

func suite_log_links() {
    func found(_ s: String) -> [String] { LogLinks.find(s).map { "\($0.path):\($0.line)" } }
    expect("log links: a path with a line", found("Error in ./src/app/page.tsx:42:7"), ["src/app/page.tsx:42"])
    expect("log links: the build machine's folder", found("/vercel/path0/app/[id]/page.tsx(9,3): error"), ["app/[id]/page.tsx:9"])
    expect("log links: a web address is none", found("GET http://shop.example/assets/main.js:3"), [])
    expect("log links: a dependency is none", found("at node_modules/next/dist/a.js:1:2"), [])
    expect("log links: another absolute path is none", found("at /usr/lib/node/x.js:1"), [])
    let base = LogLinks.base(repo: "acme/shop", sha: "abc1234")
    expect("log links: the file at the commit", base.flatMap { LogLinks.url(base: $0, path: "src/a b.ts", line: 3) }?.absoluteString ?? "",
           "https://github.com/acme/shop/blob/abc1234/src/a%20b.ts#L3")
    expect("log links: no commit, no link", LogLinks.base(repo: "acme/shop", sha: nil) == nil, true)
}
