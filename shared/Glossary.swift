// Deploy Center — the words of the trade, one sentence each, for the "?" beside them on the Mac and the iPhone. The long
// version is docs/GLOSSARY.md (and .de.md); `heading` names the entry there, and the tests hold the two together.

import Foundation

enum GlossaryTerm: String, CaseIterable, Identifiable {
    case rollback, preview, ignoreCommand

    var id: String { rawValue }

    /// The "## …" heading in docs/GLOSSARY.md and docs/GLOSSARY.de.md.
    var heading: (en: String, de: String) {
        switch self {
        case .rollback: return ("Rollback", "Rollback")
        case .preview: return ("Preview deployment", "Preview-Deployment")
        case .ignoreCommand: return ("Ignored Build Step", "Ignored Build Step")
        }
    }

    func title(german: Bool) -> String {
        switch self {
        case .rollback: return "Rollback"
        case .preview: return german ? "Vorschau" : "Preview"
        case .ignoreCommand: return "Ignore command"
        }
    }

    func text(german: Bool) -> String {
        switch self {
        case .rollback: return german ? "Ein Rollback stellt live wieder den Stand her, der vor dem jetzigen live war."
                                      : "A rollback makes the deploy that was live before the current one live again."
        case .preview: return german ? "Eine Vorschau ist ein Build unter eigener Adresse, der die Live-Seite nicht ersetzt."
                                     : "A preview is a build with its own address that does not replace the live site."
        case .ignoreCommand: return german ? "Ein Ignore command (Ignored Build Step) ist ein Befehl beim Anbieter, der entscheidet, ob ein Build läuft oder übersprungen wird."
                                           : "An ignore command (Ignored Build Step) is a command at the host that decides whether a build runs or is skipped."
        }
    }
}
