//
//  VINCamera.swift
//  ClearDrive
//
//  The live camera for reading a VIN. Frames are read on the phone and thrown away. Nothing is
//  saved to the photo library, no flash, no location, and nothing leaves the device.
//

@preconcurrency import AVFoundation
import SwiftUI
import UIKit

enum VINCameraAccess: Equatable {
    case ready, notAsked, denied, restricted, noCamera
}

@Observable
final class VINCamera {
    private(set) var isRunning = false
    /// Set whenever a frame has been read. Lines are the reader's readings, best first.
    var onLines: (([String]) -> Void)?

    @ObservationIgnored private let worker = VINCaptureWorker()
    @ObservationIgnored private var rotation: AVCaptureDevice.RotationCoordinator?
    @ObservationIgnored private var rotationWatch: NSKeyValueObservation?

    // Swift's isolated deinit aborts in the iOS 26.2 runtime (TaskLocal::StopLookupScope).
    nonisolated deinit {}

    private static var device: AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
    }

    var access: VINCameraAccess {
        guard Self.device != nil else { return .noCamera }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .ready
        case .notDetermined: return .notAsked
        case .restricted: return .restricted
        case .denied: return .denied
        @unknown default: return .denied
        }
    }

    func requestAccess() async -> VINCameraAccess {
        if access == .notAsked { _ = await AVCaptureDevice.requestAccess(for: .video) }
        return access
    }

    func start() async {
        guard access == .ready, let device = Self.device else { return }
        worker.onLines = { [weak self] lines in
            Task { @MainActor [weak self] in self?.onLines?(lines) }
        }
        do {
            try await worker.start(with: device)
            isRunning = true
        } catch {
            isRunning = false
        }
    }

    func stop() {
        rotationWatch = nil
        rotation = nil
        worker.stop()
        isRunning = false
    }

    func preview() -> some View {
        VINCameraPreview(session: worker.session) { [weak self] layer in self?.level(layer) }
    }

    /// Keeps the picture the reader sees upright when the phone is turned.
    private func level(_ layer: AVCaptureVideoPreviewLayer) {
        guard rotation?.previewLayer !== layer, let device = Self.device else { return }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: layer)
        rotation = coordinator
        rotationWatch = coordinator.observe(
            \.videoRotationAngleForHorizonLevelCapture, options: [.initial, .new]
        ) { [weak self] coordinator, _ in
            self?.worker.setAngle(coordinator.videoRotationAngleForHorizonLevelCapture)
        }
    }
}

/// Owns the session. Every change to it happens on one queue, as AVFoundation requires.
nonisolated private final class VINCaptureWorker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    var onLines: (@Sendable ([String]) -> Void)?

    private let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "com.cleardriveapp.vinscan.camera")
    private var isConfigured = false
    private var lastRead = Date.distantPast
    private var angle: CGFloat = 90

    func setAngle(_ value: CGFloat) {
        queue.async {
            self.angle = value
            if let connection = self.output.connection(with: .video), connection.isVideoRotationAngleSupported(value) {
                connection.videoRotationAngle = value
            }
        }
    }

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
        }
    }

    private func configure(with device: AVCaptureDevice) throws {
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = session.canSetSessionPreset(.hd1920x1080) ? .hd1920x1080 : .high
        guard session.canAddInput(input) else { throw CocoaError(.featureUnsupported) }
        session.addInput(input)
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { throw CocoaError(.featureUnsupported) }
        session.addOutput(output)
        if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        isConfigured = true
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        // About two readings a second is enough to steady on a VIN and keeps the phone cool.
        guard Date().timeIntervalSince(lastRead) > 0.5, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastRead = Date()
        // The buffer is already turned upright by the connection's rotation angle.
        if let lines = try? VINTextRecognizer.lines(in: buffer, orientation: .up), !lines.isEmpty { onLines?(lines) }
    }
}

private struct VINCameraPreview: UIViewRepresentable {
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
        view.backgroundColor = UIColor(Palette.surface)
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {
        if let layer = view.previewLayer { onLayer(layer) }
    }
}
