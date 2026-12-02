//
//  OnboardingStage.swift
//  ClearDrive
//
//  The top of the first-run screens. One scale runs through all of them: a verdict to try, the
//  instrument in the dash, the search for the adapter, and the scale waiting for a first scan.
//  It follows the finger between screens and rests when the finger does.
//

import Observation
import SwiftUI

/// Where the screens are, and what the scale is doing. Only the stage redraws with it.
@Observable
final class OnboardingPlace {
    /// 0 on the first screen, 3 on the last, between them while a finger moves.
    var progress = 0.0

    // The scale on the first screen.
    var drawn = 0.0
    var needle = ScaleMeasure.rest
    var lit = 0.0
    // On the Bluetooth screen.
    var band = 0.0
    var bandShown = 0.0
    var filled = 0.0
    nonisolated deinit {}

    func look(_ page: OnboardingModel.Page, example: SafetyRating) -> ThreadLook {
        switch page {
        case .welcome:
            var look = ThreadLook.verdict(example)
            look.drawn = drawn
            look.needle = needle
            for zone in VerdictScale.zones where zone == example {
                look.light(zone)
                look.ok *= lit
                look.caution *= lit
                look.stop *= lit
            }
            return look
        case .port:
            var look = ThreadLook.blank
            look.needleShown = 1
            look.needle = ThreadMeasure.angle(at: 0.06)
            return look
        case .bluetooth:
            var look = ThreadLook.blank
            look.band = band
            look.bandShown = bandShown
            look.filled = filled
            return look
        case .ready:
            return .resting
        }
    }
}

struct OnboardingStage: View {
    let model: OnboardingModel
    let place: OnboardingPlace
    let unit: CGFloat
    /// With large text the words are on the page instead.
    let showsWords: Bool
    let reduceMotion: Bool

    var body: some View {
        let progress = reduceMotion ? Double(model.page.rawValue) : place.progress
        let at = min(max(progress, 0), 3)
        let from = OnboardingModel.Page(rawValue: Int(at)) ?? .welcome
        let to = from.next ?? from
        let look = ThreadLook.between(place.look(from, example: model.example), place.look(to, example: model.example), at - Double(from.rawValue))
        // How much of the port's picture is there: all of it on its own screen.
        let port = max(0, 1 - abs(at - 1))
        let into = Motion.smooth(CGFloat(port))
        ZStack {
            if port > 0 {
                PortDiagram(drawn: port, unit: unit)
                    .opacity(min(1, port * 1.6))
                    .accessibilityHidden(true, isEnabled: model.page != .port)
            }
            ThreadScale(look: look, unit: unit, weight: Motion.mix(1, 3, into))
                .scaleEffect(Motion.mix(1, PortMeasure.dial.scale, into),
                             anchor: UnitPoint(x: 0.5, y: ScaleMeasure.center.y / ScaleMeasure.height))
                .offset(y: (PortMeasure.dial.hub.y - ScaleMeasure.center.y) * unit * into)
            if showsWords { words(at) }
        }
        .frame(width: ScaleMeasure.width * unit, height: ScaleMeasure.height * unit)
        .id(reduceMotion ? model.page : .welcome)
        .transition(.opacity)
        .overlay { if model.page == .welcome { handle } }
    }

    // MARK: Inside the scale

    private func words(_ at: Double) -> some View {
        func shown(_ page: OnboardingModel.Page) -> Double { max(0, 1 - 2.4 * abs(at - Double(page.rawValue))) }
        return ZStack {
            // Each is made only while some of it is drawn.
            if shown(.welcome) * place.drawn > 0 { inside("Example", model.example.title, "Drag the needle").opacity(shown(.welcome) * place.drawn) }
            if shown(.bluetooth) > 0 { inside("Bluetooth", model.bluetoothLine, nil).opacity(shown(.bluetooth)) }
            if shown(.ready) > 0 { inside("Your car", "No scan yet", nil).opacity(shown(.ready)) }
        }
        .position(x: ScaleMeasure.center.x * unit, y: 188 * unit)
        .accessibilityHidden(true)
    }

    private func inside(_ label: String, _ title: String, _ note: String?) -> some View {
        VStack(spacing: 3) {
            Prose(label, .label).foregroundStyle(Palette.subtext)
            Prose(title, .name)
                .foregroundStyle(Palette.ink)
                .id(title)
                // The old word is gone before the new one shows, so two are never on one line.
                .transition(.asymmetric(insertion: .opacity, removal: .identity))
            if let note { Prose(note, .label).foregroundStyle(Palette.link) }
        }
        .multilineTextAlignment(.center)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .environment(\.readingWidth, 260 * unit)
        .frame(width: 260 * unit)
    }

    // MARK: Trying the needle

    private var handle: some View {
        Color.clear
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        guard let angle = ThreadMeasure.angle(of: value.location, unit: unit) else { return }
                        point(angle)
                    }
                    .onEnded { _ in rest() }
            )
            .accessibilityElement()
            .accessibilityIdentifier("onboard.needle")
            .accessibilityLabel("Example verdict")
            .accessibilityValue(model.example.title)
            .accessibilityHint("Shows the other verdicts a scan can end with")
            .accessibilityAdjustableAction { direction in
                let zones = VerdictScale.zones
                guard let index = zones.firstIndex(of: model.example) else { return }
                let next = direction == .increment ? index + 1 : index - 1
                guard zones.indices.contains(next) else { return }
                show(zones[next])
                rest()
            }
    }

    private func point(_ angle: Double) {
        let before = place.needle
        if reduceMotion { place.needle = angle } else { withAnimation(Motion.press) { place.needle = angle } }
        if Int(before / 7.5) != Int(angle / 7.5) { Feedback.play(.detent) }
        let zone = ThreadMeasure.zone(at: angle)
        if zone != model.example { show(zone) }
    }

    private func show(_ zone: SafetyRating) {
        withAnimation(Motion.fade) { model.example = zone }
        Feedback.play(.needle(zone))
    }

    /// Let go, the needle goes to the middle of its zone.
    private func rest() {
        guard let angle = VerdictScale.needleAngle(for: model.example) else { return }
        withAnimation(reduceMotion ? nil : Motion.threadNeedle) { place.needle = angle }
    }
}

/// The steps as a short strip of the scale's track, its lit part following the finger.
struct StepTicks: View {
    let model: OnboardingModel
    let place: OnboardingPlace
    let reduceMotion: Bool

    private let step: CGFloat = 26

    var body: some View {
        let at = reduceMotion ? Double(model.page.rawValue) : min(max(place.progress, 0), 3)
        ZStack(alignment: .leading) {
            Capsule().fill(Palette.track).frame(width: step * 4, height: 5)
            Capsule().fill(Palette.zoneOK).frame(width: step, height: 5).offset(x: step * CGFloat(at))
        }
        .frame(width: step * 4, height: 12)
        .accessibilityElement()
        .accessibilityLabel("Step \(model.page.rawValue + 1) of \(OnboardingModel.Page.allCases.count)")
    }
}
