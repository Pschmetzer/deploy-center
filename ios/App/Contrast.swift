// Deploy Center for iPhone — Text colors that keep 4.5:1 on white (WCAG AA); Foundation only, so ios/test.sh holds the claim.

import Foundation

enum Contrast {
    struct RGB: Equatable { let r: Double, g: Double, b: Double }
    /// Light-mode text colors. The system red, green and blue reach only about 3.6, 2.2 and 4.0 against white;
    /// in dark mode the system colors are used (they pass on black and on a grouped cell, see `darkCell`).
    static let warning = RGB(r: 0.62, g: 0.30, b: 0)
    static let error = RGB(r: 0.75, g: 0.10, b: 0.10)
    static let success = RGB(r: 0, g: 0.45, b: 0.15)
    static let active = RGB(r: 0, g: 0.35, b: 0.85)
    /// With "Increase Contrast" on: darker still, 7:1 on white (WCAG AAA) (IDEEN-74 ui 1212). In dark mode the system
    /// colors brighten by themselves.
    static let highWarning = RGB(r: 0.45, g: 0.21, b: 0)
    static let highError = RGB(r: 0.56, g: 0.05, b: 0.05)
    static let highSuccess = RGB(r: 0, g: 0.32, b: 0.1)
    static let highActive = RGB(r: 0, g: 0.24, b: 0.62)

    private static func linear(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    static func luminance(_ c: RGB) -> Double { 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b) }
    /// The WCAG contrast ratio, 1 to 21.
    static func ratio(_ a: RGB, _ b: RGB) -> Double {
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
    static let white = RGB(r: 1, g: 1, b: 1)
    /// Dark mode: the system colors the app uses there (`Color.warningText` and the others), and the background of a
    /// grouped cell (#1C1C1E), the lightest one they sit on. ios/test.sh checks 4.5:1 for these too.
    static let darkWarning = RGB(r: 1, g: 159 / 255, b: 10 / 255)
    static let darkError = RGB(r: 1, g: 69 / 255, b: 58 / 255)
    static let darkSuccess = RGB(r: 48 / 255, g: 209 / 255, b: 88 / 255)
    static let darkActive = RGB(r: 10 / 255, g: 132 / 255, b: 1)
    static let darkCell = RGB(r: 28 / 255, g: 28 / 255, b: 30 / 255)
    /// The light grouped background (systemGroupedBackground), where the health card's grade sits.
    static let groupedLight = RGB(r: 242 / 255, g: 242 / 255, b: 247 / 255)
    /// The eight avatar colours behind a white letter (`Avatar.colorIndex`); each keeps 4.5:1 with white.
    static let avatars: [RGB] = [
        RGB(r: 0.25, g: 0.28, b: 0.62), RGB(r: 0.0, g: 0.42, b: 0.45), RGB(r: 0.45, g: 0.30, b: 0.18),
        RGB(r: 0.45, g: 0.25, b: 0.60), RGB(r: 0.70, g: 0.15, b: 0.40), RGB(r: 0.0, g: 0.38, b: 0.60),
        RGB(r: 0.12, g: 0.45, b: 0.25), RGB(r: 0.62, g: 0.30, b: 0.0)]
}
