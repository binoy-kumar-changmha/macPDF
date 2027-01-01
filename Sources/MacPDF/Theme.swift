import AppKit

/// Golden Gate design tokens for MacPDF.
/// Adaptive Light & Dark mode palette inspired by macOS's warm bay-fog & vermilion aesthetic.
enum GoldenGateTheme {
    // MARK: - Metrics

    static let toolbarHeight: CGFloat = 48
    static let capsuleHeight: CGFloat = 34
    static let capsuleCornerRadius: CGFloat = 17
    static let buttonCornerRadius: CGFloat = 12
    static let swatchFrameSize: CGFloat = 21.5
    static let swatchUnselectedDiameter: CGFloat = 15.0
    static let swatchSelectedOuterStroke: CGFloat = 1.75
    static let swatchSelectedGap: CGFloat = 2.0
    static let swatchCenterDotDiameter: CGFloat = 4.5

    // MARK: - Dynamic Appearance Helpers

    static func isDark(_ appearance: NSAppearance?) -> Bool {
        guard let appearance else {
            return NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
        return appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            isDark(appearance) ? dark : light
        }
    }

    // MARK: - Brand Accents

    /// Golden Gate International Orange / Vermilion (`#D94E2A` light / `#F0643C` dark).
    static let accent = dynamic(
        light: NSColor(srgbRed: 0.851, green: 0.306, blue: 0.165, alpha: 1.0),
        dark: NSColor(srgbRed: 0.941, green: 0.392, blue: 0.235, alpha: 1.0)
    )

    /// Sunlit Golden Amber highlight (`#E59A35` light / `#F4B452` dark).
    static let amber = dynamic(
        light: NSColor(srgbRed: 0.898, green: 0.604, blue: 0.208, alpha: 1.0),
        dark: NSColor(srgbRed: 0.957, green: 0.706, blue: 0.322, alpha: 1.0)
    )

    /// Soft wash for active tool pills & toggles.
    static let accentSoftFill = dynamic(
        light: NSColor(srgbRed: 0.851, green: 0.306, blue: 0.165, alpha: 0.14),
        dark: NSColor(srgbRed: 0.941, green: 0.392, blue: 0.235, alpha: 0.22)
    )

    /// Subtle accent hairline around active tool pills.
    static let accentSoftBorder = dynamic(
        light: NSColor(srgbRed: 0.851, green: 0.306, blue: 0.165, alpha: 0.32),
        dark: NSColor(srgbRed: 0.941, green: 0.392, blue: 0.235, alpha: 0.42)
    )

    /// Stronger hover wash for active buttons.
    static let accentHoverFill = dynamic(
        light: NSColor(srgbRed: 0.851, green: 0.306, blue: 0.165, alpha: 0.20),
        dark: NSColor(srgbRed: 0.941, green: 0.392, blue: 0.235, alpha: 0.28)
    )

    // MARK: - Frosted Glass & Surfaces

    /// Translucent bay-fog glaze laid over the toolbar's NSVisualEffectView.
    static let toolbarGlassTint = dynamic(
        light: NSColor(srgbRed: 0.968, green: 0.962, blue: 0.952, alpha: 0.52),
        dark: NSColor(srgbRed: 0.118, green: 0.112, blue: 0.110, alpha: 0.46)
    )

    /// Elevated floating pill capsule fill.
    static let capsuleFill = dynamic(
        light: NSColor(srgbRed: 1.0, green: 0.996, blue: 0.990, alpha: 0.68),
        dark: NSColor(srgbRed: 0.205, green: 0.196, blue: 0.192, alpha: 0.62)
    )

    /// Crisp hairline border around floating pill capsules.
    static let capsuleBorder = dynamic(
        light: NSColor(srgbRed: 0.18, green: 0.14, blue: 0.11, alpha: 0.10),
        dark: NSColor(srgbRed: 1.0, green: 0.96, blue: 0.92, alpha: 0.12)
    )

