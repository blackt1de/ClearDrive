//
//  ResultFixtures.swift
//  ClearDrive
//
//  DEBUG only. Launch with `-resultsFixture` and one of `ResultFixtures.names` to open
//  the results screen on fixed data, with no server or adapter.
//  `-resultsPhoto path` gives the scan that photo, `-resultsOwnerPhoto path` saves that cut-out
//  as the owner's, `-resultsNoVehicle YES` leaves the car unsaved, `-resultsInSheet YES` presents
//  the screen as the app does.
//

#if DEBUG
import SwiftUI
import UIKit

/// The results screen on a fixture, with its own vehicles, scans and photos.
struct ResultFixtureRoot: View {
    let result: ScanResult
    @StateObject private var api = APIClient()
    @StateObject private var vehicles: VehicleStore
    @State private var isShown = true
    private let photos: CarPhotoStore

    init(result: ScanResult) {
        var result = result
        if let path = UserDefaults.standard.string(forKey: "resultsPhoto") {
            result.vehicleImageURL = URL(filePath: path).absoluteString
        }
        self.result = result
        let folder = URL.temporaryDirectory.appending(path: "ResultFixturePhotos", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: folder)
        photos = CarPhotoStore(directory: folder)
        let defaults = UserDefaults(suiteName: "ResultFixtures")!
        defaults.removePersistentDomain(forName: "ResultFixtures")
        let store = VehicleStore(defaults: defaults, photos: photos)
        if !UserDefaults.standard.bool(forKey: "resultsNoVehicle") {
            store.saveVehicle(result.vehicle, scanResult: result)
        }
        // The clear scan has an earlier one to be set against.
        if UserDefaults.standard.string(forKey: "resultsFixture") == "ok" {
            var earlier = ScanResult(vehicle: result.vehicle, codes: [DTCCode(code: "P0456", description: "", severity: nil)],
                                     safetyRating: .caution, timestamp: result.timestamp.addingTimeInterval(-9 * 86_400))
            earlier.isSynthetic = result.isSynthetic; earlier.obdSource = result.obdSource
            store.addScanResult(earlier)
        }
        if let path = UserDefaults.standard.string(forKey: "resultsOwnerPhoto"), let id = store.savedVehicles.first?.id,
           let cut = UIImage(contentsOfFile: path)?.cgImage, let finished = try? CarPhotoNormalizer.normalize(cut),
           let data = try? CarPhotoStore.png(from: finished.image) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: photos.file(for: id))
        }
        _vehicles = StateObject(wrappedValue: store)
    }

    var body: some View {
        Group {
            if UserDefaults.standard.bool(forKey: "resultsInSheet") {
                Color(.systemBackground).sheet(isPresented: $isShown) { results }
            } else {
                results
            }
        }
        .overlay(alignment: .bottomLeading) {
            if UserDefaults.standard.bool(forKey: "resultsHitches") { HitchMark() }
        }
        .modifier(HitchLog(from: 5.4, length: 8.4))
    }

    private var results: some View {
        ResultsView(result: result, onScanAgain: {}, photos: photos)
            .environmentObject(api)
            .environmentObject(vehicles)
    }
}

enum ResultFixtures {
    static let names = ["stop", "stop-a4", "caution-a4", "insufficient-a4", "no-logo", "caution", "ok", "insufficient", "old",
                        "photo", "photo-margins", "photo-bad", "ok-service", "photo-tall", "photo-long", "everything"]

    static var requested: ScanResult? {
        UserDefaults.standard.string(forKey: "resultsFixture").flatMap { make($0) }
    }

    static func make(_ name: String) -> ScanResult? {
        switch name {
        case "stop": return faulted(silverado, .critical)
        case "stop-a4":
            var result = faulted(a4, .critical)
            result.scanId = nil
            return result
        case "caution-a4": return variant(a4, .caution, "Medium Urgency - Schedule Service Soon")
        case "insufficient-a4": return variant(a4, .insufficientData, "Could Not Be Determined")
        case "no-logo": return variant(VehicleInfo(year: "2016", make: "Buick", model: "Enclave"), .caution, "Medium Urgency - Schedule Service Soon")
        case "caution": return variant(silverado, .caution, "Medium Urgency - Schedule Service Soon")
        case "ok": return clear
        case "insufficient": return variant(silverado, .insufficientData, "Could Not Be Determined")
        case "old": return old
        case "photo": return standInPhoto(named: "stand-in-photo", canvas: CGSize(width: 900, height: 420), car: CGRect(x: 60, y: 60, width: 780, height: 340))
        case "photo-margins": return standInPhoto(named: "stand-in-margins", canvas: CGSize(width: 1400, height: 1000), car: CGRect(x: 520, y: 120, width: 780, height: 340))
        case "photo-bad": return standInPhoto(named: "stand-in-small", canvas: CGSize(width: 300, height: 200), car: CGRect(x: 10, y: 10, width: 280, height: 180))
        case "ok-service":
            var result = clear
            result.serviceRecommendations = "- Oil type: follow the owner's manual\n- Check the air filter at the next service"
            result.knownIssues = "No verified issue history was available for this vehicle."
            return result
        case "photo-tall": return standInPhoto(named: "stand-in-tall", canvas: CGSize(width: 900, height: 620), car: CGRect(x: 60, y: 60, width: 780, height: 450))
        case "photo-long":
            var result = everything
            result.vehicleImageURL = photoURL(named: "stand-in-long", canvas: CGSize(width: 900, height: 420), car: CGRect(x: 60, y: 60, width: 780, height: 340))
            return result
        case "everything": return everything
        default: return nil
        }
    }

