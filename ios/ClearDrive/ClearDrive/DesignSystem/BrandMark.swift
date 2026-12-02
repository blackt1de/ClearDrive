//
//  BrandMark.swift
//  ClearDrive
//
//  A manufacturer's mark beside its car's name, in white. The marks are single-color
//  drawings from Simple Icons. A make with no mark shows its name only. ClearDrive is not
//  affiliated with any of them; Settings > About says so.
//

import SwiftUI

enum Brand {
    /// Turns every mark off.
    static let isEnabled = true

    /// Scale and side that make each mark look the same size next to 24 point text. The
    /// drawings all fill a square, so wide thin ones start small and solid round ones large.
    /// Width and height are the drawing's share of its square.
    struct Tuning { let scale: CGFloat, width: CGFloat, height: CGFloat }

    static let tuning: [String: Tuning] = [
        "acura": .init(scale: 0.78, width: 0.98, height: 1), "astonmartin": .init(scale: 1.15, width: 1, height: 0.23),
        "audi": .init(scale: 1.10, width: 1, height: 0.35), "bentley": .init(scale: 1.15, width: 1, height: 0.33),
        "bmw": .init(scale: 0.78, width: 1, height: 1), "cadillac": .init(scale: 1.05, width: 1, height: 0.39),
        "chevrolet": .init(scale: 1.08, width: 1, height: 0.33), "chrysler": .init(scale: 1.15, width: 1, height: 0.16),
        "ferrari": .init(scale: 0.91, width: 0.72, height: 1), "fiat": .init(scale: 0.74, width: 1, height: 1),
        "ford": .init(scale: 1.08, width: 1, height: 0.38), "honda": .init(scale: 0.84, width: 1, height: 0.81),
        "hyundai": .init(scale: 1.0, width: 1, height: 0.51), "infiniti": .init(scale: 1.05, width: 1, height: 0.46),
        "jeep": .init(scale: 1.0, width: 1, height: 0.40), "kia": .init(scale: 1.1, width: 1, height: 0.23),
        "lamborghini": .init(scale: 0.87, width: 0.86, height: 1), "lucid": .init(scale: 0.80, width: 0.69, height: 1),
        "maserati": .init(scale: 0.92, width: 0.70, height: 1), "mazda": .init(scale: 0.86, width: 1, height: 0.81),
        "mini": .init(scale: 1.15, width: 1, height: 0.44), "mitsubishi": .init(scale: 0.83, width: 1, height: 0.86),
        "nissan": .init(scale: 0.95, width: 1, height: 0.84), "peugeot": .init(scale: 0.89, width: 0.91, height: 1),
        "polestar": .init(scale: 0.88, width: 0.98, height: 1), "porsche": .init(scale: 0.87, width: 0.78, height: 1),
        "ram": .init(scale: 0.82, width: 0.95, height: 1), "rollsroyce": .init(scale: 0.84, width: 0.76, height: 1),
        "saturn": .init(scale: 1.05, width: 1, height: 0.57), "smart": .init(scale: 0.75, width: 1, height: 0.93),
        "subaru": .init(scale: 1.0, width: 1, height: 0.58), "suzuki": .init(scale: 0.74, width: 0.99, height: 1),
        "tesla": .init(scale: 0.80, width: 1, height: 0.99), "toyota": .init(scale: 0.92, width: 1, height: 0.68),
        "volkswagen": .init(scale: 0.78, width: 1, height: 1), "volvo": .init(scale: 0.82, width: 1, height: 1)
    ]

    /// Other names a make goes by.
    private static let aliases = ["chevy": "chevrolet", "vw": "volkswagen", "rolls": "rollsroyce", "minicooper": "mini",
                                  "ramtrucks": "ram", "hyundaimotor": "hyundai", "teslamotors": "tesla", "lucidmotors": "lucid"]

    /// The mark for a make, or nil when there is none. The whole name has to match.
    static func mark(for make: String) -> String? {
        guard isEnabled else { return nil }
        let key = make.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US"))
            .filter(\.isLetter).lowercased()
        let name = aliases[key] ?? key
        return tuning[name] == nil ? nil : name
    }
}

/// A mark at one apparent size. Nothing when the make has none.
struct BrandMark: View {
    let make: String
    /// The size beside which every mark looks the same.
    var size: CGFloat = 40

    var body: some View {
        if let name = Brand.mark(for: make), let tuning = Brand.tuning[name] {
            let side = size * tuning.scale
            Image("Brands/\(name)")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: side, height: side)
                // Only as tall and wide as the drawing, so text lines up with it.
                .frame(width: side * tuning.width, height: side * tuning.height)
                .foregroundStyle(Palette.mark)
                .accessibilityHidden(true)
        }
    }
}
