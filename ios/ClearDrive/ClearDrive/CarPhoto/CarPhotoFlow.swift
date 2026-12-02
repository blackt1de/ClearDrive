//
//  CarPhotoFlow.swift
//  ClearDrive
//
//  Adding a car's picture, start to finish. Present it full screen. It can be left at any step.
//

import PhotosUI
import SwiftUI

extension EnvironmentValues {
    /// Told where the review step's picture is on the screen, so it can be carried from there.
    @Entry var carPhotoReviewFrame: (CGRect) -> Void = { _ in }
}

struct CarPhotoFlow: View {
    enum Outcome { case saved, skipped }

    /// The car's name, shown on the review step. Nil leaves it out.
    let carName: String?
    let onFinish: (Outcome) -> Void

    @State private var model: CarPhotoModel
    @State private var chosen: PhotosPickerItem?
    @State private var showsPicker = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize

    init(vehicleID: UUID, carName: String? = nil, onFinish: @escaping (Outcome) -> Void) {
        self.init(model: CarPhotoModel(vehicleID: vehicleID), carName: carName, onFinish: onFinish)
    }

    init(model: CarPhotoModel, carName: String? = nil, onFinish: @escaping (Outcome) -> Void) {
        _model = State(initialValue: model)
        self.carName = carName
        self.onFinish = onFinish
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            step
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)
        }
        .background { background.ignoresSafeArea() }
        .graphite()
        .tint(Palette.link)
        .animation(reduceMotion ? Motion.fade : Motion.takePlace, value: model.phase)
        .photosPicker(isPresented: $showsPicker, selection: $chosen, matching: .images)
        .onChange(of: chosen) { _, item in
            guard let item else { return }
            chosen = nil
            model.usePicture { try await item.loadTransferable(type: Data.self) }
        }
        .onChange(of: model.phase) {
            AccessibilityNotification.ScreenChanged().post()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await returned() }
        }
        .onDisappear { model.close() }
        .interactiveDismissDisabled(model.isSaving)
        .accessibilityAction(.escape) { if !model.isSaving { onFinish(.skipped) } }
    }

    /// The car's own wall, and for the camera the deeper ground it is read against.
    @ViewBuilder private var background: some View {
        if model.phase == .camera { CarPhotoColors.panel } else { StudioWall(lightAt: 250) }
    }

    /// The same top as every page: the title on the margin, the way out on the right.
    private var topBar: some View {
        HStack(spacing: 8) {
            if !typeSize.isAccessibilitySize {
                Prose("Car photo", .verdict)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            TextLink("Not now", tone: Palette.ink) { onFinish(.skipped) }
                .disabled(model.isSaving)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .accessibilityHint("Leaves without adding a picture. You can add one later.")
                .accessibilityIdentifier("photo.close")
        }
        .padding(.horizontal, Measure.margin)
        .frame(minHeight: PageTopPlan.height)
    }

    @ViewBuilder
    private var step: some View {
        switch model.phase {
        case .intro: IntroStep(carName: carName, openCamera: openCamera, choose: choose)
        case .camera: CameraStep(model: model, choose: choose)
        case .blocked(let access): BlockedStep(access: access, carName: carName, choose: choose)
        case .working: WorkingStep(picture: model.picture)
        case .review(let photo):
            ReviewStep(photo: photo, carName: carName, source: model.source, isSaving: model.isSaving,
                       notice: model.notice, use: use, again: again)
        case .failed(let error):
            FailedStep(error: error, picture: model.picture, source: model.source, again: again, other: other)
        }
    }

    private func openCamera() { Task { await model.openCamera() } }
    private func choose() { showsPicker = true }
    private func again() { if model.source == .camera { openCamera() } else { choose() } }
    private func other() { if model.source == .camera { choose() } else { openCamera() } }

    private func use() {
        Task {
            if await model.save() { onFinish(.saved) }
        }
    }

    /// Coming back from Settings or another app.
    private func returned() async {
        switch model.phase {
        case .blocked where model.camera.access == .ready: await model.openCamera()
        case .camera: await model.startCamera()
        default: break
        }
    }
}

// MARK: - Layout shared by the page steps