    static let source = "Synthetic fixture"

    // The cars. What a fixture says about a car comes from here and nowhere else; a detail
    // that is not set is shown as unavailable.
    private static var silverado: VehicleInfo {
        var vehicle = VehicleInfo(year: "2014", make: "Chevrolet", model: "Silverado 1500 LT")
        vehicle.engine = "5.3L V8"; vehicle.driveType = "4WD"; vehicle.fuelType = "Gasoline"; vehicle.transmission = "6-Speed Automatic"
        vehicle.bodyStyle = "Pickup"
        return vehicle
    }

    private static var a4: VehicleInfo {
        var vehicle = VehicleInfo(year: "2025", make: "Audi", model: "A4 Prestige")
        vehicle.engine = "2.0L I4 Turbo"
        vehicle.bodyStyle = "Sedan/Saloon"
        return vehicle
    }

    /// A scan of `vehicle` with nothing in it yet but the car's own details, marked synthetic.
    private static func scan(_ vehicle: VehicleInfo, _ rating: SafetyRating, codes: [DTCCode] = faultCodes,
                             at time: TimeInterval = 1_796_096_271) -> ScanResult {
        var result = ScanResult(vehicle: vehicle, codes: codes, safetyRating: rating, timestamp: Date(timeIntervalSince1970: time))
        result.engine = vehicle.engine; result.drive = vehicle.driveType
        result.fuelType = vehicle.fuelType; result.transmission = vehicle.transmission
        result.obdSource = source
        result.isSynthetic = true
        return result
    }

    private static let faultCodes = [DTCCode(code: "P0420", description: "", severity: nil),
                                     DTCCode(code: "P0300", description: "", severity: nil)]

    private static func summary(_ vehicle: VehicleInfo) -> String {
        "Your \(vehicle.displayName) is showing code P0420. This means the catalytic converter is not working as well as it should, which can happen if the engine is misfiring. The vehicle's own readings show that the misfire happened at 1640 RPM and 72% engine load with coolant at 188°F, which is fully warm."
    }

    private static let symptoms = "1. The check engine light is on - This is a warning from the car's computer that something is wrong.\n2. Reduced engine performance - The engine may feel weaker or less responsive than usual.\n3. Increased fuel consumption - The engine may use more fuel than normal because it is not running efficiently."

    private static let definitions = [
        CodeDefinition(code: "P0420", description: "Catalyst System Efficiency Below Threshold (Bank 1)", tier: "standardized_unverified", source: "SAE J2012", caveat: nil),
        CodeDefinition(code: "P0300", description: "Random/Multiple Cylinder Misfire Detected", tier: "standardized_unverified", source: "SAE J2012", caveat: nil)
    ]

    private static let notAssessed = [NotAssessedItem(rule: "fuel_trim", reason: "Fuel trims were not reported, so a lean or rich mixture could not be checked.", missing: ["short-term trim", "long-term trim"])]

    /// The full report of a misfire and a failing converter, written for `vehicle`.
    private static func faulted(_ vehicle: VehicleInfo, _ rating: SafetyRating) -> ScanResult {
        var result = scan(vehicle, rating)
        result.safetyMeaning = "High Urgency - Immediate Attention Required"
        result.dontPanic = summary(vehicle)
        result.likelyCauses = "1. Something all cylinders share, such as ignition or fuel supply.\n2. The converter is past its limit."
        result.symptoms = symptoms
        result.ifIgnored = "- In the next few days/weeks, the catalytic converter could fail completely.\n- Long-term, the engine could suffer more damage from unburned fuel and misfires.\n- There is a safety concern if the engine misfires while driving."
        result.quickChecks = "- Check fuel pressure under load\n- Inspect ignition components as a set\n- Check for a vacuum leak affecting all cylinders"
        result.recommendedChecks = ["Check fuel pressure under load", "Inspect ignition components as a set", "Check for a vacuum leak affecting all cylinders", "Repair the upstream fault first, clear the codes, then drive a full drive cycle and rescan"]
        result.diyFix = "This repair is NOT recommended for DIY because it involves complex systems like the ignition and fuel supply. A professional mechanic should handle this."
        result.urgency = "Have it towed to a mechanic today."
        result.repairCost = "- Parts: $500 - $1500\n- Labor: $300 - $800\n- Total at independent shop: $800 - $2300\n- Total at dealer: $1000 - $3000 (dealers charge more)"
        result.knownIssues = "No verified issue history was available for this vehicle."
        result.ownerReports = "No owner-reported history was retrieved for this vehicle."
        result.rpm = 690; result.speed = 0; result.coolantTemp = 189
        result.codeDefinitions = definitions
        result.differential = [
            DiagnosticCause(rule: "misfire_random", conclusion: "The misfire moves between cylinders, which points at something all cylinders share rather than a single failed part.", confidence: "moderate", basis: "shop_convention", evidence: [DiagnosticEvidence(pointer: "freeze_frames[0]", restatement: "the misfire was recorded at 1640 RPM and 72% engine load with coolant at 188°F")], nextChecks: ["Check fuel pressure under load"]),
            DiagnosticCause(rule: "catalyst_limit", conclusion: "The converter is well past its limit, not borderline.", confidence: "high", basis: "manufacturer_limit", evidence: [DiagnosticEvidence(pointer: "mode06[0]", restatement: "the catalyst monitor measured 1.34 against a manufacturer limit of 0.75")], nextChecks: ["Get a replacement quote; confirm no upstream fault remains"])
        ]
        result.notAssessed = notAssessed
        return result
    }

