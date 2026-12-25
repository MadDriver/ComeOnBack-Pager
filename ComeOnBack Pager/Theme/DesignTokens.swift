//
//  DesignTokens.swift
//  ComeOnBack Pager
//
//  The shared "ops console" design language: one spacing scale, one radius scale, the
//  semantic colors, and the single section-header style. Everything visual in the app
//  resolves back to these — no ad-hoc opacities, corner radii, or hand-picked colors.
//  The accent ("scope cyan") lives in Assets → AccentColor and is read via
//  `Color.accentColor`.
//

import SwiftUI

/// Spacing scale — the only gaps/paddings used across the app.
enum Spacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
}

/// Corner-radius scale: `chip` for tiles/chips, `card` for cards/large buttons.
enum Radius {
    static let chip: CGFloat = 8
    static let card: CGFloat = 12
}

extension Color {
    /// Neutral, unselected tile/chip fill.
    static let tileFill = Color.primary.opacity(0.08)
    /// Acknowledged, sent.
    static let ackGreen = Color(light: 0x166534, dark: 0x86EFAC)
    /// Waiting for someone: not acknowledged, nobody assigned, not on the board yet, an old board.
    static let pendingOrange = Color(light: 0x8F5A00, dark: 0xF0B94D)
    /// Text on a `pendingOrange` fill.
    static let onPending = Color(light: 0xFFFFFF, dark: 0x1F1700)
    /// Smaller text beside the main text: names, captions, section labels. The system's
    /// secondary colour is too faint on a light board.
    static let quiet = Color(light: 0x4A4A4F, dark: 0xB4B4BA)
    /// A field error, and deleting something in settings. Red means nothing else here: on the
    /// board it is kept for a late page.
    static let danger = Color(light: 0xB91C1C, dark: 0xFCA5A5)
    /// Opacity of a semantic color used as a background (role chips, banners).
    static let roleTint = 0.18
    /// Text/icons that sit on the accent fill. White in light mode, dark ink in dark mode
    /// (bright accents in dark mode take dark text) — keeps selected chips legible in both
    /// schemes. System `.borderedProminent` buttons manage their own tint and don't use this.
    static let onAccent = Color("AccentContent")

    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1
        )
    }
}

/// The one section-label style: uppercase, secondary, lightly tracked.
struct SectionHeader: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title.uppercased())
            .font(.subheadline.weight(.semibold))
            .tracking(0.8)
            .foregroundStyle(Color.quiet)
    }
}
