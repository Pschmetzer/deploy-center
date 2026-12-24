// The before/after picture shows the site, not the health path that was checked. All names are made up.

import Foundation

@MainActor func suite_site_shot_page() {
    let health = URL(string: "https://shop.example/api/health")!
    expect("shot: the site, not the health path", Store.shotURL("https://shop.example", checked: health).absoluteString, "https://shop.example")
    expect("shot: without a site link the checked address", Store.shotURL(nil, checked: health), health)
}
