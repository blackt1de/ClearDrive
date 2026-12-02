//
//  CarFlight.swift
//  ClearDrive
//
//  A car going from its place on one screen to its place on another. It is the same drawing all
//  the way, it can be sent somewhere else while it is moving, and nothing waits for it.
//

import SwiftUI

/// Where cars stand, on the window. Kept without redrawing anything.
final class CarPlaces {
    enum Place: Hashable { case home, garage, garageTab, detail, health, result, scan(UUID) }
    var frames: [Place: CGRect] = [:]
    /// Told when a place moves, so a car on its way to it goes where it is now.
    var moved: ((Place, CGRect) -> Void)?
    nonisolated deinit {}
}

struct CarFlight: Equatable {
    let id = UUID()
    let subject: CarSubject
    /// The car's slot where it leaves and where it lands, on the window.
    var from: CGRect
    var to: CGRect
    var isThere = false
    /// In its place, which is full again under it.
    var hasLanded = false
    /// Fades into the place instead of standing in it.
    var vanishes = false

    static func == (a: CarFlight, b: CarFlight) -> Bool { a.id == b.id && a.to == b.to && a.isThere == b.isThere && a.hasLanded == b.hasLanded }
}

struct CarFlightLayer: View {
    let model: AppModel

    var body: some View {
        GeometryReader { proxy in
            if let flight = model.flight {
                let origin = proxy.frame(in: .global).origin
                let rect = flight.isThere ? flight.to : flight.from
                let base = flight.from
                CarFigure(subject: flight.subject, phase: model.pictures.phase(flight.subject), width: base.width)
                    .scaleEffect(rect.width / max(base.width, 1), anchor: .bottom)
                    .position(x: rect.midX - origin.x, y: rect.maxY - origin.y - base.width * HeroMetrics.slotHeight / HeroMetrics.slotWidth / 2)
                    .opacity(flight.vanishes && flight.isThere ? 0 : 1)
                    .id(flight.id)
                    .transition(.identity)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension AppModel {
    /// This car is being carried just now, so the screens leave its place empty.
    func isCarried(_ subject: CarSubject?) -> Bool {
        carried != nil && carried == subject?.id
    }

    /// Carries a car. Does nothing when there is no place to carry it from, or no photo of it.
    /// A car already on its way turns and goes to the new place instead.
    func fly(_ subject: CarSubject, from: CarPlaces.Place, to: CarPlaces.Place, vanishes: Bool = false, reduceMotion: Bool) {
        guard !reduceMotion, pictures.photo(subject) != nil else { return flight = nil }
        let isTurning = flight?.subject.id == subject.id && flight?.vanishes == false && flight?.isThere == true
        if !isTurning {
            guard let start = places.frames[from], start.width > 1, start.maxY > 0 else { return flight = nil }
            // It is there at once, in the place it leaves.
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { flight = CarFlight(subject: subject, from: start, to: start, vanishes: vanishes) }
        }
        let id = flight!.id
        Task {
            // The place it goes to may only now be being laid out.
            if !isTurning { try? await Task.sleep(for: .milliseconds(34)) }
            guard flight?.id == id else { return }
            guard let end = places.frames[to], end.width > 1 else { return flight = nil }
            flight?.vanishes = vanishes
            goal = to
            flight?.hasLanded = false
            withAnimation(Motion.travel) {
                flight?.to = end
                flight?.isThere = true
            } completion: { [weak self] in
                guard let self, flight?.id == id, goal == to else { return }
                flight?.hasLanded = true
                Task {
                    try? await Task.sleep(for: .milliseconds(34))
                    if self.flight?.id == id, self.flight?.hasLanded == true { self.flight = nil }
                }
            }
        }
    }
}

/// A car's place while it is being carried: empty, and full again the moment it lands.
struct EmptyWhileCarried: ViewModifier {
    let model: AppModel
    let subject: CarSubject?
    /// Only this one of its places.
    var isOn = true

    func body(content: Content) -> some View {
        let isAway = isOn && model.isCarried(subject)
        content
            .opacity(isAway ? 0 : 1)
            .animation(nil, value: isAway)
    }
}

extension View {
    /// Notes where this is, for carrying a car to or from it.
    func carPlace(_ place: CarPlaces.Place, _ places: CarPlaces) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            places.frames[place] = frame
            places.moved?(place, frame)
        }
    }
}
