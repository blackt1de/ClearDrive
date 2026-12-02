import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import ClearDrive

@MainActor
final class CarPhotoModelTests: XCTestCase {
    private final class FakeCamera: CarCameraSource {
        var access = CarCameraAccess.ready
        var grants = true
        var isPaused = false
        var startError: (any Error)?
        var shot: CGImage?
        var stops = 0

        func requestAccess() async -> CarCameraAccess {
            if access == .notAsked { access = grants ? .ready : .denied }
            return access
        }
        func start() async throws { if let startError { throw startError } }
        func stop() { stops += 1 }
        func capture() async throws -> CGImage {
            guard let shot else { throw CarCameraError.cannotCapture }
            return shot
        }
        func preview() -> AnyView { AnyView(EmptyView()) }
    }

    private let camera = FakeCamera()
    private let id = UUID()
    private let directory = URL.temporaryDirectory.appending(path: "CarPhotoModelTests-\(UUID().uuidString)")
    /// In the part of a portrait picture that the viewfinder shows.
    private let box = CGRect(x: 300, y: 800, width: 2400, height: 900)

    override func tearDown() async throws { try? FileManager.default.removeItem(at: directory) }

    private func model(_ segmenter: FakeSegmenter? = nil) -> CarPhotoModel {
        CarPhotoModel(vehicleID: id, camera: camera, segmenter: segmenter ?? FakeSegmenter(boxes: [box]),
                      store: CarPhotoStore(directory: directory))
    }

    private func portraitShot() throws -> CGImage {
        try TestImage.scene(3024, 4032, box: box.offsetBy(dx: 0, dy: (4032 - 2268) / 2))
    }

    func testTakeReviewAndSave() async throws {
        camera.access = .notAsked
        camera.shot = try portraitShot()
        let model = model()
        XCTAssertEqual(model.phase, .intro)
        await model.openCamera()
        XCTAssertEqual(model.phase, .camera)
        await model.takePicture()
        await model.settle()
        guard case .review(let photo) = model.phase else { return XCTFail("\(model.phase)") }
        XCTAssertEqual(photo.source, box)
        let saved = await model.save()
        XCTAssertTrue(saved)
        let image = await CarPhotoStore(directory: directory).image(for: id)
        XCTAssertNotNil(image)
    }

    func testNothingIsSavedBeforeItIsAccepted() async throws {
        let model = model()
        model.process(try TestImage.scene(3024, 2268, box: box), from: .camera)
        await model.settle()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        model.close()
        let has = await CarPhotoStore(directory: directory).hasImage(for: id)
        XCTAssertFalse(has)
    }

    func testEachCameraStateIsHandled() async {
        for access in [CarCameraAccess.denied, .restricted, .noCamera] {
            camera.access = access
            let model = model()
            await model.openCamera()
            XCTAssertEqual(model.phase, .blocked(access))
        }
        camera.access = .notAsked
        camera.grants = false
        let model = model()
        await model.openCamera()
        XCTAssertEqual(model.phase, .blocked(.denied))
    }

    func testACameraThatWillNotStartSaysSoAndLeavesThePickerOpen() async {
        camera.startError = CarCameraError.cannotStart
        let model = model()
        await model.openCamera()
        await model.startCamera()
        XCTAssertEqual(model.phase, .camera)
        XCTAssertNotNil(model.notice)
        camera.startError = nil
        await model.startCamera()
        XCTAssertNil(model.notice)
    }

    func testPermissionTakenAwayWhileOpen() async {
        let model = model()
        await model.openCamera()
        camera.access = .denied
        camera.startError = CarCameraError.cannotStart
        await model.startCamera()
        XCTAssertEqual(model.phase, .blocked(.denied))
    }

    func testAFailedShotCanBeTriedAgain() async throws {
        let model = model()
        await model.openCamera()
        await model.takePicture()
        XCTAssertEqual(model.phase, .camera)
        XCTAssertNotNil(model.notice)
        XCTAssertFalse(model.isCapturing)
        camera.shot = try portraitShot()
        await model.takePicture()
        await model.settle()
        guard case .review = model.phase else { return XCTFail("\(model.phase)") }
    }

    func testEveryCutoutFailureReachesTheScreen() async throws {
        let scene = try TestImage.scene(3024, 2268, box: box)
        for error in CarCutoutError.allCases {
            let model = model(FakeSegmenter(failure: error))
            model.process(scene, from: .camera)
            await model.settle()
            XCTAssertEqual(model.phase, .failed(error))
            XCTAssertNotNil(model.picture, "the picture is shown with what went wrong")
        }
        let model = model(FakeSegmenter(failure: FakeSegmenter.Broken()))
        model.process(scene, from: .camera)
        await model.settle()
        XCTAssertEqual(model.phase, .failed(.cannotProcess))
    }

    func testChoosingAPicture() async throws {
        let data = try CarPhotoNormalizerTests.encode(TestImage.scene(3024, 2268, box: box), as: .jpeg, properties: [:])
        let model = model()
        model.usePicture { data }
        XCTAssertEqual(model.phase, .working)
        XCTAssertEqual(model.source, .library)
        await model.settle()
        guard case .review = model.phase else { return XCTFail("\(model.phase)") }
    }

    func testAPictureThatCannotBeRead() async {
        let loads: [() async throws -> Data?] = [{ nil }, { Data("x".utf8) }, { throw FakeSegmenter.Broken() }]
        for load in loads {
            let model = model()
            model.usePicture(load)
            await model.settle()
            XCTAssertEqual(model.phase, .failed(.unreadable))
        }
    }

    func testLeavingStopsTheCamera() async {
        let model = model()
        await model.openCamera()
        model.close()
        XCTAssertEqual(camera.stops, 1)
    }

    func testAFailedSaveSaysSoAndKeepsThePicture() async throws {
        try Data().write(to: directory)
        let model = model()
        model.process(try TestImage.scene(3024, 2268, box: box), from: .camera)
        await model.settle()
        let saved = await model.save()
        XCTAssertFalse(saved)
        XCTAssertNotNil(model.notice)
        XCTAssertFalse(model.isSaving)
        guard case .review = model.phase else { return XCTFail("\(model.phase)") }
    }

    func testTheSimulatorsCameraIsReportedMissing() throws {
        #if targetEnvironment(simulator)
        XCTAssertEqual(SystemCarCamera().access, .noCamera)
        #else
        throw XCTSkip("Simulator only.")
        #endif
    }

    func testTheGuideFitsItself() {
        let frame = CarPhotoGuide.Place.frame
        XCTAssertTrue(CGRect(x: 0, y: 0, width: 1, height: 1).contains(frame))
        XCTAssertTrue(frame.contains(CarPhotoGuide.Place.frontWheel))
        XCTAssertTrue(frame.contains(CarPhotoGuide.Place.rearWheel))
        XCTAssertLessThan(CarPhotoGuide.Place.frontWheel.x, CarPhotoGuide.Place.rearWheel.x, "nose to the left")
        XCTAssertGreaterThan(CarPhotoGuide.Place.frontWheel.y, CarPhotoGuide.Place.rearWheel.y, "the nearer wheel is lower")
        // A subject filling the corner marks is accepted.
        let shape = frame.width * CarPhotoGuide.aspect / frame.height
        XCTAssertGreaterThan(shape, CarPhotoNormalizer.subjectWidth / CarPhotoNormalizer.tallest)
    }

    func testTheInfoPlistSaysWhatTheCameraIsFor() throws {
        let words = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") as? String)
        XCTAssertTrue(words.contains("picture of your car"))
        XCTAssertTrue(words.contains("stays on your phone"))
    }
}
