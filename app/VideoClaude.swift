// Deploy Center — Claude in the video editor (VideoEditor.swift): the prompts. Claude opens with them filled in
// (ClaudeOpen) and the person sends them; nothing goes out by itself. Only texts here, so the tests can check them.

import Foundation

enum ClaudePrompt {
    /// What every prompt that lets Claude write a cut has to say.
    static var format: String {
        L("It is an edit_decisions.json from OpenMontage: cuts with id, source, in_seconds and out_seconds (seconds of the source) and speed. Keep every field you do not need to change, and the ids.",
          "Es ist eine edit_decisions.json aus OpenMontage: cuts mit id, source, in_seconds und out_seconds (Sekunden der Quelle) und speed. Behalte jedes Feld, das du nicht ändern musst, und die ids.")
    }

    static func render(_ path: String) -> String {
        L("Render the video from the cut in this file with OpenMontage: \(path)\nTake the clips, format, narration, music and subtitles as the file has them and do not change it. Tell me where the finished video is.",
          "Rendere mit OpenMontage das Video aus dem Schnitt in dieser Datei: \(path)\nNimm Clips, Format, Sprecher, Musik und Untertitel so, wie sie in der Datei stehen, und ändere sie nicht. Sag mir, wo das fertige Video liegt.")
    }

    static func change(_ path: String, _ request: String) -> String {
        L("Change the video cut in this file: \(path)\n\(format)\nChange that file only and do not render.\nWhat to change: \(request)",
          "Ändere den Videoschnitt in dieser Datei: \(path)\n\(format)\nÄndere nur diese Datei und rendere nicht.\nWas sich ändern soll: \(request)")
    }

    static var examples: [String] {
        [L("Cut it to 20 seconds", "Kürze auf 20 Sekunden"),
         L("Make the opening stronger", "Mach den Anfang stärker"),
         L("Make it faster", "Mach es schneller")]
    }
}
