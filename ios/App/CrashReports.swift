// Deploy Center for iPhone — asks iOS for the app's crash and hang reports (MetricKit). They arrive on a later start
// and stay on this iPhone (CrashLog.swift); nothing is sent.

import Foundation
import MetricKit

final class CrashReports: NSObject, MXMetricManagerSubscriber, Sendable {
    static let shared = CrashReports()

    func start() { MXMetricManager.shared.add(self) }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for p in payloads { CrashLog.add(CrashLog.blocks(fromDiagnostics: p.jsonRepresentation()), at: p.timeStampEnd) }
    }
}
