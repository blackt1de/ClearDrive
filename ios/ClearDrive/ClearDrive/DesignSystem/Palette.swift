import SwiftUI

/// Semantic colors, read from the asset catalog. Graphite with racing green: one dark look in
/// both system appearances. Green is for the main button, links, the OK zone and lit ticks.
/// Everything else is ink on graphite.
enum Palette {
    static let accent = Color("AccentColor")

    static let page = Color("Page")
    /// The studio wall behind the car. It fades to the page under the tires.
    static let wall = Color("Wall")
    /// A soft neutral light on the wall behind the car, so dark paint keeps its outline.
    static let studioLight = Color("StudioLight")
    /// Deeper than the page: sheets and bars.
    static let surface = Color("Surface")
    static let ink = Color("Ink")
    /// Supporting text, at least 4.5 to 1 on the page and the wall.
    static let subtext = Color("Subtext")
    static let rule = Color("Rule")
    /// Scale marks that are not lit.
    static let tick = Color("Tick")

    /// The main button, and the edge that sets it off from the page.
    static let fill = Color("Fill")
    static let fillEdge = Color("FillEdge")
    static let onFill = Color("Mark")
    /// Links.
    static let link = accent
    /// Manufacturers' marks.
    static let mark = Color("Mark")
    /// Under the car.
    static let shadow = Color("Shadow")

    static let zoneOK = Color("ZoneOK")
    static let zoneCaution = Color("ZoneCaution")
    static let zoneStop = Color("ZoneStop")

    static func zone(_ rating: SafetyRating) -> Color {
        switch rating {
        case .safe: zoneOK
        case .caution: zoneCaution
        case .critical: zoneStop
        case .insufficientData: tick
        }
    }
}

extension View {
    /// The app has one look, graphite, whatever the system's appearance. Every root and every
    /// presentation (sheets do not always inherit) says so, so the status bar, keyboard and the
    /// system's own controls are light on dark, and text with no color of its own is ink.
    func graphite() -> some View {
        preferredColorScheme(.dark)
            .environment(\.colorScheme, .dark)
            .foregroundStyle(Palette.ink)
    }
}
