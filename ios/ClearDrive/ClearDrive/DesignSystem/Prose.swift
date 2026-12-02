//
//  Prose.swift
//  ClearDrive
//
//  Text on the results screen: SF Pro at its normal width. Every face follows Dynamic Type.
//  At accessibility sizes a face stops growing where its longest word would no longer fit
//  the line, so words are never broken in the middle.
//

import SwiftUI

enum Face: CaseIterable {
    /// Large: the verdict and a price.
    case verdict
    /// The car and a page's title.
    case name
    /// Text.
    case body, strong
    /// Small: supporting text.
    case label, labelStrong

    private var base: CGFloat {
        switch self {
        case .verdict: 32
        case .name: 24
        case .body, .strong: 17
        case .label, .labelStrong: 15
        }
    }

    private var style: UIFont.TextStyle {
        switch self {
        case .verdict, .name: .largeTitle
        case .body, .strong: .body
        case .label, .labelStrong: .subheadline
        }
    }

    private var weight: UIFont.Weight {
        switch self {
        case .verdict, .name, .strong, .labelStrong: .semibold
        case .body, .label: .regular
        }
    }

    var lineSpacing: CGFloat {
        switch self {
        case .body: 2
        case .label: 2
        default: 0
        }
    }

    /// Large type is set a little tighter.
    func tracking(size: CGFloat) -> CGFloat {
        switch self {
        case .verdict: -0.019 * size
        case .name: -0.0125 * size
        default: 0
        }
    }

    func uiFont(size: CGFloat) -> UIFont { .systemFont(ofSize: size, weight: weight) }

    func scaledSize(_ typeSize: DynamicTypeSize) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        return UIFontMetrics(forTextStyle: style).scaledValue(for: base, compatibleWith: traits)
    }

    /// The scaled size, held back only where the longest word would not fit `lineWidth`.
    func size(for text: String, lineWidth: CGFloat, typeSize: DynamicTypeSize) -> CGFloat {
        let scaled = scaledSize(typeSize)
        guard typeSize.isAccessibilitySize, lineWidth > 0 else { return scaled }
        let font = uiFont(size: 100)
        let longest = text.split(whereSeparator: \.isWhitespace)
            .map { (String($0) as NSString).size(withAttributes: [.font: font]).width }
            .max() ?? 0
        guard longest > 0 else { return scaled }
        return max(min(scaled, lineWidth * 0.97 / longest * 100), min(base, scaled) * 0.8)
    }

    func font(size: CGFloat) -> Font { Font(uiFont(size: size)) }
}

extension EnvironmentValues {
    /// Width a line of text has in this part of the screen.
    @Entry var readingWidth: CGFloat = 0
}

struct Prose: View {
    let text: String
    let face: Face
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.readingWidth) private var readingWidth

    init(_ text: String, _ face: Face = .body) {
        self.text = text
        self.face = face
    }

    var body: some View {
        let size = face.size(for: text, lineWidth: readingWidth, typeSize: typeSize)
        Text(text)
            .font(face.font(size: size))
            .tracking(face.tracking(size: size))
            .lineSpacing(face.lineSpacing)
            .fixedSize(horizontal: false, vertical: true)
    }
}
