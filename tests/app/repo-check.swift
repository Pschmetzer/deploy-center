// Repo checks (RepoCheck.swift, `deploys repo-check --markdown`).
import Foundation

func suite_repo_check() {
    let md = "## Repo checks: 4 problems\n\n- **Branch protection** (needs a look): 1 unprotected: acme/api\n"
    expect("repo-check: problems from the heading", RepoCheck.problems(md) ?? -1, 4)
    expect("repo-check: one problem", RepoCheck.problems("## Repo checks: 1 problem\n") ?? -1, 1)
    expect("repo-check: no heading", RepoCheck.problems("something else") == nil, true)
    expect("repo-check: the toast", RepoCheck.toast(md), L("Repo checks: 4 problems – copied", "Repo-Checks: 4 Probleme – kopiert"))
    expect("repo-check: nothing to fix", RepoCheck.toast("## Repo checks: 0 problems\n"), L("Repo checks: nothing to fix – copied", "Repo-Checks: nichts zu beheben – kopiert"))
    expect("repo-check: a changed clipboard is said", RepoCheck.changedToast(md).isEmpty, false)
}
