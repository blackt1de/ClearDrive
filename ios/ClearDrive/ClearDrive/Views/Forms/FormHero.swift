//
//  FormHero.swift
//  ClearDrive
//
//  What stands at the top of a plain screen: the car on its ground line in the studio light,
//  with the scale over it when there is something for the needle to say.
//

import SwiftUI

extension EnvironmentValues {
    /// Says a screen is on made-up data. Set by fixtures only; nothing else draws it.
    @Entry var fixtureNote: String?
}

/// The fixture's note, where there is one.
struct FixtureLine: View {
    @Environment(\.fixtureNote) private var note
    var body: some View {
        if let note { Prose(note, .label).foregroundStyle(Palette.zoneCaution) }
    }
}

/// A car on the wall. With a look, the scale is over it; without, the car stands alone.
struct FormCar: View {
    private let subject: (CarPhotoStore) -> CarSubject
    private let name: String
    var look: ScaleLook?
    var zoneNames: (SafetyRating) -> String = VerdictScale.name
    /// How much of the hero's size it is drawn at.
    var share: CGFloat = 1

    @Environment(\.carPhotos) private var photos
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.readingWidth) private var readingWidth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pictures = CarPictures()
    @State private var shown = ScaleLook.blank

    init(car: SavedVehicle, look: ScaleLook? = nil, zoneNames: @escaping (SafetyRating) -> String = VerdictScale.name,
         share: CGFloat = 1) {
        subject = { CarSubject(car, photos: $0) }
        name = car.vehicle.displayName
        self.look = look
        self.zoneNames = zoneNames
        self.share = share
    }

    /// A car that is not in the garage, by name.
    init(vehicle: VehicleInfo, look: ScaleLook? = nil, share: CGFloat = 1) {
        subject = { _ in CarSubject(vehicle) }
        name = vehicle.displayName
        self.look = look
        self.share = share
    }

    /// The car of a scan, with the garage's photo of it when it is there.
    init(scan: ScanResult, garage: [SavedVehicle], look: ScaleLook? = nil, share: CGFloat = 1) {
        subject = { CarSubject(scan, garage: garage, photos: $0) }
        name = scan.vehicle.displayName
        self.look = look
        self.share = share
    }

    var body: some View {
        let subject = subject(photos)
        let phase = pictures.phase(subject)
        let isLarge = typeSize.isAccessibilitySize
        let width = readingWidth + Measure.margin * 2
        let unit = Self.unit(width: width, share: share, isLarge: isLarge)
        ZStack(alignment: .top) {
            if look != nil {
                StageScale(look: shown, unit: unit, zoneNames: zoneNames)
                if case .photo(let photo) = phase {
                    // Where `StandingCar` stands it, with its reflection.
                    let extra = HeroMetrics(width: ScaleMeasure.width, height: 900, isLargeText: isLarge, reduceMotion: false, isLettered: false,
                                            extra: HeroMetrics.extra(for: photo), rest: 0).extra
                    RoomCar(subject: subject, phase: phase, width: HeroMetrics.slotWidth * unit, drawings: pictures.stage(subject))
                        .standsInRoom(unit)
                        .padding(.top, (HeroMetrics.baseline + extra - HeroMetrics.slotHeight) * unit)
                        .frame(width: width, height: (ScaleMeasure.height + extra) * unit, alignment: .top)
                        .modifier(LoadsStage(pictures: pictures, car: subject))
                } else {
                    StandingCar(subject: subject, phase: phase, unit: unit, width: width, isLargeText: isLarge)
                }
            } else {
                RoomCar(subject: subject, phase: phase, width: 372 * unit, drawings: pictures.stage(subject))
                    .standsInRoom(unit, isOn: !phase.isLettered)
                    .padding(.bottom, 34 * unit)
                    .modifier(LoadsStage(pictures: pictures, car: subject))
            }
        }
        .frame(width: width)
        .frame(maxWidth: .infinity)
        // Letters are not as tall as a car: the words under them come up.
        .padding(.bottom, phase.isLettered && look != nil ? -(isLarge ? 96 : 62) * unit : 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .task(id: subject.pictureKey) { await pictures.load(subject) }
        .task(id: look) { await move() }
    }

    static func unit(width: CGFloat, share: CGFloat, isLarge: Bool) -> CGFloat {
        max(0.42, min(width / ScaleMeasure.width, 1.35)) * share * (isLarge ? 0.74 : 1)
    }

    /// The needle goes to its mark; its zone lights as it arrives.
    private func move() async {
        guard let look else { return }
        guard !reduceMotion else {
            withAnimation(Motion.fade) { shown = look }
            return
        }
        if shown == .blank, look.needleShown > 0 {
            var start = look
            start.needle = ScaleMeasure.rest
            start.ok = 0; start.caution = 0; start.stop = 0
            shown = start
            try? await Task.sleep(for: .milliseconds(220))
        }
        withAnimation(Motion.needle) { shown.needle = look.needle; shown.needleShown = look.needleShown }
        withAnimation(Motion.fade.delay(0.35)) { shown = look }
    }
}

/// Which car a page is about, under its title.
struct CarLine: View {
    let name: String
    init(_ name: String) { self.name = name }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Prose(name, .label).foregroundStyle(Palette.onWall)
            FixtureLine()
        }
    }
}

/// The app's name on the wall.
struct FormMark: View {
    @Environment(\.readingWidth) private var readingWidth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHere = false

    var body: some View {
        let unit = max(0.42, min((readingWidth + Measure.margin * 2) / ScaleMeasure.width, 1.35))
        Text("ClearDrive")
            .font(.system(size: 54 * unit, weight: .semibold))
            .tracking(-1.8 * unit)
            .foregroundStyle(Palette.ink)
            .opacity(isHere || reduceMotion ? 1 : 0)
            .offset(y: isHere || reduceMotion ? 0 : 10)
            .frame(height: 190 * unit)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("ClearDrive")
            .onAppear { withAnimation(Motion.settle.delay(0.05)) { isHere = true } }
    }
}

/// A figure that settles: its digits roll in from dashes once, and again whenever it changes.
struct SettlingFigure: View {
    let text: String
    var face: Face = .strong
    @State private var shown: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.readingWidth) private var readingWidth

    init(_ text: String, _ face: Face = .strong) {
        self.text = text
        self.face = face
        _shown = State(initialValue: text)
    }

    var body: some View {
        let size = face.size(for: text, lineWidth: readingWidth, typeSize: typeSize)
        Text(shown)
            .font(face.font(size: size))
            .tracking(face.tracking(size: size))
            .monospacedDigit()
            .foregroundStyle(text == Reading.unavailable ? Palette.subtext : Palette.ink)
            .contentTransition(.numericText())
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(text)
            .onAppear {
                guard !reduceMotion else { return }
                shown = String(text.map { $0.isNumber ? "\u{2012}" : $0 })
                withAnimation(Motion.roll.delay(0.12)) { shown = text }
            }
            .onChange(of: text) { _, new in
                withAnimation(reduceMotion ? Motion.fade : Motion.roll) { shown = new }
            }
    }
}