    /// Top inner highlight glint for tactile glass capsules.
    static let capsuleHighlight = dynamic(
        light: NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.72),
        dark: NSColor(srgbRed: 1.0, green: 0.97, blue: 0.93, alpha: 0.08)
    )

    /// Hover fill for inactive toolbar icon buttons.
    static let hoverFill = dynamic(
        light: NSColor(srgbRed: 0.18, green: 0.14, blue: 0.11, alpha: 0.07),
        dark: NSColor(srgbRed: 1.0, green: 0.96, blue: 0.92, alpha: 0.10)
    )

    /// Pressed fill for toolbar icon buttons.
    static let pressedFill = dynamic(
        light: NSColor(srgbRed: 0.18, green: 0.14, blue: 0.11, alpha: 0.12),
        dark: NSColor(srgbRed: 1.0, green: 0.96, blue: 0.92, alpha: 0.16)
    )

    /// Subtle structural hairline (toolbar bottom edge, split divider, capsule separators).
    static let hairline = dynamic(
        light: NSColor(srgbRed: 0.18, green: 0.13, blue: 0.10, alpha: 0.12),
        dark: NSColor(srgbRed: 1.0, green: 0.96, blue: 0.92, alpha: 0.11)
    )

    /// Warm neutral thumbnail sidebar backdrop.
    static let sidebarBackground = dynamic(
        light: NSColor(srgbRed: 0.955, green: 0.946, blue: 0.934, alpha: 1.0),
        dark: NSColor(srgbRed: 0.136, green: 0.129, blue: 0.127, alpha: 1.0)
    )

    /// Calm warm stone / twilight dusk canvas behind PDF pages.
    static let canvasBackground = dynamic(
        light: NSColor(srgbRed: 0.912, green: 0.902, blue: 0.886, alpha: 1.0),
        dark: NSColor(srgbRed: 0.095, green: 0.091, blue: 0.090, alpha: 1.0)
    )

    // MARK: - Typography & Status Colors

    static let labelPrimary = dynamic(
        light: NSColor(srgbRed: 0.15, green: 0.13, blue: 0.12, alpha: 0.92),
        dark: NSColor(srgbRed: 0.95, green: 0.93, blue: 0.91, alpha: 0.92)
    )

    static let labelSecondary = dynamic(
        light: NSColor(srgbRed: 0.36, green: 0.32, blue: 0.30, alpha: 0.85),
        dark: NSColor(srgbRed: 0.72, green: 0.68, blue: 0.65, alpha: 0.85)
    )

    static let labelTertiary = dynamic(
        light: NSColor(srgbRed: 0.50, green: 0.46, blue: 0.44, alpha: 0.75),
        dark: NSColor(srgbRed: 0.54, green: 0.51, blue: 0.49, alpha: 0.75)
    )

    static let sliderTrack = dynamic(
        light: NSColor(srgbRed: 0.18, green: 0.14, blue: 0.11, alpha: 0.15),
        dark: NSColor(srgbRed: 1.0, green: 0.96, blue: 0.92, alpha: 0.20)
    )

    static let savedDot = dynamic(
        light: NSColor(srgbRed: 0.24, green: 0.60, blue: 0.38, alpha: 0.85),
        dark: NSColor(srgbRed: 0.38, green: 0.78, blue: 0.52, alpha: 0.85)
    )

    // MARK: - Color Swatch Harmonization

    /// ITU-R BT.709 relative luminance in sRGB [0, 1].
    static func relativeLuminance(of color: NSColor) -> CGFloat {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        return 0.2126 * srgb.redComponent + 0.7152 * srgb.greenComponent + 0.0722 * srgb.blueComponent
    }

    /// Self-harmonized outer selection ring color (never system blue!).
    /// Uses the swatch's own hue so Blue stays Blue, Red stays Red, Yellow stays warm Gold,
    /// while White/very light colors use warm graphite and pure Black in Dark Mode lifts gently.
    static func swatchOuterRingColor(for color: NSColor, isDark: Bool) -> NSColor {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        let lum = relativeLuminance(of: srgb)

        // Pure White or near-white -> refined warm graphite ring so it pops against frosted glass.
        if lum > 0.90 && srgb.saturationComponent < 0.12 {
            return isDark
                ? NSColor(srgbRed: 0.88, green: 0.86, blue: 0.84, alpha: 0.92)
                : NSColor(srgbRed: 0.34, green: 0.31, blue: 0.29, alpha: 0.85)
        }

        // Bright saturated yellow/light colors -> slightly deepened version of their own hue
        // so the ring reads crisply against light frosted glass without looking muddy.
        if !isDark && lum > 0.70 {
            return NSColor(
                srgbRed: max(0, srgb.redComponent * 0.86),
                green: max(0, srgb.greenComponent * 0.78),
                blue: max(0, srgb.blueComponent * 0.55),
                alpha: 0.95
            )
        }

        // Very dark swatches (Black) on dark frosted glass -> lifted warm charcoal/silver ring.
        if isDark && lum < 0.08 {
            return NSColor(srgbRed: 0.72, green: 0.70, blue: 0.68, alpha: 0.88)
        }

        return srgb.withAlphaComponent(0.95)
    }

    /// High-contrast centered dot color inside the selected swatch.
    /// Deep warm charcoal on bright swatches (Yellow, White); crisp white on dark/medium swatches.
    static func swatchCenterDotColor(for color: NSColor) -> NSColor {
        let lum = relativeLuminance(of: color)
        if lum > 0.62 {
            return NSColor(srgbRed: 0.14, green: 0.12, blue: 0.11, alpha: 0.86)
        }
        return NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.96)
    }

    /// Subtle hairline border for light swatches (on light glass) or very dark swatches (on dark glass).
    static func swatchEdgeBorderColor(for color: NSColor, isDark: Bool) -> NSColor? {
        let lum = relativeLuminance(of: color)
        if !isDark && lum > 0.78 {
            return NSColor(srgbRed: 0.20, green: 0.16, blue: 0.12, alpha: 0.22)
        }
        if isDark && lum < 0.08 {
            return NSColor(srgbRed: 1.0, green: 0.97, blue: 0.94, alpha: 0.28)
        }
        return NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: isDark ? 0.22 : 0.09)
    }
}
