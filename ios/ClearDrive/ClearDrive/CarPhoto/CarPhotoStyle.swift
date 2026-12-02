//
//  CarPhotoStyle.swift
//  ClearDrive
//
//  Colors, buttons and wording for the car photo.
//

import SwiftUI
import UIKit

/// The only colors this feature uses, from the app's palette.
enum CarPhotoColors {
    static let page = Palette.page
    /// Behind the camera and the guide: the deeper surface.
    static let panel = Palette.surface
    static let panelInk = Palette.ink
    /// Supporting text on the page, at least 4.5 to 1.
    static let detail = Palette.subtext
    static let accent = Palette.link
    static let accentFill = Palette.fill
}

/// The second thing to do, under the main button: words alone, as everywhere in the app.
struct CarPhotoLinkStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body)
            .multilineTextAlignment(.center)
            .foregroundStyle(CarPhotoColors.accent)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: Measure.target)
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.55 : isEnabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(Motion.press, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in if pressed { Feedback.play(.press) } }
    }
}

/// The shutter: a ring, and the disc in it that gives under a finger.
struct ShutterStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        ZStack {
            Circle().strokeBorder(Palette.ink, lineWidth: 2.5).frame(width: 74, height: 74)
            Circle().fill(Palette.ink).frame(width: 60, height: 60).scaleEffect(configuration.isPressed ? 0.9 : 1)
        }
        .frame(width: 84, height: 84)
        .contentShape(.circle)
        .opacity(isEnabled ? 1 : 0.4)
        .animation(Motion.press, value: configuration.isPressed)
        .onChange(of: configuration.isPressed) { _, pressed in if pressed { Feedback.play(.press) } }
    }
}

extension CarCutoutError {
    /// What happened.
    var title: String {
        switch self {
        case .nothingFound: "Nothing stood out from the background"
        case .tooSmall: "Too far away"
        case .touchesEdge: "Part of it is out of the picture"
        case .tooTall: "Taller than it is wide"
        case .tooBlurry: "The picture is blurry"
        case .tooDark: "The picture is too dark"
        case .unreadable: "That picture could not be opened"
        case .cannotProcess: "The background could not be removed"
        }
    }

    /// What to do about it.
    var advice: String {
        switch self {
        case .nothingFound: "Stand so the car fills the corner marks, with some space between it and other cars."
        case .tooSmall: "Move closer until the car fills the corner marks, or choose a larger picture."
        case .touchesEdge: "Step back until you can see the whole car with a little space all around."
        case .tooTall: "From a front corner, a car is wider than it is tall. Move toward the side of the car, clear of poles and people."
        case .tooBlurry: "Hold the phone still with both hands, and wipe the lens if it is smudged."
        case .tooDark: "Move the car into daylight or under a bright light."
        case .unreadable: "Choose a different picture, or take a new one."
        case .cannotProcess: "Try again, or take the picture where the car is clear of things around it."
        }
    }
}
