// Deploy Center — what the save panel of a video export asks besides the place: what the video is for, the quality and
// the size to expect (VideoExport.swift).

import SwiftUI

final class ExportChoice: ObservableObject {
    @Published var preset = ExportPreset.free
    @Published var formats: Set<ExportFormat> = [.asCut]
    @Published var quality = VideoQuality(rawValue: UserDefaults.standard.string(forKey: VideoQuality.key) ?? "") ?? .best
}

struct ExportOptions: View {
    let project: VideoProject
    @ObservedObject var choice: ExportChoice
    @State private var most: [VideoQuality: Int64] = [:]

    private var seconds: Double { project.range.exported(total: project.total).map { $0.end - $0.start } ?? 0 }

    private func wanted(_ f: ExportFormat) -> Binding<Bool> {
        Binding(get: { choice.formats.contains(f) }, set: { on in if on { choice.formats.insert(f) } else { choice.formats.remove(f) } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(L("For", "Für"), selection: $choice.preset) { ForEach(ExportPreset.allCases) { Text($0.name).tag($0) } }.fixedSize()
            HStack {
                Text(L("Formats", "Formate"))
                ForEach(ExportFormat.allCases) { Toggle($0.name, isOn: wanted($0)) }
            }
            HStack {
                Picker(L("Quality", "Qualität"), selection: $choice.quality) { ForEach(VideoQuality.allCases) { Text($0.name).tag($0) } }.fixedSize()
                // The system's figure is for the cut's own frame.
                Text(choice.formats == [.asCut] ? most[choice.quality].map { L("up to ", "bis zu ") + $0.formatted(.byteCount(style: .file)) } ?? " " : " ")
                    .foregroundStyle(.secondary).monospacedDigit().frame(width: 130, alignment: .leading)
            }
            Text(choice.preset.warning(seconds: seconds) ?? " ").font(.callout).foregroundStyle(.orange).lineLimit(2)
        }
        .padding(12)
        .frame(width: 600, height: 150, alignment: .topLeading)
        .onChange(of: choice.preset) { _, new in
            choice.formats = [new.format]
            if new != .free { choice.quality = new.small ? .small : .best }
        }
        .task { for q in VideoQuality.allCases { most[q] = await project.mostBytes(q) } }
    }
}
