//
//  CarSubject.swift
//  ClearDrive
//
//  A car as the screens show it, and its one picture: the owner's, else the server's, else its
//  mark and name.
//

import SwiftUI

struct CarSubject: Identifiable, Equatable {
    /// The saved car's id, or one made from a scan of a car that is not saved.
    let id: String
    let saved: SavedVehicle?
    let vehicle: VehicleInfo
    let scan: ScanResult?
    let owner: URL?
    let sources: [URL]

    var isMine: Bool { saved != nil }
    /// What a picture is looked up by. A new photo of the same car is a new key.
    let pictureKey: String

    /// The report of this car, with this car's picture when the report has none of its own.
    func illustrated(_ result: ScanResult) -> ScanResult {
        guard (result.vehicleImageURL ?? "").isEmpty, let remote = sources.first(where: { $0 != owner }) else { return result }
        var result = result
        result.vehicleImageURL = remote.absoluteString
        return result
    }

    static func == (a: CarSubject, b: CarSubject) -> Bool {
        a.id == b.id && a.pictureKey == b.pictureKey && a.vehicle == b.vehicle && a.scan?.id == b.scan?.id
            && a.saved?.currentMileage == b.saved?.currentMileage && a.saved?.lastOilChangeDate == b.saved?.lastOilChangeDate
            && a.saved?.serviceHistory.count == b.saved?.serviceHistory.count
            && a.saved?.lastOilChangeMileage == b.saved?.lastOilChangeMileage && a.saved?.intervalKey == b.saved?.intervalKey
    }

    init(_ saved: SavedVehicle, photos: CarPhotoStore) {
        let owner = VehiclePhoto.ownerPhoto(of: saved.id, in: photos)
        let remote = [saved.lastScanResult?.vehicleImageURL, saved.imageURL].compactMap { $0 }.first { !$0.isEmpty }
        self.init(id: saved.id.uuidString, saved: saved, vehicle: saved.vehicle, scan: saved.lastScanResult,
                  owner: owner, remote: remote)
    }

    /// A scanned car. With its garage entry, when it has one, it has that car's photo.
    init(_ scan: ScanResult, garage: [SavedVehicle], photos: CarPhotoStore) {
        let saved = garage.owner(of: scan.vehicle)
        let owner = VehiclePhoto.ownerPhoto(of: saved?.id, in: photos)
        self.init(id: saved?.id.uuidString ?? "scan-" + scan.vehicle.rememberedKey, saved: saved, vehicle: scan.vehicle, scan: scan,
                  owner: owner, remote: scan.vehicleImageURL ?? saved?.imageURL)
    }

    /// A car known only by name. One still being typed keeps one id as it is.
    init(_ vehicle: VehicleInfo, isBeingTyped: Bool = false) {
        self.init(id: isBeingTyped ? "typed" : "named-" + vehicle.rememberedKey, saved: nil, vehicle: vehicle, scan: nil, owner: nil, remote: nil)
    }

    private init(id: String, saved: SavedVehicle?, vehicle: VehicleInfo, scan: ScanResult?, owner: URL?, remote: String?) {
        self.id = id
        self.saved = saved
        self.vehicle = vehicle
        self.scan = scan
        self.owner = owner
        sources = [owner, remote.flatMap { $0.isEmpty ? nil : URL(string: $0) }].compactMap { $0 }
        let date = owner.flatMap { (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.modificationDate] as? Date }
        pictureKey = sources.map(\.absoluteString).joined(separator: "|") + "|\(date?.timeIntervalSinceReferenceDate ?? 0)"
    }
}

/// Every screen's pictures, loaded once and shared, so a car that travels arrives already drawn.
@Observable
final class CarPictures {
    private var phases: [String: VehiclePhoto.Phase] = [:]
    @ObservationIgnored private var loading: Set<String> = []
    private var stages: [String: StageDrawings] = [:]

    nonisolated deinit {}

    func phase(_ subject: CarSubject) -> VehiclePhoto.Phase {
        phases[subject.pictureKey] ?? VehiclePhoto.initialPhase(subject.sources)
    }

    func photo(_ subject: CarSubject) -> VehiclePhoto? {
        if case .photo(let photo) = phase(subject) { photo } else { nil }
    }

    func load(_ subject: CarSubject) async {
        let key = subject.pictureKey
        guard !loading.contains(key) else { return }
        if case .loading = phase(subject) {} else { return }
        loading.insert(key)
        let phase = await VehiclePhoto.load(subject.sources, owner: subject.owner)
        loading.remove(key)
        withAnimation(Motion.settle) { phases[key] = phase }
    }

    /// What the studio's floor and light make of the photo, once it has been made.
    func stage(_ subject: CarSubject) -> StageDrawings? { stages[subject.pictureKey] }