/// What is looked at, then words and buttons under it. Nothing is in a box: the picture stands on
/// the wall. Buttons stay at the bottom until text is so large that they need to scroll with it.
private struct PageStep<Picture: View, Words: View, Actions: View>: View {
    @ViewBuilder var picture: Picture
    @ViewBuilder var words: Words
    @ViewBuilder var actions: Actions
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.foldGap) private var fold

    var body: some View {
        GeometryReader { proxy in
            let plan = WidePlan(proxy, isLargeText: typeSize.isAccessibilitySize, foldGap: fold)
            let scrollsActions = typeSize.isAccessibilitySize || plan.isWide || plan.isShort
            ScrollView {
                PaneLayout(plan: plan, top: plan.isWide ? 8 : 0, lead: 8, centers: plan.kind != .narrow) {
                    picture
                        .frame(maxWidth: plan.kind == .stacked ? (plan.primary.height - 24) * 1.35 : 640)
                        .frame(maxWidth: .infinity)
                        .modifier(StaysPut(plan: plan, rest: 8))
                        .pane(.primary)
                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 6) { words }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if scrollsActions { VStack(spacing: 4) { actions }.padding(.top, 24) }
                    }
                    .padding(.horizontal, Measure.margin)
                    .padding(.top, plan.kind == .beside ? 0 : 18)
                    .environment(\.readingWidth, plan.column - Measure.margin * 2)
                    .pane(.answer)
                }
                .coordinateSpace(.named(ResultSpace.content))
                .padding(.bottom, 16)
            }
            .coordinateSpace(.named(ResultSpace.page))
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !scrollsActions {
                    VStack(spacing: 4) { actions }
                        .padding(.horizontal, Measure.margin)
                        .padding(.vertical, 8)
                        .frame(maxWidth: Measure.column)
                        .frame(maxWidth: .infinity)
                        .background(CarPhotoColors.page.ignoresSafeArea())
                }
            }
        }
    }
}

private struct Headline: View {
    let text: String
    var body: some View {
        Prose(text, .name).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
    }
}

private struct Detail: View {
    let text: String
    var body: some View { Prose(text).foregroundStyle(CarPhotoColors.detail) }
}

private struct Notice: View {
    let text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            ZoneTick(rating: .caution)
            Prose(text, .labelStrong).foregroundStyle(Palette.ink)
        }
        .accessibilityElement(children: .combine)
        .onAppear { AccessibilityNotification.Announcement(text).post() }
    }
}

/// Where the car will stand: the light on the floor, and its name over it.
private struct EmptyPlace: View {
    let carName: String?
    var strength = 1.0

    var body: some View {
        Color.clear
            .aspectRatio(CarPhotoGuide.aspect, contentMode: .fit)
            .overlay {
                GeometryReader { proxy in
                    BayLight(unit: proxy.size.width / 402)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .offset(y: -proxy.size.height * 0.10)
                        .opacity(strength)
                }
            }
            .overlay {
                if let carName {
                    Text(carName)
                        .font(.system(size: 36, weight: .semibold))
                        .tracking(-0.9)
                        .lineLimit(2)
                        .minimumScaleFactor(0.5)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Palette.ink)
                        .padding(.horizontal, 44)
                        .offset(y: -14)
                        .accessibilityHidden(true)
                }
            }
    }
}

// MARK: - Steps

private struct IntroStep: View {
    let carName: String?
    let openCamera: () -> Void
    let choose: () -> Void

    var body: some View {
        PageStep {
            EmptyPlace(carName: carName)
        } words: {
            Headline(text: "Put your own car here")
            Detail(text: "Stand at a front corner so the nose points left. The background is removed and every car is sized to match.")
            Detail(text: "All of it happens on this phone, and the picture stays here.").padding(.top, 6)
        } actions: {
            Button("Take a picture", action: openCamera)
                .buttonStyle(MainButtonStyle())
            Button("Choose a picture", action: choose)
                .buttonStyle(CarPhotoLinkStyle())
        }
    }
}

private struct CameraStep: View {
    let model: CarPhotoModel
    let choose: () -> Void

    @State private var tip = 0
    @State private var isShort = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let tips = [
        "Stand at a front corner, with the car's nose pointing left.",
        "Step back until the whole car is inside the corner marks.",
        "Hold the phone level with the headlights.",
        "Line up the two near tires with the wheel marks."
    ]

    var body: some View {
        // The finder keeps its side of a hinge, and what to press keeps the other.
        WideLayout { plan in
            viewfinder
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        } secondary: { plan in
            VStack(spacing: plan.kind == .narrow ? 0 : 8) {
                instructions
                    .padding(.top, plan.kind == .beside ? 0 : 14)
                controls
            }
            .frame(maxWidth: Measure.column)
            .frame(maxWidth: .infinity, maxHeight: plan.kind == .beside ? (plan.isShort ? nil : 360) : .infinity)
            .frame(maxHeight: .infinity)
            .padding(.horizontal, Measure.margin)
            .environment(\.readingWidth, plan.column - Measure.margin * 2)
            .onChange(of: plan.isShort, initial: true) { _, short in isShort = short }
        }
        .foregroundStyle(CarPhotoColors.panelInk)
        .padding(.bottom, 8)
        .task { await model.startCamera() }
        .onDisappear { model.camera.stop() }
    }

