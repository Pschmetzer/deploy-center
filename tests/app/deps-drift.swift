// Dependency drift (DepsDrift.swift, `deploys deps-drift`): reading the report, the toast.
import Foundation

func suite_deps_drift() {
    let json = #"{"dev":false,"packages":[{"package":"react","newest":"19","majors":[{"major":"19","repos":["acme/shop"],"specs":["^19.0.0"]},{"major":"18","repos":["acme/docs"],"specs":["^18.3.1"]}],"repos":2,"behind":["acme/docs"]}],"drifting":1}"#
    let r = DepsDrift.parse(Data(json.utf8))
    expect("deps drift: read", "\(r?.drifting ?? 0) \(r?.packages.first?.behind ?? [])", "1 [\"acme/docs\"]")
    expect("deps drift: a broken answer is nil", DepsDrift.parse(Data("[]".utf8)) == nil, true)
    expect("deps drift: the toast names the package", DepsDrift.line(r).contains("react"), true)
    expect("deps drift: no report", DepsDrift.line(nil), L("Dependency drift copied", "Abhängigkeits-Drift kopiert"))
}
