//
//  CarPhotoDemo.swift
//  ClearDrive
//
//  Debug builds only. `-carPhotoDemo` opens the car photo flow with a generated stand-in instead
//  of a camera. A state after it opens that step: intro, camera, paused, denied, restricted,
//  noCamera, working, review, or a failure's name such as tooDark.
//

#if DEBUG
import SwiftUI
import UIKit

@objc(CDCarPhotoDemo)
final class CarPhotoDemo: NSObject {
    private static var window: UIWindow?

    /// Called by CarPhotoDemoLaunch.m when the app's scene first becomes active. Uses its own
    /// window, and empties the app's so nothing behind it runs.
    @objc static func show(in scene: UIWindowScene) {
        guard window == nil else { return }
        scene.windows.forEach { $0.rootViewController = UIViewController() }
        let demo = UIWindow(windowScene: scene)
        demo.rootViewController = UIHostingController(rootView: DemoRoot(state: state))
        demo.windowLevel = .normal + 1
        demo.makeKeyAndVisible()
        window = demo
    }

    private static var state: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let flag = arguments.firstIndex(of: "-carPhotoDemo"), flag + 1 < arguments.count,
              !arguments[flag + 1].hasPrefix("-") else { return nil }
        return arguments[flag + 1]
    }
}

private struct DemoRoot: View {
    let state: String?
    @State private var outcome: String?
    @State private var saved: UIImage?

    private let id = UUID()
    private let store = CarPhotoStore(directory: .temporaryDirectory.appending(path: "CarPhotoDemo-\(UUID().uuidString)"))

    var body: some View {
        if let outcome {
            VStack(spacing: 16) {
                Text(outcome).font(.headline)
                if let saved { Image(uiImage: saved).resizable().scaledToFit() }
            }
        } else if let model {
            CarPhotoFlow(model: model, carName: "STAND-IN") { result in
                Task {
                    saved = await store.image(for: id)
                    outcome = result == .saved ? "Saved and read back" : "Skipped"
                }
            }
        }
    }

    private var model: CarPhotoModel? {
        let camera = StandInCamera(access: ["denied": .denied, "restricted": .restricted, "noCamera": .noCamera][state ?? ""] ?? .ready,
                                   isPaused: state == "paused")
        let segmenter = StandInSegmenter(isSlow: state == "working")
        func make(_ phase: CarPhotoModel.Phase) -> CarPhotoModel {
            CarPhotoModel(vehicleID: id, camera: camera, segmenter: segmenter, store: store, startingAt: phase)
        }
        switch state {
        case "camera", "paused": return make(.camera)
        case "denied", "restricted", "noCamera": return make(.blocked(camera.access))
        case "working", "review":
            let model = make(.intro)
            if let image = try? StandIn.picture() {
                model.process(CarPhotoInput.cropToViewfinder(image, aspect: CarPhotoGuide.aspect), from: .camera)
            }
            return model
        case let name?:
            guard let error = CarCutoutError(rawValue: name) else { return make(.intro) }
            return failing(error, make(.intro))
        case nil: return make(.intro)
        }
    }

    private func failing(_ error: CarCutoutError, _ model: CarPhotoModel) -> CarPhotoModel {
        let failing = CarPhotoModel(vehicleID: id, camera: model.camera, segmenter: StandInSegmenter(error: error), store: store)
        if let image = try? StandIn.picture() {
            failing.process(CarPhotoInput.cropToViewfinder(image, aspect: CarPhotoGuide.aspect), from: .camera)
        }
        return failing
    }
}

/// A plain labeled slab on a plain ground. It stands in for a photograph and looks like one of
/// nothing.
private nonisolated enum StandIn {
    static let size = CGSize(width: 3024, height: 4032)
    static let subject = CGRect(x: 300, y: 1560, width: 2400, height: 930)

    static func picture() throws -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(white: 0.72, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 0.45, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: subject.maxY - 220, width: size.width, height: size.height))
            UIColor(white: 0.9, alpha: 1).setFill()
            UIBezierPath(roundedRect: subject, cornerRadius: 200).fill()
            let words = NSAttributedString(string: "STAND-IN", attributes: [
                .font: UIFont.systemFont(ofSize: 360, weight: .heavy), .foregroundColor: UIColor(white: 0.15, alpha: 1)
            ])
            let box = words.size()
            words.draw(at: CGPoint(x: subject.midX - box.width / 2, y: subject.midY - box.height / 2))
        }
        guard let picture = image.cgImage else { throw CarCutoutError.unreadable }
        return picture
    }
}

@Observable
private final class StandInCamera: CarCameraSource {
    let access: CarCameraAccess
    let isPaused: Bool

    init(access: CarCameraAccess, isPaused: Bool) {
        self.access = access
        self.isPaused = isPaused
    }

    nonisolated deinit {}

    func requestAccess() async -> CarCameraAccess { access }
    func start() async throws {}
    func stop() {}
    func capture() async throws -> CGImage { try StandIn.picture() }

    func preview() -> AnyView {
        guard let image = try? StandIn.picture() else { return AnyView(Palette.shadow) }
        return AnyView(Image(uiImage: UIImage(cgImage: image)).resizable().scaledToFill())
    }
}

/// Cuts out the slab, whose place is known, or fails on request.
private nonisolated struct StandInSegmenter: ForegroundSegmenting {
    var isSlow = false
    var error: CarCutoutError?

    func segment(_ image: CGImage) throws -> any SegmentedImage {
        if let error { throw error }
        if isSlow { Thread.sleep(forTimeInterval: 60) }
        return Cut(width: image.width, height: image.height)
    }

    private struct Cut: SegmentedImage {
        let width: Int
        let height: Int

        private var slab: CGPath {
            let moved = StandIn.subject.offsetBy(dx: -(StandIn.size.width - CGFloat(width)) / 2,
                                                 dy: -(StandIn.size.height - CGFloat(height)) / 2)
            return CGPath(roundedRect: moved, cornerWidth: 200, cornerHeight: 200, transform: nil)
        }

        var instances: InstanceMap {
            let box = slab.boundingBox
            let w = width / 16, h = height / 16
            return InstanceMap(width: w, height: h, labels: (0..<w * h).map {
                box.contains(CGPoint(x: ($0 % w) * 16, y: ($0 / w) * 16)) ? 1 : 0
            })
        }

        func mask(for label: Int) throws -> AlphaMask {
            let drawn = try CarPhotoBitmap.render(width: width, height: height) { context in
                context.translateBy(x: 0, y: CGFloat(height))
                context.scaleBy(x: 1, y: -1)
                context.addPath(slab)
                context.setFillColor(gray: 1, alpha: 1)
                context.fillPath()
            }
            let pixels = try CarPhotoBitmap.pixels(of: drawn)
            return AlphaMask(width: width, height: height,
                             values: stride(from: 3, to: pixels.count, by: 4).map { pixels[$0] })
        }
    }
}
#endif
