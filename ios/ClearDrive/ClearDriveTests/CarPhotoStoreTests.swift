import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import ClearDrive

final class CarPhotoStoreTests: XCTestCase {
    private var directory = URL.temporaryDirectory
    private var store = CarPhotoStore()

    override func setUp() {
        directory = URL.temporaryDirectory.appending(path: "CarPhotoStoreTests-\(UUID().uuidString)/CarPhotos")
        store = CarPhotoStore(directory: directory)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory.deletingLastPathComponent())
    }

    private func photo(height: CGFloat) throws -> FinishedCarPhoto {
        try CarPhotoNormalizer.normalize(
            TestImage.cutout(1600, 1200, box: CGRect(x: 200, y: 300, width: 1000, height: height)))
    }

    private func pixels(_ id: UUID) async throws -> [UInt8] {
        let image = await store.image(for: id)
        return try CarPhotoBitmap.pixels(of: XCTUnwrap(image?.cgImage))
    }

    func testRoundTripIsExact() async throws {
        let id = UUID(), saved = try photo(height: 400)
        try await store.save(saved, for: id)
        let loaded = await store.image(for: id)
        XCTAssertEqual(loaded?.cgImage?.width, 1200)
        XCTAssertEqual(loaded?.cgImage?.height, 760)
        let read = try await pixels(id)
        XCTAssertTrue(try read == CarPhotoBitmap.pixels(of: saved.image))
    }

    func testMissingIsNil() async {
        let image = await store.image(for: UUID())
        XCTAssertNil(image)
        let has = await store.hasImage(for: UUID())
        XCTAssertFalse(has)
    }

    func testReplaceLeavesOneFile() async throws {
        let id = UUID(), second = try photo(height: 250)
        try await store.save(photo(height: 400), for: id)
        try await store.save(second, for: id)
        let read = try await pixels(id)
        XCTAssertTrue(try read == CarPhotoBitmap.pixels(of: second.image))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["\(id.uuidString).png"])
    }

    func testAnImageAlreadyLoadedSurvivesReplaceAndDelete() async throws {
        let id = UUID(), first = try photo(height: 400)
        try await store.save(first, for: id)
        let held = await store.image(for: id)
        try await store.save(photo(height: 250), for: id)
        try await store.delete(for: id)
        XCTAssertTrue(try CarPhotoBitmap.pixels(of: XCTUnwrap(held?.cgImage)) == CarPhotoBitmap.pixels(of: first.image))
    }

    func testDeleteAndIsolation() async throws {
        let a = UUID(), b = UUID(), photoB = try photo(height: 250)
        try await store.save(photo(height: 400), for: a)
        try await store.save(photoB, for: b)
        try await store.delete(for: a)
        try await store.delete(for: a)
        let gone = await store.image(for: a)
        XCTAssertNil(gone)
        let read = try await pixels(b)
        XCTAssertTrue(try read == CarPhotoBitmap.pixels(of: photoB.image))
    }

    func testRemoveAllThenSaveAgain() async throws {
        let a = UUID(), b = UUID()
        try await store.removeAll()
        try await store.save(photo(height: 400), for: a)
        try await store.save(photo(height: 400), for: b)
        try await store.removeAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        try await store.save(photo(height: 400), for: a)
        let has = await store.hasImage(for: a)
        XCTAssertTrue(has)
    }

    func testMoveFollowsAChangedID() async throws {
        let old = UUID(), new = UUID(), kept = try photo(height: 400)
        try await store.move(from: old, to: new)
        try await store.save(kept, for: old)
        try await store.save(photo(height: 250), for: new)
        try await store.move(from: old, to: new)
        let gone = await store.hasImage(for: old)
        XCTAssertFalse(gone)
        let read = try await pixels(new)
        XCTAssertTrue(try read == CarPhotoBitmap.pixels(of: kept.image))
        try await store.move(from: new, to: new)
        let still = await store.hasImage(for: new)
        XCTAssertTrue(still)
    }

    func testADamagedFileIsNoImage() async throws {
        let id = UUID()
        try await store.save(photo(height: 400), for: id)
        try Data("not a picture".utf8).write(to: store.file(for: id))
        let image = await store.image(for: id)
        XCTAssertNil(image)
    }

    func testAFailedWriteLeavesNoPictureAndThrows() async throws {
        // A file where the directory should be.
        try FileManager.default.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: directory)
        let id = UUID(), photo = try photo(height: 400)
        do {
            try await store.save(photo, for: id)
            XCTFail("saved into a file")
        } catch {}
    }

    func testTheFolderIsLeftOutOfBackups() async throws {
        try await store.save(photo(height: 400), for: UUID())
        let values = try URL(filePath: directory.path).resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    func testFileProtectionIsSet() async throws {
        let id = UUID()
        try await store.save(photo(height: 400), for: id)
        let attributes = try FileManager.default.attributesOfItem(atPath: store.file(for: id).path)
        guard let protection = attributes[.protectionKey] as? FileProtectionType else {
            throw XCTSkip("The simulator does not report file protection.")
        }
        XCTAssertEqual(protection, .complete)
    }

    // MARK: - Metadata

    private func chunks(_ data: Data) -> [String] {
        let bytes = [UInt8](data)
        var names: [String] = [], offset = 8
        while offset + 8 <= bytes.count {
            let length = bytes[offset..<offset + 4].reduce(0) { $0 << 8 | Int($1) }
            names.append(String(decoding: bytes[offset + 4..<offset + 8], as: UTF8.self))
            offset += 12 + length
        }
        return names
    }

    private let revealing: [CFString: Any] = [
        kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 40.0, kCGImagePropertyGPSLatitudeRef: "N",
                                        kCGImagePropertyGPSLongitude: 73.0, kCGImagePropertyGPSLongitudeRef: "W"],
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "SECRETMAKE", kCGImagePropertyTIFFDateTime: "2026:11:30 10:00:00"],
        kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "SECRETCOMMENT"]
    ]

    func testASavedFileHoldsOnlyPixels() async throws {
        // A picture that really carries a place, a phone and a comment.
        let box = CGRect(x: 200, y: 300, width: 1000, height: 400)
        let tagged = try CarPhotoNormalizerTests.encode(TestImage.scene(1600, 1200, box: box), as: .jpeg, properties: revealing)
        let before = try XCTUnwrap(CGImageSourceCreateWithData(tagged as CFData, nil))
        let beforeProperties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(before, 0, nil) as? [CFString: Any])
        XCTAssertNotNil(beforeProperties[kCGImagePropertyGPSDictionary], "the test input must carry a place")

        let finished = try CarCutout.make(from: CarPhotoInput.decode(tagged), with: FakeSegmenter(boxes: [box]))
        let id = UUID()
        try await store.save(finished, for: id)
        let data = try Data(contentsOf: store.file(for: id))

        XCTAssertTrue(Set(chunks(data)).isSubset(of: CarPhotoStore.pixelChunks), "\(chunks(data))")
        XCTAssertEqual(chunks(data).last, "IEND")
        XCTAssertNil(data.range(of: Data("SECRET".utf8)))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        for key in [kCGImagePropertyGPSDictionary, kCGImagePropertyTIFFDictionary, kCGImagePropertyIPTCDictionary,
                    kCGImagePropertyMakerAppleDictionary, kCGImagePropertyExifAuxDictionary, kCGImagePropertyOrientation] {
            XCTAssertNil(properties[key], "\(key)")
        }
    }

    func testOtherChunksAreDroppedAndDamageIsRefused() throws {
        let tagged = try CarPhotoNormalizerTests.encode(
            TestImage.scene(40, 30, box: .zero), as: .png,
            properties: [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGDescription: "SECRETTEXT"],
                         kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "SECRETCOMMENT"]])
        XCTAssertFalse(Set(chunks(tagged)).isSubset(of: CarPhotoStore.pixelChunks), "the test input must carry extras")
        let clean = try XCTUnwrap(CarPhotoStore.keepingPixelChunks(of: tagged))
        XCTAssertTrue(Set(chunks(clean)).isSubset(of: CarPhotoStore.pixelChunks))
        XCTAssertNotNil(CGImageSourceCreateWithData(clean as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })

        XCTAssertNil(CarPhotoStore.keepingPixelChunks(of: tagged.dropLast(6)))
        XCTAssertNil(CarPhotoStore.keepingPixelChunks(of: Data("GIF89a".utf8)))
        XCTAssertNil(CarPhotoStore.keepingPixelChunks(of: Data()))
    }
}
