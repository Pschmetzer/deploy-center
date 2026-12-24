// ⌘A (SelectAllTarget.swift): the text where somebody types, the projects otherwise.
import AppKit
import WebKit

func suite_key_select_all() {
    MainActor.assumeIsolated {
        let web = WKWebView(frame: .zero), inside = NSView()
        web.addSubview(inside)
        expect("select all: a text being typed in", SelectAllTarget.isText(NSTextView()), true)
        expect("select all: the web page", SelectAllTarget.isText(web), true)
        expect("select all: a view inside the web page", SelectAllTarget.isText(inside), true)
        expect("select all: a button leaves it to the list", SelectAllTarget.isText(NSButton()), false)
        expect("select all: nothing focused", SelectAllTarget.isText(nil), false)
    }
}
