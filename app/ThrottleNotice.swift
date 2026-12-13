// Deploy Center — in the footer while macOS throttles the Mac.

import SwiftUI

struct ThrottleNotice: View {
    @ObservedObject private var perf = PerfMonitor.shared

    var body: some View {
        if perf.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue {
            Label(L("Mac is throttling, builds take longer", "Mac drosselt, Builds dauern länger"), systemImage: "thermometer.high")
                .font(.caption).foregroundStyle(Color.warningText)
        }
    }
}
