import XCTest
@testable import ClearDrive

final class ModelNamesTests: XCTestCase {
    private func others(_ make: String, _ model: String) -> [String] { ModelNames.alternatives(make: make, model: model) }

    func testTheBundledFamiliesLoad() { XCTAssertFalse(ModelNames.families.isEmpty) }

    func testAModelNumberAsksForItsFamily() {
        XCTAssertEqual(others("BMW", "550i").first, "5 Series")
        XCTAssertEqual(others("bmw", "550i xDrive").first, "5 Series")
        XCTAssertEqual(others("BMW", "M235i").first, "2 Series")
        XCTAssertEqual(others("Mercedes-Benz", "C300").first, "C-Class")
        XCTAssertEqual(others("Mercedes", "GLE 350").first, "GLE-Class")
        XCTAssertEqual(others("Mercedes-Benz", "AMG C 63").first, "C-Class")
        XCTAssertEqual(others("Mercedes-Benz", "ML350").first, "M-Class")
        XCTAssertEqual(others("toyota", "landcruiser").first, "Land Cruiser")
    }

    func testSpellingsOfTheSameName() {
        XCTAssertEqual(others("Ford", "F150").first, "F-150")
        XCTAssertEqual(others("Lexus", "ES350").first, "ES 350")
        XCTAssertEqual(others("Mazda", "Mazda3").first, "3")
        XCTAssertEqual(others("Mazda", "CX5").first, "CX-5")
        XCTAssertEqual(others("BMW", "5-Series").first, "5 Series")
    }

    func testOtherCarsAreNotMovedIntoAFamily() {
        XCTAssertFalse(others("BMW", "M5").contains("5 Series"))
        XCTAssertFalse(others("BMW", "X5").contains("5 Series"))
        XCTAssertFalse(others("Audi", "550i").contains("5 Series"))
        XCTAssertTrue(others("Honda", "Accord").isEmpty)
    }

    func testNeverTheTypedNameNorTooMany() {
        for (make, model) in [("BMW", "550i"), ("Mazda", "Mazda3"), ("Ford", "F-150"), ("", ""), ("BMW", "BMW"), ("Kia", "!!")] {
            let found = others(make, model)
            XCTAssertLessThanOrEqual(found.count, ModelNames.limit)
            XCTAssertFalse(found.contains(model))
        }
    }
}
