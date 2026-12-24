// App tests: the repository read from a dropped address (RepoDrop.swift). Called from tests/app/main.swift.
import Foundation

@MainActor func suite_repo_drop() {
    func repo(_ s: String) -> String { URL(string: s).flatMap(RepoAddress.repo) ?? "-" }
    expect("repo drop: a repository page", repo("https://github.com/acme/shop"), "acme/shop")
    expect("repo drop: a clone address and a deeper page", [repo("https://github.com/acme/shop.git"), repo("https://www.github.com/acme/shop/pull/3")], ["acme/shop", "acme/shop"])
    expect("repo drop: another host, an owner alone or a file say nothing",
           [repo("https://shop.example/acme/shop"), repo("https://github.com/acme"), repo("file:///tmp/a/b")], ["-", "-", "-"])
}
