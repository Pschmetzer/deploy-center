// The pseudo-locale of L() (app/Tool.swift): accents, brackets, about 40 % longer, format specifiers left alone.
import Foundation

func suite_pseudo_locale() {
    expect("pseudo: accents, brackets and dots", pseudoLocalized("Deploy now"), "[Déplóý ñów ····]")
    expect("pseudo: longer by about 40 %", pseudoLocalized("1234567890").count, "1234567890".count + 7)
    expect("pseudo: a format specifier stays", pseudoLocalized("Open %@ now").contains("%@"), true)
    expect("pseudo: a short text gets at least two dots", pseudoLocalized("OK"), "[ÓK ··]")
    expect("pseudo: off by default", isPseudoLocale, false)
}
