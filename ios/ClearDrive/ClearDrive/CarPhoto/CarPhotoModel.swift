//
//  CarPhotoModel.swift
//  ClearDrive
//
//  The steps of adding a car's picture.
//

import CoreGraphics
import Foundation
import Observation

@Observable
final class CarPhotoModel {
    enum Phase: Equatable {
        case intro
        case camera
        case blocked(CarCameraAccess)
        case working
        case review(FinishedCarPhoto)
        case failed(CarCutoutError)
    }

    /// Where the current picture came from, so trying again goes back to the same place.
    enum Source { case camera, library }

    private(set) var phase: Phase
    private(set) var source = Source.camera
    /// The picture being worked on, shown while the background is removed.
    private(set) var picture: CGImage?
    private(set) var isCapturing = false
    private(set) var isSaving = false
    /// Plain words about something that went wrong on this step and can be tried again.
    private(set) var notice: String?

    @ObservationIgnored let camera: any CarCameraSource
    @ObservationIgnored private let segmenter: any ForegroundSegmenting
    @ObservationIgnored private let store: CarPhotoStore
    @ObservationIgnored private let vehicleID: UUID
    @ObservationIgnored private var work: Task<Void, Never>?

    init(
        vehicleID: UUID,
        camera: any CarCameraSource = SystemCarCamera(),
        segmenter: any ForegroundSegmenting = VisionSegmenter(),
        store: CarPhotoStore = .shared,
        startingAt phase: Phase = .intro
    ) {
        self.vehicleID = vehicleID
        self.camera = camera
        self.segmenter = segmenter
        self.store = store
        self.phase = phase
    }

    // Swift's isolated deinit aborts in the iOS 26.2 runtime (TaskLocal::StopLookupScope).
    nonisolated deinit {}

    // MARK: - Taking a picture

    /// Asks for the camera the first time, then opens it.
    func openCamera() async {
        stopWorking()
        source = .camera
        let access = await camera.requestAccess()
        guard !Task.isCancelled else { return }
        guard access == .ready else {
            phase = .blocked(access)
            return
        }
        phase = .camera
    }

    /// Called when the camera screen appears and whenever the app comes back to it.
    func startCamera() async {
        do {
            try await camera.start()
            notice = nil
        } catch {
            guard phase == .camera else { return }
            if camera.access == .ready {
                notice = "The camera did not start. Close other apps using it, or choose a picture."
            } else {
                phase = .blocked(camera.access)
            }
        }
    }

    func takePicture() async {
        guard phase == .camera, !isCapturing else { return }
        isCapturing = true
        notice = nil
        defer { isCapturing = false }
        do {
            let shot = try await camera.capture()
            guard phase == .camera else { return }
            process(CarPhotoInput.cropToViewfinder(shot, aspect: CarPhotoGuide.aspect), from: .camera)
        } catch {
            guard phase == .camera else { return }
            notice = "That picture was not taken. Try again."
        }
    }

    // MARK: - Choosing one

    /// `load` reads the chosen picture. It returns nil when there was nothing to read.
    func usePicture(_ load: @escaping () async throws -> Data?) {
        stopWorking()
        source = .library
        picture = nil
        phase = .working
        work = Task {
            do {
                guard let data = try await load() else { throw CarCutoutError.unreadable }
                let image = try await CarPhotoInput.load(data)
                guard !Task.isCancelled else { return }
                await finish(image)
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(.unreadable)
            }
        }
    }

    // MARK: - Removing the background

    func process(_ image: CGImage, from source: Source) {
        stopWorking()
        self.source = source
        phase = .working
        picture = image
        work = Task { await finish(image) }
    }

    private func finish(_ image: CGImage) async {
        picture = image
        do {
            let finished = try await CarCutout.finish(image, with: segmenter)
            guard !Task.isCancelled else { return }
            phase = .review(finished)
        } catch {
            guard !Task.isCancelled else { return }
            phase = .failed(error as? CarCutoutError ?? .cannotProcess)
        }
    }

    /// Waits for the current picture to finish. For tests.
    func settle() async { await work?.value }

    // MARK: - Finishing

    /// True when the picture was saved.
    func save() async -> Bool {
        guard case .review(let photo) = phase, !isSaving else { return false }
        isSaving = true
        notice = nil
        defer { isSaving = false }
        do {
            try await store.save(photo, for: vehicleID)
            return true
        } catch {
            notice = "The picture was not saved. Check that this phone has free space and try again."
            return false
        }
    }

    func close() {
        stopWorking()
        camera.stop()
    }

    private func stopWorking() {
        work?.cancel()
        work = nil
        picture = nil
        notice = nil
    }
}