    /// A shorter report of the same codes, written for `vehicle`.
    private static func variant(_ vehicle: VehicleInfo, _ rating: SafetyRating, _ meaning: String) -> ScanResult {
        var result = scan(vehicle, rating)
        result.safetyMeaning = meaning
        result.dontPanic = summary(vehicle); result.symptoms = symptoms; result.urgency = "Schedule service within 1-2 weeks."
        result.codeDefinitions = definitions; result.scanId = 1
        result.codeDefinitions[1] = CodeDefinition(code: "P0300", description: "Powertrain code set by the manufacturer", tier: "structural_only", source: "Code structure", caveat: "The manufacturer's definition is not in our tables.")
        result.notAssessed = notAssessed
        return result
    }

    private static var clear: ScanResult {
        var result = scan(a4, .safe, codes: [], at: 1_796_096_391)
        result.safetyMeaning = "Low Urgency - Safe to Drive"
        result.dontPanic = "No trouble codes are stored, and no reading crossed a limit."
        result.isTurbo = true; result.rpm = 836; result.speed = 0; result.coolantTemp = 193
        return result
    }

    /// The clear scan with a STAND-IN photo: a labelled block drawn here and saved to the
    /// temporary folder. It is not a photograph of the car and is never shipped. `car` is where
    /// the block sits in the canvas, so different margins can be compared.
    private static func standInPhoto(named name: String, canvas: CGSize, car: CGRect) -> ScanResult {
        var result = clear
        result.vehicleImageURL = photoURL(named: name, canvas: canvas, car: car)
        return result
    }

    private static func photoURL(named name: String, canvas: CGSize, car: CGRect) -> String {
        let format = UIGraphicsImageRendererFormat(); format.opaque = false; format.scale = 1
        let image = UIGraphicsImageRenderer(size: canvas, format: format).image { context in
            UIColor(white: 0.82, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: car)
            let text = "STAND-IN PHOTO" as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: car.width * 0.075, weight: .heavy), .foregroundColor: UIColor.black]
            let bounds = text.size(withAttributes: attributes)
            text.draw(at: CGPoint(x: car.midX - bounds.width / 2, y: car.midY - bounds.height / 2), withAttributes: attributes)
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).png")
        try? image.pngData()?.write(to: file)
        return file.absoluteString
    }

    /// Every field filled, with long text, to check that all of it is reachable and fits.
    private static var everything: ScanResult {
        var vehicle = VehicleInfo(year: "2019", make: "Mercedes-Benz", model: "Sprinter 3500 Cargo Van High Roof")
        vehicle.trim = "Extended"
        vehicle.vin = "FIXTUREVIN0000000"
        vehicle.engine = "3.0L V6 Turbo"
        var result = faulted(vehicle, .caution)
        result.safetyMeaning = "Medium Urgency - Schedule Service Soon"
        result.quickChecks = result.quickChecks! + "\n- Look for a loose gas cap"
        result.serviceRecommendations = "- Oil type: follow the owner's manual\n- Check the air filter at the next service"
        result.urgency = "Book a visit with a mechanic within one to two weeks. Short local trips are fine in the meantime, but avoid towing, long motorway drives and heavy loads until the misfire has been found and repaired."
        result.codeStatus = [CodeStatusNote(rule: "pending_code", conclusion: "P0300 is pending, so it has not yet been confirmed on a second drive.")]
        result.capabilityLimitations = ["This vehicle did not report its permanent codes."]
        result.isTurbo = true; result.mileage = 84_210
        result.rpm = 720; result.coolantTemp = nil
        result.dataSources = ["NHTSA", "SAE J2012"]; result.scanId = 42
        return result
    }

    /// A scan saved before evidence, definitions and meanings existed.
    private static var old: ScanResult {
        scan(VehicleInfo(year: "2012", make: "Honda", model: "Accord"), .caution,
             codes: [DTCCode(code: "P0171", description: "System Too Lean (Bank 1)", severity: "CAUTION")], at: 1_770_000_000)
    }
}
#endif
