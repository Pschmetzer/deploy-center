// Deploy Center — Small controls used in several views.

import SwiftUI
import AppKit

extension View {
    /// A small icon button still gets a target of about 24 pt (the glyph stays small).
    func hitArea() -> some View { self.frame(minWidth: 24, minHeight: 24).contentShape(Rectangle()) }
}

/// The language the app shows, as a Locale: dates and times follow it, not only the Mac's region.
/// The Mac's region stays when it speaks that language (Swiss and Austrian number formats); else Germany or the US.
var uiLocale: Locale { appLocale(german: isGerman, system: .current) }
/// The app's language with the Mac's own 12 or 24 hour clock.
func appLocale(german: Bool, system: Locale) -> Locale {
    let region = system.region?.identifier ?? ""
    let id = german ? (["AT", "CH", "LI", "LU"].contains(region) ? "de_\(region)" : "de_DE")
        : (["GB", "AU", "CA", "IE", "NZ", "IN", "ZA"].contains(region) ? "en_\(region)" : "en_US")
    // Only where the two differ: an override also drops the leading zero of "02:00" in German.
    let plain = Locale(identifier: id)
    guard plain.hourCycle != system.hourCycle else { return plain }
    var c = Locale.Components(identifier: id); c.hourCycle = system.hourCycle
    return Locale(components: c)
}
/// "9:12 AM" / "09:12", in the app's language.
/// Money as the app's language writes it, not the Mac's region.
func uiMoney(_ v: Double, code: String = CostMoney.base, digits: Int? = nil) -> String {
    let style = FloatingPointFormatStyle<Double>.Currency(code: code).locale(uiLocale)
    return v.formatted(digits.map { style.precision(.fractionLength($0)) } ?? style)
}

/// "2026-11-01" and back: a day as the billing data, the ledger and the guard name it (UTC).
enum UTCDay {
    /// Made once (a DateFormatter is costly to make).
    static let formatter: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "UTC"); return f
    }()
}

func uiTime(_ d: Date) -> String { d.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(uiLocale)) }
/// A date (and optionally a time) in the app's language.
func uiDate(_ d: Date, date: Date.FormatStyle.DateStyle = .abbreviated, time: Date.FormatStyle.TimeStyle = .omitted) -> String {
    d.formatted(Date.FormatStyle(date: date, time: time).locale(uiLocale))
}
/// The time today, date and time on another day: a list that keeps entries for days must say which day.
func uiTimeOrDay(_ d: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
    calendar.isDate(d, inSameDayAs: now) ? uiTime(d) : uiDate(d, date: .abbreviated, time: .shortened)
}
/// "5:00 AM" / "05:00" for a whole hour.
func uiHour(_ h: Int) -> String {
    let d = Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: Date()) ?? Date()
    return uiTime(d)
}

/// A number with the decimal mark of the app's language ("12,5" in German), not the C locale's point.
func decimal(_ v: Double, _ digits: Int = 1) -> String {
    v.formatted(.number.precision(.fractionLength(digits)).locale(Locale(identifier: isGerman ? "de_DE" : "en_US")))
}

/// Links that came out of the script's JSON or a model open only as web pages: no file:, no custom schemes.
enum SafeLink {
    nonisolated static func ok(_ u: URL) -> Bool {
        guard let host = u.host?.lowercased(), !host.isEmpty else { return false }
        switch u.scheme?.lowercased() {
        case "https": return true
        // Every platform and GitHub link is https; plain http only for a project on this Mac.
        case "http": return host == "localhost" || host == "127.0.0.1" || host == "[::1]" || host == "::1" || host.hasSuffix(".localhost")
        default: return false
        }
    }
    @MainActor static func open(_ u: URL) {
        if ok(u) { NSWorkspace.shared.open(u) }
        else { NSSound.beep(); AccessibilityNotification.Announcement(L("This link was not opened: it is not a web page.", "Dieser Link wurde nicht geöffnet: keine Webseite.")).post() }
    }
}

/// The main window: the one that is open comes to the front, only without one a new one is made.
/// A `WindowGroup` would otherwise add a window on every `openWindow`.
@MainActor enum MainWindowFront {
    static var existing: NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true && $0.canBecomeMain } }
    static func bringUp(_ open: OpenWindowAction) {
        NSApp.activate(ignoringOtherApps: true)
        if let w = existing { w.deminiaturize(nil); w.makeKeyAndOrderFront(nil) } else { open(id: "main") }
    }
}

/// Opens Settings when the store asks (Store.openSettings), for code that is not a view; also from
/// the menu bar, where no main window may be open.
/// The main window too, when a notification was clicked (Store.windowRequest).
struct OpensSettingsOnRequest: ViewModifier {
    @ObservedObject var store: Store
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    func body(content: Content) -> some View {
        content
            .onChange(of: store.settingsRequest) { _, tab in
                guard tab != nil else { return }
                store.settingsRequest = nil
                NSApp.activate(ignoringOtherApps: true); openSettings()
            }
            .onChange(of: store.windowRequest) { MainWindowFront.bringUp(openWindow) }
            // The global "next waiting session" key: the sessions window comes forward.
            .onReceive(NotificationCenter.default.publisher(for: SessionControlStore.openWindowRequest)) { _ in openWindow(id: "control") }
    }
}

