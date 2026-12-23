// App tests: a load that hangs on a view with nothing in it yet still runs (app/Shipped.swift,
// app/SimGuard.swift). SwiftUI runs no task on an empty Group or an EmptyView, so these views are hosted in a window
// that is never shown. Each one sits beside a sibling, as in the app: alone as the root, even an empty view's task runs.

import AppKit
import SwiftUI

@MainActor func suite_hidden_tasks() {
    _ = NSApplication.shared
    /// Hosts the view and turns the run loop until `done`, three seconds at most.
    func host<V: View>(_ view: V, until done: (NSHostingView<V>) -> Bool) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: view)
        window.contentView = hosting
        let end = Date().addingTimeInterval(3)
        while !done(hosting) && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        window.contentView = nil
    }

    let asked = Box<Bool>()
    Tool.testRunner = { args in
        if args.first == "merges" { asked.value = true }
        throw ToolError(message: "not in this test")
    }
    host(HStack { Text("header"); MergesHeadline(store: Store()) }) { _ in asked.value == true }
    expect("hidden: the merges line asks while it is still empty", asked.value == true, true)
    Tool.testRunner = nil

    SimGuard.shared.status = nil; SimGuard.shared.hasXcode = true
    let simAsked = Box<Bool>()
    Tool.testRunner = { args in
        if args.first == "sim" { simAsked.value = true }
        throw ToolError(message: "not in this test")
    }
    host(Form { SimGuardSettings() }) { _ in simAsked.value == true }
    expect("hidden: the simulator section asks for its status", simAsked.value == true, true)
    SimGuard.shared.hasXcode = true
    Tool.testRunner = nil

    // Nothing waits, but a deploy took a pull request live: the section loads that and shows.
    let shop = Item(id: "hidden-shop", name: "hidden-shop", detail: "", platform: .vercel, deployable: true, auto: false, note: nil, link: nil)
    Journal.append(JournalEntry(platform: "vercel", name: "hidden-shop", result: "live", seconds: nil, detail: nil)
        .with(prs: [ShippedPR(n: 7, title: "Fix the cart")], repo: "acme/shop"))
    Journal.flush()
    var height: CGFloat = 0
    host(VStack(spacing: 0) { Color.clear.frame(width: 1, height: 1); ShippedSection(item: shop) }) { view in height = view.fittingSize.height; return height > 1 }
    expect("hidden: what went live shows with nothing waiting", height > 1, true)
}