    func loadStage(_ subject: CarSubject) async {
        let key = subject.pictureKey
        guard stages[key] == nil, !loading.contains("stage " + key), let photo = photo(subject) else { return }
        loading.insert("stage " + key)
        let made = await StageDrawings.made(of: photo)
        loading.remove("stage " + key)
        if let made { withAnimation(Motion.fade) { stages[key] = made } }
    }
}

extension EnvironmentValues {
    @Entry var carPhotos: CarPhotoStore = .shared
}

// MARK: - The car, standing

/// One car on its ground line in a frame the size of the hero, where the results screen stands it.
struct StandingCar: View {
    let subject: CarSubject
    let phase: VehiclePhoto.Phase
    let unit: CGFloat
    let width: CGFloat
    let isLargeText: Bool
    var addPhoto: (() -> Void)?
    /// On the studio's floor, with its reflection and the light on it.
    var stage: CarStage?

    /// As the results screen works it out.
    private var extra: CGFloat {
        let photo: VehiclePhoto? = if case .photo(let photo) = phase { photo } else { nil }
        return HeroMetrics(width: ScaleMeasure.width, height: 900, isLargeText: isLargeText, reduceMotion: false, isLettered: phase.isLettered,
                           extra: HeroMetrics.extra(for: photo), rest: 0).extra
    }

    var body: some View {
        let slot = CGSize(width: HeroMetrics.slotWidth * unit, height: HeroMetrics.slotHeight * unit)
        ZStack(alignment: .top) {
            Color.clear
            switch phase {
            case .loading: EmptyView()
            case .photo(let photo):
                Group {
                    if let stage {
                        StagedCar(photo: photo, slot: slot, unit: unit, stage: stage)
                    } else {
                        VehiclePhotoView(photo: photo, slot: slot)
                    }
                }
                    .offset(y: (HeroMetrics.baseline + extra) * unit - slot.height)
                    // In the dark it is only there, not seen to come.
                    .transition(stage?.opening.isShaded == true ? .identity : .opacity)
            case .lettered:
                LetteredCar(vehicle: subject.vehicle, unit: unit, isLargeText: isLargeText, addPhoto: addPhoto)
                    .transition(.opacity)
            }
        }
        .frame(width: width, height: (ScaleMeasure.height + extra) * unit, alignment: .top)
    }
}

/// With no photo: the mark, the model and the year, laid out as the results screen does.
struct LetteredCar: View {
    let vehicle: VehicleInfo
    let unit: CGFloat
    let isLargeText: Bool
    var addPhoto: (() -> Void)?

    var body: some View {
        let hasMark = Brand.mark(for: vehicle.make) != nil
        ZStack(alignment: .top) {
            Color.clear
            if !isLargeText {
                VStack(spacing: 0) {
                    Text(vehicle.modelAndTrim)
                        .font(.system(size: (hasMark ? 30 : 38) * unit, weight: .semibold))
                        .tracking((hasMark ? -0.6 : -0.9) * unit)
                        .lineLimit(2)
                        .minimumScaleFactor(0.45)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Palette.ink)
                        .frame(maxWidth: 280 * unit)
                    Text(vehicle.yearAndMake)
                        .font(.system(size: 15 * unit))
                        .foregroundStyle(Palette.onWall)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(maxWidth: 300 * unit)
                        .padding(.top, 5 * unit)
                    if let addPhoto { AddPhotoLink(action: addPhoto) }
                }
                .padding(.top, (hasMark ? 156 : 118) * unit)
            }
            BrandMark(make: vehicle.make, size: HeroMetrics.markSize * unit)
                .scaleEffect(isLargeText ? 1.1 : 1)
                .frame(height: 64 * unit)
                .padding(.top, (isLargeText ? 108 : 88) * unit)
                .allowsHitTesting(false)
        }
    }
}

/// A car as small as a row or a bay needs it: its photo on the ground line, or its mark.
struct CarFigure: View {
    let subject: CarSubject
    let phase: VehiclePhoto.Phase
    /// How wide the car is.
    let width: CGFloat

    var body: some View {
        let slot = CGSize(width: width, height: width * HeroMetrics.slotHeight / HeroMetrics.slotWidth)
        ZStack(alignment: .bottom) {
            switch phase {
            case .photo(let photo): VehiclePhotoView(photo: photo, slot: slot)
            case .lettered:
                VStack(spacing: width * 0.03) {
                    BrandMark(make: subject.vehicle.make, size: width * 0.3)
                    if Brand.mark(for: subject.vehicle.make) == nil {
                        Text(subject.vehicle.model)
                            .font(.system(size: width * 0.15, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    }
                }
                .frame(width: width, height: slot.height * 0.7)
            case .loading: Color.clear
            }
        }
        .frame(width: slot.width, height: slot.height)
        .accessibilityHidden(true)
    }
}
