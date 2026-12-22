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

    static func openings(_ path: String) -> String {
        let base = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        return L("Make three variants of the opening of the video cut in this file: \(path)\n\(format)\nWrite each as a whole cut into a file of its own beside it: \(base)-opening-1.json, \(base)-opening-2.json and \(base)-opening-3.json. Do not change the file itself, do not render. Tell me in one line each what is different.",
                 "Mach drei Varianten für den Anfang des Videoschnitts in dieser Datei: \(path)\n\(format)\nSchreib jede als ganzen Schnitt in eine eigene Datei daneben: \(base)-opening-1.json, \(base)-opening-2.json und \(base)-opening-3.json. Ändere die Datei selbst nicht, rendere nicht. Sag mir zu jeder in einer Zeile, was anders ist.")
    }

    static func weakSpots(_ path: String) -> String {
        L("Find the weak spots of the video cut in this file (slow, repeated, unclear, bad sound): \(path)\nWrite each as a marker into metadata.markers of that file: {\"seconds\": second of the finished video, \"text\": what is weak and what would help}. Keep the markers that are there and change nothing else.",
          "Finde die schwachen Stellen im Videoschnitt in dieser Datei (zäh, wiederholt, unklar, schlechter Ton): \(path)\nSchreib jede als Marker in metadata.markers der Datei: {\"seconds\": Sekunde im fertigen Video, \"text\": was schwach ist und was helfen würde}. Behalte die vorhandenen Marker und ändere sonst nichts.")
    }

    static func title(_ path: String) -> String {
        L("Suggest a title, a description and hashtags for the video of the cut in this file: \(path)\nShow them to me and write them into metadata.title, metadata.description and metadata.hashtags (a list) of that file. Change nothing else.",
          "Schlag Titel, Beschreibung und Hashtags für das Video zum Schnitt in dieser Datei vor: \(path)\nZeig sie mir und schreib sie in metadata.title, metadata.description und metadata.hashtags (eine Liste) der Datei. Ändere sonst nichts.")
    }

    static func translate(_ path: String) -> String {
        L("Translate the subtitles of the video cut in this file: \(path)\nAsk me first into which language. Change only the texts under subtitles and keep their times and every other field. If the subtitles are in a file of their own, write the translation into a new file beside it, name that one in the cut and leave the old file as it is.",
          "Übersetze die Untertitel des Videoschnitts in dieser Datei: \(path)\nFrag mich zuerst, in welche Sprache. Ändere nur die Texte unter subtitles und behalte ihre Zeiten und jedes andere Feld. Liegen die Untertitel in einer eigenen Datei, schreib die Übersetzung in eine neue Datei daneben, trag diese im Schnitt ein und lass die alte, wie sie ist.")
    }

    static func firstCut(folder: String, into path: String) -> String {
        L("Make a first cut from the raw material in this folder with OpenMontage: \(folder)\nLook at what is there, pick the good parts and write the cut to the new file \(path). Write it as an edit_decisions.json: cuts with id, source (full path), in_seconds, out_seconds and speed. Leave the raw material as it is and do not render.",
          "Mach mit OpenMontage einen ersten Schnitt aus dem Rohmaterial in diesem Ordner: \(folder)\nSieh dir an, was da ist, wähle die guten Stellen und schreib den Schnitt in die neue Datei \(path). Schreib sie als edit_decisions.json: cuts mit id, source (voller Pfad), in_seconds, out_seconds und speed. Lass das Rohmaterial, wie es ist, und rendere nicht.")
    }
}