    /// From edge to edge.
    private var viewfinder: some View {
        Palette.shadow
            .aspectRatio(CarPhotoGuide.aspect, contentMode: .fit)
            .overlay { model.camera.preview().accessibilityHidden(true) }
            .clipped()
            .overlay { if !model.camera.isPaused { CarPhotoGuide() } }
            .overlay {
                if model.camera.isPaused {
                    VStack(spacing: 4) {
                        Prose("The camera is not available right now", .strong)
                            .multilineTextAlignment(.center)
                        TextLink("Try again") { Task { await model.startCamera() } }
                    }
                    .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(CarPhotoColors.panel)
                }
            }
            .layoutPriority(1)
    }

    /// The step buttons stay in view; only the words scroll.
    private var instructions: some View {
        VStack(alignment: .leading, spacing: 4) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let notice = model.notice { Notice(text: notice) }
                    Prose(Self.tips[tip], .name)
                        .foregroundStyle(CarPhotoColors.panelInk)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityLabel("Step \(tip + 1) of \(Self.tips.count). \(Self.tips[tip])")
                        .id(tip)
                        .transition(reduceMotion ? .opacity : .words)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .frame(maxHeight: 220)
            .fixedSize(horizontal: false, vertical: !typeSize.isAccessibilitySize && !isShort)
            stepper
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// How far through the four steps this one is.
    private var stepper: some View {
        HStack(spacing: 14) {
            stepButton("Previous", label: "Previous step", to: tip - 1)
            PlaceBar(place: Double(tip) / Double(Self.tips.count - 1), share: 1 / Double(Self.tips.count))
                .animation(Motion.calm(Motion.needle, reduceMotion), value: tip)
            stepButton("Next", label: "Next step", to: tip + 1)
        }
    }

    private func stepButton(_ title: String, label: String, to index: Int) -> some View {
        let isThere = Self.tips.indices.contains(index)
        return Button {
            Feedback.play(.detent)
            withAnimation(Motion.calm(Motion.arrive, reduceMotion)) { tip = index }
            AccessibilityNotification.Announcement(Self.tips[index]).post()
        } label: {
            Prose(title, .label)
                .foregroundStyle(isThere ? Palette.link : Palette.subtext)
                .frame(minWidth: Measure.target, minHeight: Measure.target)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle(feedback: nil))
        .disabled(!isThere)
        .accessibilityLabel(label)
    }

    private var controls: some View {
        VStack(spacing: 2) {
            Button("Take picture") { Task { await model.takePicture() } }
                .buttonStyle(ShutterStyle())
                .disabled(model.isCapturing || model.camera.isPaused)
                .accessibilityLabel("Take picture")
            Button("Choose a picture", action: choose)
                .buttonStyle(CarPhotoLinkStyle())
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.top, 8)
    }
}

private struct BlockedStep: View {
    let access: CarCameraAccess
    let carName: String?
    let choose: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        PageStep {
            EmptyPlace(carName: carName, strength: 0.45)
        } words: {
            Headline(text: title)
            Detail(text: detail)
        } actions: {
            if access == .denied, let settings = URL(string: UIApplication.openSettingsURLString) {
                Button("Open Settings") { openURL(settings) }
                    .buttonStyle(MainButtonStyle())
                Button("Choose a picture", action: choose)
                    .buttonStyle(CarPhotoLinkStyle())
            } else {
                Button("Choose a picture", action: choose)
                    .buttonStyle(MainButtonStyle())
            }
        }
    }

    private var title: String {
        switch access {
        case .denied, .notAsked, .ready: "ClearDrive cannot use the camera"
        case .restricted: "The camera is restricted on this phone"
        case .noCamera: "No camera here"
        }
    }

    private var detail: String {
        switch access {
        case .denied, .notAsked, .ready: "Turn on Camera for ClearDrive in Settings, or choose a picture you already have. Choosing one shares only that picture."
        case .restricted: "Screen Time or whoever manages this phone has turned the camera off. You can choose a picture you already have."
        case .noCamera: "This device has no back camera. You can choose a picture you already have."
        }
    }
}

private struct WorkingStep: View {
    let picture: CGImage?

