// Deploy Center — "Why deploy by hand?" on the help page: the idea and one worked example, without a price.

import SwiftUI

struct WhyByHandSection: View {
    var body: some View {
        Section {
            Text(L("With auto-deploy, a push to the production branch starts a build, finished or not. By hand, the commits wait and one deploy takes all of them live.",
                   "Mit Auto-Deploy startet ein Push auf den Produktions-Branch einen Build, fertig oder nicht. Von Hand warten die Commits, und ein Deploy bringt alle zusammen live."))
            Text(L("Example for one project: 10 pushes a day, 3 minutes a build. Auto-deploy, if every build runs to the end: 10 × 3 = 30 build minutes a day, 600 in 20 working days (less when the host cancels or skips outdated builds). One deploy each evening: 3 minutes a day, 60 in 20 working days.",
                   "Beispiel für ein Projekt: 10 Pushes am Tag, 3 Minuten je Build. Auto-Deploy, wenn jeder Build durchläuft: 10 × 3 = 30 Build-Minuten am Tag, 600 in 20 Arbeitstagen (weniger, wenn der Host überholte Builds abbricht oder auslässt). Ein Deploy am Abend: 3 Minuten am Tag, 60 in 20 Arbeitstagen."))
                .foregroundStyle(.secondary)
        } header: {
            Text(L("Why deploy by hand?", "Warum deployen von Hand?"))
        }
    }
}
