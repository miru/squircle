import SquircleSettings
import Testing

@Suite struct ThemeTests {
    @Test func coloursAreReadFromHex() {
        let colour = RGB(hex: 0xFF8000)
        #expect(colour.red == 1)
        #expect(abs(colour.green - 128.0 / 255.0) < 1e-12)
        #expect(colour.blue == 0)
    }

    @Test func contrastFollowsTheUsualFormula() {
        let black = RGB(hex: 0x000000)
        let white = RGB(hex: 0xFFFFFF)
        #expect(abs(black.contrast(with: white) - 21) < 1e-9)
        #expect(abs(white.contrast(with: black) - 21) < 1e-9)
        #expect(abs(white.contrast(with: white) - 1) < 1e-9)
        // A known pair: #767676 on white is the usual lower bound, 4.54.
        #expect(abs(RGB(hex: 0x767676).contrast(with: white) - 4.54) < 0.01)
    }

    @Test func theSystemThemeLeavesColoursToTheSystem() {
        #expect(ThemeID.system.palette(dark: false) == nil)
        #expect(ThemeID.system.palette(dark: true) == nil)
    }

    @Test func everyOtherThemeHasALightAndADarkSide() throws {
        for theme in ThemeID.allCases where theme != .system {
            let light = try #require(theme.palette(dark: false), "\(theme)")
            let dark = try #require(theme.palette(dark: true), "\(theme)")
            #expect(light.background.relativeLuminance > 0.5, "\(theme)")
            #expect(dark.background.relativeLuminance < 0.1, "\(theme)")
        }
    }

    /// Text has to be readable: at least 4.5 to 1 against the background
    /// (WCAG 2 AA for body text), and 7 to 1 for what is read most.
    @Test func everyThemeIsReadable() throws {
        for theme in ThemeID.allCases where theme != .system {
            for dark in [false, true] {
                let palette = try #require(theme.palette(dark: dark))
                let name = "\(theme) \(dark ? "dark" : "light")"
                #expect(palette.text.contrast(with: palette.background) >= 7, "\(name) text")
                #expect(
                    palette.secondaryText.contrast(with: palette.background) >= 4.5,
                    "\(name) secondary"
                )
                #expect(palette.error.contrast(with: palette.background) >= 4.5, "\(name) error")
                #expect(palette.accent.contrast(with: palette.background) >= 4.5, "\(name) accent")
            }
        }
    }

    @Test func everyThemeHasAName() {
        for language in Language.allCases {
            let strings = Strings(language: language)
            for theme in ThemeID.allCases {
                #expect(!strings.name(of: theme).isEmpty)
            }
        }
    }
}
