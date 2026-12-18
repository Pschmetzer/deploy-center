// The browser's Vercel and Render side (HostBrowser.swift): hosts, build pages, the masked log, the brief. Fake names only.
import Foundation

func suite_host_browser() {
    expect("host: vercel.com is Vercel", HostBrowser.platform(URL(string: "https://vercel.com/team/app")) == .vercel, true)
    expect("host: the Render dashboard", HostBrowser.platform(URL(string: "https://dashboard.render.com/web/srv-1")) == .render, true)
    expect("host: a look-alike is no host", HostBrowser.platform(URL(string: "https://vercel.com.example.org/")) == nil, true)
    expect("host: sign-in pages are allowed", HostBrowser.allowed(URL(string: "https://github.com/login")), true)
    expect("host: another site is not", HostBrowser.allowed(URL(string: "https://example.org/")), false)
    expect("host: plain http is not", HostBrowser.allowed(URL(string: "http://vercel.com/")), false)
    expect("host: a Vercel build page without dpl_",
           HostBrowser.buildURL(.vercel, dashboard: URL(string: "https://vercel.com/team/app"), deployID: "dpl_AbC123")?.absoluteString ?? "", "https://vercel.com/team/app/AbC123")
    expect("host: a Render build page",
           HostBrowser.buildURL(.render, dashboard: URL(string: "https://dashboard.render.com/web/srv-1"), deployID: "dep-9")?.absoluteString ?? "", "https://dashboard.render.com/web/srv-1/deploys/dep-9")
    expect("host: an odd deploy id gives no page", HostBrowser.buildURL(.render, dashboard: URL(string: "https://dashboard.render.com/web/srv-1"), deployID: "../x") == nil, true)
    let fake = "ghp" + "_" + String(repeating: "FAKE", count: 9)   // built at run time: no token-shaped text in the file
    let home = "/Us" + "ers/someone"   // built at run time: no home path in the file
    let log = "Cloning\nTOKEN=\(fake)\nError: build failed in \(home)/app"
    let out = HostBrowser.redacted(log)
    expect("host: a token is masked", out.contains(fake.prefix(16)), false)
    expect("host: the home folder is masked", out.contains("someone"), false)
    let brief = HostBrowser.brief(project: "demo-app", host: "Vercel", commit: "abc1234", page: "https://vercel.com/team/app/X1?token=secret#f", log: log)
    expect("host: the brief names project and commit", brief.contains("demo-app") && brief.contains("abc1234"), true)
    expect("host: the page address loses its query", brief.contains("token=secret"), false)
    let long = (1...2000).map { "line \($0)" }.joined(separator: "\n") + "\nError: boom\nafter"
    expect("host: a long log is cut around the error", HostBrowser.redacted(long).components(separatedBy: "\n").count <= HostBrowser.lineLimit, true)
}
