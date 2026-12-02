//
//  CarCamera.swift
//  ClearDrive
//
//  The camera behind the car photo. Flash and torch stay off, nothing is written to the photo
//  library, and no location is asked for or recorded.
//

@preconcurrency import AVFoundation
import SwiftUI
import UIKit

/// Whether a picture can be taken now.
enum CarCameraAccess: Equatable {
    case ready, notAsked, denied, restricted, noCamera
}

/// A camera the flow can drive. The demo and tests supply their own.
protocol CarCameraSource: AnyObject {
    var access: CarCameraAccess { get }
    func requestAccess() async -> CarCameraAccess
    /// True while the camera has stopped, such as during a call.
    var isPaused: Bool { get }
    /// Starts the picture. Throws when the camera cannot be set up.
    func start() async throws
    func stop()
    /// One picture, upright.
    func capture() async throws -> CGImage
    func preview() -> AnyView
}

enum CarCameraError: Error { case cannotStart, cannotCapture }

@Observable
final class SystemCarCamera: CarCameraSource {
    private(set) var isPaused = false

    @ObservationIgnored private let worker = CaptureWorker()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var rotation: AVCaptureDevice.RotationCoordinator?
    @ObservationIgnored private var rotationWatch: NSKeyValueObservation?

    // Swift's isolated deinit aborts in the iOS 26.2 runtime (TaskLocal::StopLookupScope).
    nonisolated deinit {}

    private static var device: AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
    }

    var access: CarCameraAccess {
        guard Self.device != nil else { return .noCamera }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .ready
        case .notDetermined: return .notAsked
        case .restricted: return .restricted
        case .denied: return .denied
        @unknown default: return .denied
        }
    }

    func requestAccess() async -> CarCameraAccess {
        if access == .notAsked { _ = await AVCaptureDevice.requestAccess(for: .video) }
        return access
    }

    func start() async throws {
        guard access == .ready, let device = Self.device else { throw CarCameraError.cannotStart }
        watchInterruptions()
        try await worker.start(with: device)
        isPaused = false
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        rotationWatch = nil
        rotation = nil
        worker.stop()
    }

    func capture() async throws -> CGImage {
        let data = try await worker.capture(angle: rotation?.videoRotationAngleForHorizonLevelCapture ?? 90)
        return try await CarPhotoInput.load(data)
    }

    func preview() -> AnyView {
        AnyView(CameraPreview(session: worker.session) { [weak self] layer in self?.level(layer) })
    }

    /// Keeps the preview upright when the phone is turned.
    private func level(_ layer: AVCaptureVideoPreviewLayer) {
        guard rotation?.previewLayer !== layer, let device = Self.device else { return }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: layer)
        rotation = coordinator
        rotationWatch = coordinator.observe(
            \.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]
        ) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.turnPreview() }
        }
    }

    private func turnPreview() {
        guard let rotation, let layer = rotation.previewLayer as? AVCaptureVideoPreviewLayer,
              let connection = layer.connection else { return }
        let angle = rotation.videoRotationAngleForHorizonLevelPreview
        if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
    }

    private func watchInterruptions() {
        guard observers.isEmpty else { return }
        func watch(_ name: Notification.Name, _ paused: Bool) {
            observers.append(NotificationCenter.default.addObserver(
                forName: name, object: worker.session, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.isPaused = paused }
            })
        }
        watch(AVCaptureSession.wasInterruptedNotification, true)
        watch(AVCaptureSession.interruptionEndedNotification, false)
        watch(AVCaptureSession.runtimeErrorNotification, true)
        watch(AVCaptureSession.didStartRunningNotification, false)
    }
}

/// Owns the session. Every change to it happens on one queue, as AVFoundation requires.
nonisolated private final class CaptureWorker: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "com.cleardriveapp.carphoto.camera")
    private var isConfigured = false
    private var waiting: CheckedContinuation<Data, any Error>?

    func start(with device: AVCaptureDevice) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            queue.async {
                do {
                    if !self.isConfigured { try self.configure(with: device) }
                    if !self.session.isRunning { self.session.startRunning() }
                    done.resume()
                } catch {
                    done.resume(throwing: error)
                }
            }
        }
    }

    func stop() {
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
            self.finish(.failure(CarCameraError.cannotCapture))
        }
    }

    func capture(angle: CGFloat) async throws -> Data {
        try await withCheckedThrowingContinuation { done in
            queue.async {
                guard self.session.isRunning, self.waiting == nil,
                      let connection = self.output.connection(with: .video), connection.isActive else {
                    done.resume(throwing: CarCameraError.cannotCapture)
                    return
                }
                if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
                let settings = AVCapturePhotoSettings()
                if self.output.supportedFlashModes.contains(.off) { settings.flashMode = .off }
                self.waiting = done
                self.output.capturePhoto(with: settings, delegate: self)
            }
        }
    }

    private func configure(with device: AVCaptureDevice) throws {
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        if session.inputs.isEmpty {
            guard session.canAddInput(input) else { throw CarCameraError.cannotStart }
            session.addInput(input)
        }
        if session.outputs.isEmpty {
            guard session.canAddOutput(output) else { throw CarCameraError.cannotStart }
            session.addOutput(output)
        }
        isConfigured = true
    }

    private func finish(_ result: Result<Data, any Error>) {
        waiting?.resume(with: result)
        waiting = nil
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
        let data = error == nil ? photo.fileDataRepresentation() : nil
        queue.async {
            self.finish(data.map { .success($0) } ?? .failure(CarCameraError.cannotCapture))
        }
    }
}

private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let onLayer: (AVCaptureVideoPreviewLayer) -> Void

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.previewLayer?.session = session
        view.previewLayer?.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {
        if let layer = view.previewLayer { onLayer(layer) }
    }
}
