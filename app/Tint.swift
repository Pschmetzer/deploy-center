// Deploy Center — how strong a tinted ground is, so banners read the same on light and dark.
// Plain numbers, so the tests can check them without a window.

import Foundation

enum Tint {
    /// A colour at low opacity nearly disappears on a dark window: it gets more there, and much more
    /// with "Increase contrast". `base` is the value that looks right on light.
    static func opacity(_ base: Double, dark: Bool, highContrast: Bool) -> Double {
        min(1, base * (dark ? 1.75 : 1) * (highContrast ? 2.5 : 1))
    }
}
