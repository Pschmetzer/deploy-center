// Banner grounds on light and dark (Tint.swift).
import Foundation

func suite_dark_tint() {
    expect("tint: light keeps the base", Tint.opacity(0.08, dark: false, highContrast: false), 0.08)
    expect("tint: dark is stronger", Tint.opacity(0.08, dark: true, highContrast: false) > 0.13, true)
    expect("tint: increased contrast on light, as before", abs(Tint.opacity(0.08, dark: false, highContrast: true) - 0.2) < 0.0001, true)
    expect("tint: never above 1", Tint.opacity(0.9, dark: true, highContrast: true), 1.0)
}