/// Puts text on the clipboard and says so for a moment ("Copied ✓"), so a click is not a guess.
struct CopyButton: View {
    let title: String
    var systemImage: String? = nil
    let text: () -> String
    @State private var copied = false
    @State private var reset: Task<Void, Never>?

    var body: some View {
        Button {
            Pasteboard.copy(text())
            copied = true
            // VoiceOver hears it too, not only the changed label.
            AccessibilityNotification.Announcement(L("Copied", "Kopiert")).post()
            reset?.cancel()   // a second click starts the 1.5 s again, the first timer must not cut it short
            reset = Task { try? await Task.sleep(nanoseconds: 1_500_000_000); if !Task.isCancelled { copied = false } }
        } label: {
            if let systemImage {
                Image(systemName: copied ? "checkmark" : systemImage)
            } else {
                Text(copied ? L("Copied ✓", "Kopiert ✓") : title)
            }
        }
        .help(title)
        .accessibilityLabel(copied ? L("Copied", "Kopiert") : title)
    }
}

/// "1 project", "3 projects": the number with the word that fits it. In both languages:
/// `L(plural(n, "project", "projects"), plural(n, "Projekt", "Projekte"))`.
func plural(_ n: Int, _ one: String, _ other: String) -> String { uiInt(n) + " " + (n == 1 ? one : other) }

/// A whole number with the thousands mark of the app's language ("1.234" in German, "1,234" in English).
func uiInt(_ n: Int) -> String { abs(n) < 1000 ? "\(n)" : n.formatted(.number.locale(uiLocale)) }

/// A number with `digits` decimals in the app's language ("2,5" in German, "2.5" in English), thousands marked.
func uiNumber(_ v: Double, digits: ClosedRange<Int>) -> String {
    v.formatted(.number.precision(.fractionLength(digits)).locale(uiLocale))
}

/// "5 minutes ago" / "vor 5 Minuten": a relative time in the app's language, not the Mac's.
func uiRelative(_ d: Date) -> String { d.formatted(.relative(presentation: .named).locale(uiLocale)) }

/// An error under a setting: a symbol as well as the colour, so it does not rely on red alone.
struct ErrorText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Label(text, systemImage: "xmark.octagon.fill")
            .font(.caption).foregroundStyle(Color.dangerText).textSelection(.enabled)
            .accessibilityLabel(L("Error: \(text)", "Fehler: \(text)"))
            // Also when another error takes this one's place: the view stays, only its text changes.
            .onChange(of: text, initial: true) { _, t in AccessibilityNotification.Announcement(L("Error: \(t)", "Fehler: \(t)")).post() }
    }
}

/// A platform's name as the window's tabs say it ("Cloudflare Pages", not "Cloudflare"), from a
/// script code like "render"; "all" and unknown codes are spelled out.
func providerLabel(_ id: String) -> String {
    let l = id.lowercased()
    if l == "all" { return L("All", "Alle") }
    return ProviderInfo.label(for: l)   // the names the script told, then the known ones
}

/// A code from the script the app does not know yet (a newer script): readable, not raw, and noted
/// in the log once, so it can be added.
func unknownCode(_ code: String, _ kind: String) -> String {
    UnknownCodes.note(kind, code)
    return L("Unknown \(kind): \(code)", "Unbekannt (\(kind)): \(code)")
}
private enum UnknownCodes {
    nonisolated(unsafe) static var seen = Set<String>()
    static func note(_ kind: String, _ code: String) {
        guard seen.insert(kind + ":" + code).inserted else { return }
        Log.write("unknown \(kind) code from the script: \(code)")
    }
}

/// Hands the NSWindow a SwiftUI view sits in to `configure`, once it is in one (sheets, Settings).
struct WindowAccessor: NSViewRepresentable {
    let configure: (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView { Probe(configure) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Probe: NSView {
        let configure: (NSWindow) -> Void
        init(_ configure: @escaping (NSWindow) -> Void) { self.configure = configure; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { configure(window) }
        }
    }
}

extension NSColor {
    /// `Color.dangerText` for AppKit text (the build log): ≥ 4.5:1 in light mode, the system red in dark mode.
    static let dangerText = NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil
            ? .systemRed : NSColor(red: 0.78, green: 0.10, blue: 0.10, alpha: 1)
    }
}

/// `withAnimation`, except when the person turned on "Reduce motion" in the system settings: then the change happens at once.
func withCalmAnimation<T>(_ animation: Animation? = .default, _ body: () throws -> T) rethrows -> T {
    try withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : animation, body)
}

/// Looks at a config file's modification time, so a setting edited by the CLI or an editor while Settings is open shows up.
enum FileStamp {
    static func of(_ url: URL) -> Date? { (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date }

    /// Calls `changed` whenever the file's time differs from the last look (a new, changed or removed file); ends with the task.
    /// One `stat` every few seconds: cheap, and no file observer to keep alive.
    @MainActor static func watch(_ url: URL, every seconds: UInt64 = 3, _ changed: @MainActor () -> Void) async {
        var last = of(url)
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            if Task.isCancelled { return }
            let now = of(url)
            if now != last { last = now; changed() }
        }
    }
}
