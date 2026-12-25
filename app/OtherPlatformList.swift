// Deploy Center — the projects of a platform the app has no own loader for (Netlify, Cloudflare Pages, …): read with
// `deploys list --platform <p> --json` and shown read-only. Nothing here starts a build; deploying stays with the script.

import SwiftUI

/// One row of `deploys list --json`; only the name is a must.
struct OtherProject: Decodable, Identifiable, Equatable {
    let name: String
    let domain: String?, url: String?, lastState: String?
    let lastAt: Double?
    let auto: Bool
    var id: String { name + "|" + (domain ?? url ?? "") }

    init(from decoder: Decoder) throws {
        let l = Lax(decoder)
        guard let n = l.str("name"), !n.isEmpty else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "project without name"))
        }
        name = n
        domain = l.str("domain"); url = l.str("url"); lastState = l.str("lastState")
        lastAt = l.num("lastAt")
        auto = l.bool("auto") ?? false
    }

    /// The site: the own domain, else the platform's address. Pure.
    var link: URL? {
        guard let a = [domain, url].compactMap({ $0 }).first(where: { !$0.isEmpty }) else { return nil }
        return URL(string: a.contains("://") ? a : "https://" + a)
    }

    /// The command that deploys it in a terminal; nil for a name a command line cannot carry safely. Pure.
    static func command(platform: String, name: String) -> String? {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        guard !name.hasPrefix("-"), !name.isEmpty, name.unicodeScalars.allSatisfy(plain.contains) else { return nil }
        return "deploys \(platform) deploy \(name)"
    }
}

struct OtherPlatformList: View {
    let id: String
    let label: String
    @State private var rows: [OtherProject]?
    @State private var failed: String?
    @State private var reading = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("\(label): read-only here. Deploy from the terminal.", "\(label): hier nur zum Lesen. Deployen im Terminal."))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if reading { ProgressView().controlSize(.small).accessibilityLabel(L("Loading", "Lädt")) }
                Button(L("Read again", "Neu lesen")) { Task { await load() } }.disabled(reading).keyboardShortcut("r")
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            Divider()
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: id) { rows = nil; await load() }
    }

    @ViewBuilder private var content: some View {
        if let failed {
            VStack(spacing: 8) {
                ErrorText(failed)
                Button(L("Try again", "Nochmal versuchen")) { Task { await load() } }.disabled(reading)
            }
            .padding().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let rows {
            if rows.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray").font(.system(size: 34)).foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(L("No \(label) projects", "Keine \(label)-Projekte")).font(.headline)
                    Text(L("Check the access with: deploys providers", "Zugang prüfen mit: deploys providers"))
                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                .padding().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(rows) { p in row(p) }
            }
        } else {
            ProgressView(L("Reading \(label) …", "Lese \(label) …")).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func row(_ p: OtherProject) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Demo.mask(p.name)).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 6) {
                    if let s = p.lastState, !s.isEmpty { Text(Row.stateText(s)) }
                    if let t = p.lastAt { Text(Row.ago(Date(timeIntervalSince1970: t))) }
                    Text(p.auto ? L("deploys on push", "deployt bei Push") : L("deploys by hand", "deployt von Hand"))
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let c = OtherProject.command(platform: id, name: p.name), !Demo.on {
                Button(L("Copy deploy command", "Deploy-Befehl kopieren")) { Pasteboard.copy(c) }.controlSize(.small)
            }
            if let u = p.link, !Demo.on {
                Button(L("Open site", "Seite öffnen")) { SafeLink.open(u) }.controlSize(.small)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func load() async {
        reading = true; defer { reading = false }
        let asked = id
        do {
            let data = try await Tool.run(["list", "--platform", asked, "--json"], timeout: 180)
            let list = try decodeLossy(OtherProject.self, from: data, label: "list " + asked)
            guard asked == id else { return }
            rows = list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            failed = nil
        } catch {
            guard asked == id, !Task.isCancelled else { return }
            failed = LogTools.maskSecrets(error.localizedDescription)
        }
    }
}
