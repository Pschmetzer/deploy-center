// Company distribution (IDEEN-74 Q): the minimum version with a build, the build in the MDM feedback, and the
// Guided Access hint. Foundation only: ios/Tests/team-rules.sh runs these on Linux, ios/test.sh on a Mac.

import Foundation

func runDistributionTests() {
    check(ManagedConfig.version("1.4.0 (120)") == [1, 4, 0, 120] && ManagedConfig.version("1.4 (7)") == [1, 4, 0, 7], "distribution: a version with a build")
    check(ManagedConfig.version("1.4 ()") == nil && ManagedConfig.version("1.4 (x)") == nil && ManagedConfig.version("(3)") == nil
          && ManagedConfig.version("1.4 (-1)") == nil, "distribution: a broken build is refused")
    let withBuild = ManagedConfig.read(["minimumAppVersion": "1.4.0 (120)"])
    check(withBuild.problems.isEmpty && withBuild.minimumAppVersion == "1.4.0 (120)", "distribution: the MDM may name a build")
    check(withBuild.versionOK("1.4.0", build: "120") && withBuild.versionOK("1.4.0", build: "121") && withBuild.versionOK("1.4.1", build: "1"),
          "distribution: the same version from that build on, and any newer version")
    check(!withBuild.versionOK("1.4.0", build: "119") && !withBuild.versionOK("1.4.0") && !withBuild.versionOK("1.3.9", build: "500"),
          "distribution: an older build, an unknown build or an older version is too old")
    let plain = ManagedConfig.read(["minimumAppVersion": "1.4"])
    check(plain.versionOK("1.4.0", build: "1") && plain.versionOK("1.4") && !plain.versionOK("1.3.9", build: "999"), "distribution: without a build in the minimum the build does not count")
    check(ManagedConfig.read(["minimumAppVersion": "1.4 build 7"]).problems.contains { $0.hasPrefix("minimumAppVersion") }, "distribution: an unreadable minimum is a problem")
    let f = ManagedConfig.feedback(config: withBuild, appVersion: "1.4.0", appBuild: "119", keysSet: [], oldestKeyDays: nil, now: Date(timeIntervalSince1970: 0))
    check(f["appBuild"] as? String == "119" && f["versionOK"] as? Bool == false, "distribution: the feedback names the build and whether it is enough")
    check(ManagedConfig.feedback(config: plain, appVersion: "1.4", keysSet: [], oldestKeyDays: nil, now: Date())["appBuild"] == nil, "distribution: no build, no field")
    check(GuidedAccessHint.offer(guidedAccess: true, wallMode: false, dismissed: false) && !GuidedAccessHint.offer(guidedAccess: true, wallMode: true, dismissed: false)
          && !GuidedAccessHint.offer(guidedAccess: false, wallMode: false, dismissed: false) && !GuidedAccessHint.offer(guidedAccess: true, wallMode: false, dismissed: true),
          "distribution: the wall display is offered once in Guided Access or Single App Mode")
}