    var body: some View {
        PageStep {
            VStack(spacing: 14) {
                SoftPicture(picture: picture).opacity(0.6)
                LookingBar().padding(.horizontal, Measure.margin * 2)
            }
        } words: {
            Headline(text: "Removing the background")
            Detail(text: "On this phone. It takes a moment.")
        } actions: {}
    }
}

/// The finished picture where every car in the app stands: one width, its tires on the line, the
/// shadow traced from its own lower edge.
private struct StandingPicture: View {
    let photo: FinishedCarPhoto
    @State private var traced: VehiclePhoto?
    @State private var isHere = false
    @Environment(\.carPhotoReviewFrame) private var reviewFrame
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let width = min(proxy.size.width * 0.9, 480)
            let slot = CGSize(width: width, height: proxy.size.height - 26)
            let image = UIImage(cgImage: photo.image)
            let canvas = CGSize(width: photo.image.width, height: photo.image.height)
            let car = CGRect(x: photo.subject.minX / canvas.width, y: photo.subject.minY / canvas.height,
                             width: photo.subject.width / canvas.width, height: photo.subject.height / canvas.height)
            let frame = VehiclePhoto.frame(imageSize: canvas, car: car, slot: slot)
            ZStack {
                if let shadow = traced?.shadow {
                    PhotoLayer(image: shadow, frame: VehiclePhoto.padded(frame), slot: slot).transition(.opacity)
                }
                PhotoLayer(image: image, frame: frame, slot: slot)
                Color.clear
                    .frame(width: frame.width, height: frame.height)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { reviewFrame($0) }
                    .position(x: frame.midX, y: frame.midY)
                    .frame(width: slot.width, height: slot.height)
            }
            .offset(x: isHere || reduceMotion ? 0 : 46)
            .opacity(isHere ? 1 : 0)
            .frame(maxWidth: .infinity)
        }
        .aspectRatio(1.5, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("Your picture with the background removed")
        .accessibilityAddTraits(.isImage)
        .onAppear { withAnimation(reduceMotion ? Motion.fade : Motion.settle) { isHere = true } }
        .task(id: photo) {
            let made = await Self.trace(photo)
            withAnimation(Motion.fade) { traced = made }
        }
    }

    @concurrent
    private static func trace(_ photo: FinishedCarPhoto) async -> VehiclePhoto? {
        VehiclePhoto(UIImage(cgImage: photo.image), isOwners: true)
    }
}

private struct ReviewStep: View {
    let photo: FinishedCarPhoto
    let carName: String?
    let source: CarPhotoModel.Source
    let isSaving: Bool
    let notice: String?
    let use: () -> Void
    let again: () -> Void

    var body: some View {
        PageStep {
            StandingPicture(photo: photo)
        } words: {
            if let carName { Prose(carName, .label).foregroundStyle(Palette.subtext) }
            Headline(text: "Does this look right?")
            Detail(text: "Check that the whole car is here and nothing else came with it. A license plate that shows stays in the picture.")
            if let notice { Notice(text: notice).padding(.top, 8) }
        } actions: {
            Button("Use this photo", action: use)
                .buttonStyle(MainButtonStyle())
            Button(source == .camera ? "Retake" : "Choose another", action: again)
                .buttonStyle(CarPhotoLinkStyle())
        }
        .disabled(isSaving)
    }
}

private struct FailedStep: View {
    let error: CarCutoutError
    let picture: CGImage?
    let source: CarPhotoModel.Source
    let again: () -> Void
    let other: () -> Void

    var body: some View {
        PageStep {
            if picture != nil { SoftPicture(picture: picture) } else { EmptyPlace(carName: nil, strength: 0.45) }
        } words: {
            HStack(alignment: .firstTextBaseline, spacing: 11) {
                ZoneTick(rating: .caution)
                Headline(text: error.title)
            }
            Detail(text: error.advice)
        } actions: {
            Button(source == .camera ? "Retake" : "Choose another", action: again)
                .buttonStyle(MainButtonStyle())
            Button(source == .camera ? "Choose a picture" : "Take a picture", action: other)
                .buttonStyle(CarPhotoLinkStyle())
        }
    }
}

/// The picture as it was taken, from edge to edge, giving way to the wall at its ends.
private struct SoftPicture: View {
    let picture: CGImage?

    var body: some View {
        if let picture {
            Image(uiImage: UIImage(cgImage: picture))
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: 340)
                .accessibilityLabel("The picture you chose")
        } else {
            Color.clear.aspectRatio(CarPhotoGuide.aspect, contentMode: .fit)
        }
    }
}
