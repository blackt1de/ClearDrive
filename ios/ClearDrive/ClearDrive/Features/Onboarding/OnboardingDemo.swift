//
//  OnboardingDemo.swift
//  ClearDrive
//
//  Debug builds only. `-featureDemo welcome|port|bluetooth|allowed|denied|off|restricted|ready|
//  sample|sampleAdvanced|compare|compareRefused|compareMissing` opens that screen in its own window,
//  with a stand-in for Bluetooth.
//

#if DEBUG
import SwiftUI

@objc(CDOnboardingDemo)
final class OnboardingDemo: NSObject {
    private static var window: UIWindow?

    @objc static func show(in scene: UIWindowScene) {
        guard window == nil, let name = UserDefaults.standard.string(forKey: "featureDemo") else { return }
        scene.windows.forEach { $0.rootViewController = UIViewController() }
        let demo = UIWindow(windowScene: scene)
        demo.rootViewController = UIHostingController(rootView: OnboardingDemoRoot(name: name))
        demo.windowLevel = .normal + 1
        demo.makeKeyAndVisible()
        window = demo
    }
}

final class FakeBluetoothPermission: BluetoothPermitting {
    var current: BluetoothAccess
    let answer: BluetoothAccess
    private(set) var asked = 0

    init(_ current: BluetoothAccess, answer: BluetoothAccess = .allowed) {
        self.current = current
        self.answer = answer
    }

    nonisolated deinit {}

    func ask() async -> BluetoothAccess {
        asked += 1
        try? await Task.sleep(for: .milliseconds(250))
        current = answer
        return answer
    }
}

private struct OnboardingDemoRoot: View {
    let name: String
    @State private var ended: OnboardingModel.Outcome?

    var body: some View {
        switch name {
        case "sample": SampleCarView()
        case "sampleAdvanced":
            if let car = try? SampleCar.load() {
                SampleAdvancedView(car: car, page: UserDefaults.standard.string(forKey: "featurePage").flatMap(SampleAdvancedView.Page.init) ?? .readings)
            }
        case "compare": CompareScansView(CompareFixtures.then, CompareFixtures.now)
        case "compareMissing": CompareScansView(CompareFixtures.unread, CompareFixtures.then)
        case "compareRefused": CompareScansView(CompareFixtures.then, CompareFixtures.other)
        default: onboarding
        }
    }

    @ViewBuilder
    private var onboarding: some View {
        if let ended {
            Text("Finished: \(String(describing: ended))")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.page.ignoresSafeArea())
                .featureDark()
                .accessibilityIdentifier("demo.ended")
        } else {
            OnboardingView(permission: FakeBluetoothPermission(access, answer: access == .denied ? .denied : .allowed),
                           gate: OnboardingGate(defaults: UserDefaults(suiteName: "OnboardingDemo")!), startingAt: page) { outcome in
                withAnimation(Motion.fade) { ended = outcome }
            }
        }
    }

    private var access: BluetoothAccess {
        switch name {
        case "allowed": .allowed
        case "denied": .denied
        case "off": .off
        case "restricted": .restricted
        default: .notAsked
        }
    }

    private var page: OnboardingModel.Page {
        switch name {
        case "port": .port
        case "bluetooth", "allowed", "denied", "off", "restricted": .bluetooth
        case "ready": .ready
        default: .welcome
        }
    }
}

/// Synthetic scans, marked as test data.
enum CompareFixtures {
    static let vehicle = VehicleInfo(year: "2014", make: "Toyota", model: "Land Cruiser")

    static func make(_ rating: SafetyRating, _ codes: [(String, String)], day: Double, vehicle: VehicleInfo = vehicle) -> ScanResult {
        var scan = ScanResult(vehicle: vehicle, codes: codes.map { DTCCode(code: $0.0, description: $0.1, severity: nil) },
                              safetyRating: rating, timestamp: Date(timeIntervalSince1970: 1_795_000_000 + day * 86_400))
        scan.obdSource = "Synthetic fixture"
        scan.isSynthetic = true
        return scan
    }

    static let then: ScanResult = {
        var scan = make(.critical, [("P0420", "Catalyst System Efficiency Below Threshold (Bank 1)"), ("P0300", "Random/Multiple Cylinder Misfire Detected")], day: 0)
        scan.rpm = 690
        scan.speed = 0
        scan.mileage = 84_210
        return scan
    }()

    static let now: ScanResult = {
        var scan = make(.caution, [("P0420", "Catalyst System Efficiency Below Threshold (Bank 1)"), ("P0171", "System Too Lean (Bank 1)")], day: 12)
        scan.rpm = 712
        scan.speed = 0
        scan.coolantTemp = 189
        scan.mileage = 84_655
        return scan
    }()

    static let unread = make(.insufficientData, [], day: 14)
    static let other = make(.safe, [], day: 15, vehicle: VehicleInfo(year: "2004", make: "Volvo", model: "V70"))
}
#endif
