//
//  VINScanView.swift
//  ClearDrive
//
//  The one entry view for reading a VIN: the camera, a photo from the library, or typing it. It
//  hands back a VIN the person has confirmed and nothing else: the app's own code decodes it.
//  The picture is read on the phone and is never saved or sent.
//

import PhotosUI
import SwiftUI

struct VINScanView: View {
    /// Called once, with a VIN the person confirmed.
    let onVIN: (ScannedVIN) -> Void
    let onCancel: () -> Void

    @State private var model = VINScanModel()
    @State private var camera = VINCamera()
    @State private var access: VINCameraAccess
    @State private var pickerItem: PhotosPickerItem?
    @State private var picksPhoto = false
    @State private var selection: TextSelection?
    @State private var caret: Int?
    /// The words' column, and the picture's.
    @State private var width: CGFloat = 0
    @State private var stageWidth: CGFloat = 0
    @State private var isWide = false
    @Environment(\.foldGap) private var fold
    @FocusState private var isTyping: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if DEBUG
    @Environment(\.vinStandIn) private var standIn
    #endif

    init(way: VINWay = .camera, typed: String = "", onVIN: @escaping (ScannedVIN) -> Void, onCancel: @escaping () -> Void) {
        self.init(model: Self.model(way, typed), onVIN: onVIN, onCancel: onCancel)
    }

    init(model: VINScanModel, onVIN: @escaping (ScannedVIN) -> Void, onCancel: @escaping () -> Void) {
        self.onVIN = onVIN
        self.onCancel = onCancel
        _model = State(initialValue: model)
        let camera = VINCamera()
        _camera = State(initialValue: camera)
        _access = State(initialValue: camera.access)
    }

    private static func model(_ way: VINWay, _ typed: String) -> VINScanModel {
        let model = VINScanModel()
        model.way = way
        model.typed = typed
        return model
    }

    private var column: CGFloat { min(width, Measure.column) }
    private var status: VINRules.Status { model.current?.status ?? .empty }
    private var text: String { model.current?.text ?? "" }

    var body: some View {
        GeometryReader { proxy in
            let plan = WidePlan(proxy, isLargeText: typeSize.isAccessibilitySize, foldGap: fold)
            ScrollView {
                PaneLayout(plan: plan, top: plan.isWide ? 40 : 0, lead: 76) {
                    stage
                        .environment(\.readingWidth, max(0, plan.stage - Measure.margin * 2))
                        .modifier(StaysPut(plan: plan, rest: 40))
                        .pane(.primary)
                    VStack(alignment: .leading, spacing: 0) {
                        cells
                        said
                            .padding(.top, 14)
                            .animation(reduceMotion ? Motion.fade : Motion.arrive, value: status)
                            .animation(reduceMotion ? Motion.fade : Motion.arrive, value: model.acceptsMismatch)
                            .animation(reduceMotion ? Motion.fade : Motion.arrive, value: access)
                        ways
                            .padding(.top, 24)
                        Prose("The camera and the photo are read on this phone. Nothing is saved or sent.", .label)
                            .foregroundStyle(Palette.subtext)
                            .padding(.top, 12)
                    }
                    .padding(.horizontal, Measure.margin)
                    .pane(.answer)
                }
                .coordinateSpace(.named(ResultSpace.content))
                .frame(maxWidth: .infinity)
                .padding(.bottom, 40)
            }
            .coordinateSpace(.named(ResultSpace.page))
            .onChange(of: plan.column, initial: true) { _, new in width = new }
            .onChange(of: plan.stage, initial: true) { _, new in stageWidth = new }
            .onChange(of: plan.isWide, initial: true) { _, new in isWide = new }
        }
        .environment(\.readingWidth, max(0, column - Measure.margin * 2))
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .scrollEdgeEffectHidden(true, for: .all)
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .top) { header }
        .background(Palette.surface.ignoresSafeArea())
        .wideSheet()
        .graphite()
        .photosPicker(isPresented: $picksPhoto, selection: $pickerItem, matching: .images, photoLibrary: .shared())
        .task { camera.onLines = { model.ingestFrame($0) }; await startCameraIfNeeded() }
        .onDisappear { stopCamera() }
        .onChange(of: model.way, initial: true) { _, way in
            if way == .camera { Task { await startCameraIfNeeded() } } else { stopCamera() }
            isTyping = way == .typed && text.count < VINRules.length
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                access = camera.access
                if model.way == .camera { Task { await startCameraIfNeeded() } }
            } else {
                stopCamera()
            }
        }
        .onChange(of: status.isAccepted) { _, accepted in
            guard accepted else { return }
            isTyping = false
            Task {
                // With the last character.
                try? await Task.sleep(for: .milliseconds(model.way == .typed || reduceMotion ? 60 : 820))
                Feedback.play(.value)
            }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task { await readPhoto(item) }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            Prose("Read your VIN", .verdict).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                // It stands over the picture, so it stops growing where it would cover it.
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .frame(maxWidth: .infinity, alignment: .leading)
            TextLink("Cancel", tone: Palette.ink) { stopCamera(); onCancel() }
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .accessibilityIdentifier("vin.cancel")
        }
        .environment(\.readingWidth, max(0, column - Measure.margin * 2 - 90))
        .padding(.horizontal, Measure.margin)
        .padding(.top, PageTopPlan.sheetLead)
        .frame(maxWidth: isWide ? .infinity : Measure.column, minHeight: PageTopPlan.height + PageTopPlan.sheetLead)
        .frame(maxWidth: .infinity)
        .background {
            Palette.surface.ignoresSafeArea(edges: .top)
        }
    }

    // MARK: The viewfinder, or the count

    @ViewBuilder private var stage: some View {
        switch model.way {
        case .camera:
            VINFinderView(isLive: isLive, isLooking: isLive && model.found == nil, isFound: model.found != nil,
                          isDoubtful: !VINCells.doubtful(status).isEmpty) { livePicture }
                .overlay(alignment: .bottom) {
                    if isLive, model.found == nil {
                        Prose("Hold the VIN in the opening and keep still", .label)
                            .foregroundStyle(Palette.ink)
                            .multilineTextAlignment(.center)
                            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                            .padding(.horizontal, Measure.margin)
                            .padding(.bottom, 16)
                            .transition(.opacity)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(isLive ? "Camera. Hold the VIN in the long opening." : "The camera is not on")
                .padding(.bottom, 8)
        case .photo, .typed:
            counter
        }
    }

    private var isLive: Bool {
        #if DEBUG
        if standIn != nil { return true }
        #endif
        return access == .ready
    }

    @ViewBuilder private var livePicture: some View {
        #if DEBUG
        if let standIn { Image(uiImage: standIn).resizable().scaledToFill() } else { camera.preview() }
        #else
        camera.preview()
        #endif
    }

    /// How many of the 17 are there.
    private var counter: some View {
        let isLarge = typeSize.isAccessibilitySize
        let unit = FormCar.unit(width: min(stageWidth, Measure.column), share: isTyping ? 0.72 : 0.9, isLarge: isLarge)
        let count = min(text.count, VINRules.length)
        return ZStack(alignment: .top) {
            VStack(spacing: 0) {
                Text(model.way == .photo && count == 0 ? "VIN" : "\(text.count)")
                    .font(.system(size: 84 * unit, weight: .semibold))
                    .tracking(-2.4 * unit)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(text.count)))
                    .foregroundStyle(Palette.ink)
                Text(model.way == .photo && count == 0 ? "17 characters" : "of 17 characters")
                    .font(.system(size: max(13, 15 * unit)))
                    .foregroundStyle(Palette.subtext)
                Group {
                    if model.isReading {
                        LookingBar()
                    } else {
                        LitBar(share: Double(count) / Double(VINRules.length))
                            .animation(reduceMotion ? Motion.fade : Motion.fill, value: count)
                    }
                }
                .frame(width: 190 * unit, height: 20)
                .padding(.top, 14 * unit)
            }
            .padding(.top, 16 * unit)
            .animation(reduceMotion ? Motion.fade : Motion.roll, value: text.count)
        }
        .frame(height: 190 * unit, alignment: .top)
        .frame(maxWidth: .infinity)
        .background {
            RadialGradient(stops: (0...8).map { step in
                let at = Double(step) / 8
                return .init(color: .white.opacity(0.12 * pow(1 - at, 1.6)), location: at)
            }, center: .center, startRadius: 0, endRadius: 220)
                .frame(width: 440, height: 440)
        }
        .padding(.top, 62)
        .padding(.bottom, 18)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(text.count) of 17 characters")
    }

    // MARK: The 17

    private var cells: some View {
        VINCells(text: text, status: status, caret: isTyping ? (caret ?? min(text.count, VINRules.length - 1)) : nil, settlesAll: model.way != .typed)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text.isEmpty ? "No VIN read yet" : "VIN \(text)")
            .speechSpellsOutCharacters()
            .accessibilityIdentifier("vin.read")
            .accessibilityHidden(true, isEnabled: model.way == .typed)
            .background {
                if model.way == .typed {
                    // The keyboard's way in. The characters over it are what is seen.
                    TextField("", text: $model.typed, selection: $selection, prompt: Text(verbatim: ""))
                        .focused($isTyping)
                        .keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .foregroundStyle(.clear)
                        .tint(.clear)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                        .spokenField("VIN", value: text, hint: "17 letters and numbers")
                        .accessibilityIdentifier("vin.field")
                }
            }
            .gesture(SpatialTapGesture().onEnded { tapped(at: $0.location) })
            .onChange(of: model.typed) { _, typed in
                // Spaces and dashes are how a VIN is printed, not part of it.
                let plain = VINRules.normalize(typed)
                if plain != typed { model.typed = plain }
                caret = nil
            }
    }

    /// A tap goes to a character: the next one typed takes its place.
    private func tapped(at point: CGPoint) {
        if model.way != .typed { typeInstead() }
        let place = VINCells.place(width: max(0, column - Measure.margin * 2), typeSize: typeSize)
        let index = place.index(at: point)
        isTyping = true
        Feedback.play(.press)
        Task {
            try? await Task.sleep(for: .milliseconds(80))
            let typed = model.typed
            guard index < typed.count else { return }
            let start = typed.index(typed.startIndex, offsetBy: index)
            selection = TextSelection(range: start..<typed.index(after: start))
            caret = index
        }
    }

    // MARK: What it says

    @ViewBuilder private var said: some View {
        let questions = VINQuestion.all(status)
        if model.canUse {
            VStack(alignment: .leading, spacing: 0) {
                accepted
                useButton.padding(.top, 18)
            }
            .transition(reduceMotion ? .opacity : .words)
        } else if questions.count == 1 || isLetterQuestion, let question = questions.first {
            VINAsk(question: question, why: why(question)) { model.apply(index: question.index, to: question.maybe) }
            otherwise.padding(.top, 14)
        } else if case .checkDigitMismatch(let expected, let found, _) = status {
            mismatch(expected, found, questions)
        } else if case .badCharacters(let issues) = status {
            words("One character cannot be right", "Position \(issues[0].position) reads \u{201C}\(String(issues[0].found))\u{201D}, which is not a letter or a number.")
            otherwise.padding(.top, 14)
        } else {
            plain
        }
    }

    private var isLetterQuestion: Bool { if case .badCharacters = status { true } else { false } }

    private func why(_ question: VINQuestion) -> String {
        if isLetterQuestion { return "Character \(question.position) reads \(VINQuestion.name(question.read)). A VIN never contains I, O or Q." }
        if case .checkDigitMismatch(let expected, let found, _) = status {
            return "The check digit should be \(String(expected)) but reads \(String(found)). It would match if character \(question.position) were \(VINQuestion.name(question.maybe))."
        }
        return ""
    }

    @ViewBuilder private var accepted: some View {
        switch status {
        case .accepted(.verified):
            HStack(alignment: .firstTextBaseline, spacing: 11) {
                ZoneTick(rating: .safe)
                Prose("The check digit matches", .name).foregroundStyle(Palette.ink)
            }
            .accessibilityElement(children: .combine)
            Prose("No character looks misread.").foregroundStyle(Palette.subtext).padding(.top, 4)
        case .accepted(.notCheckedOutsideNorthAmerica):
            words("Compare it with your car", "It does not start with 1 to 5, so it is not from North America. A check digit is not required there, so it was not checked.")
        default:
            words("Used as you read it", "You chose to use this VIN even though its check digit does not match.")
        }
    }

    private var useButton: some View {
        Button("Use this VIN") { confirm() }
            .buttonStyle(MainButtonStyle())
            .disabled(!model.canUse)
            .accessibilityHint(model.canUse ? "Returns this VIN to ClearDrive" : "Available once a VIN is read and checked")
            .accessibilityIdentifier("vin.use")
    }

    private func mismatch(_ expected: Character, _ found: Character, _ questions: [VINQuestion]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            words("One character looks misread", "The check digit, the ninth character, should be \(String(expected)) but reads \(String(found)).")
            if !questions.isEmpty {
                Rules {
                    ForEach(questions) { question in
                        Button { model.apply(index: question.index, to: question.maybe) } label: {
                            FormRow("Character \(question.position)", detail: "Reads \(String(question.read)), may be \(String(question.maybe))") {
                                FormValue("Change to \(String(question.maybe))", color: Palette.link)
                            }
                        }
                        .buttonStyle(PressStyle(feedback: .detent))
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.top, 16)
            }
            otherwise.padding(.top, questions.isEmpty ? 14 : 0)
        }
        .transition(reduceMotion ? .opacity : .words)
    }

    /// The two other ways out of a doubtful reading.
    private var otherwise: some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            if model.way != .typed {
                RowButton("Fix it by hand", action: typeInstead)
                Hairline()
            }
            if case .checkDigitMismatch = status {
                RowButton("Use it as it is", detail: "Only if you have checked it against your car") { model.useAnywayAfterMismatch() }
                    .accessibilityIdentifier("vin.anyway")
                Hairline()
            }
        }
    }

    @ViewBuilder private var plain: some View {
        switch model.way {
        case .typed:
            switch status {
            case .tooLong(let count):
                words("Something extra is in there", "\(count) characters. A VIN has 17.")
            case .tooShort(let count):
                words("\(VINRules.length - count) to go", "Spaces and dashes are ignored. Tap a character to change it.")
            default:
                words("Type the 17 characters", "Cars built before 1981 have other formats and are not supported.")
            }
        case .photo:
            VStack(alignment: .leading, spacing: 18) {
                if model.isReading {
                    words("Reading the picture", "It stays on this phone.")
                } else {
                    words(model.notice == nil ? "Choose a photo of the VIN" : "No VIN read", model.notice ?? "A sharp, close picture of the plate, the door sticker or the registration.")
                    Button(model.notice == nil ? "Choose a photo" : "Choose a different photo") { picksPhoto = true }
                        .buttonStyle(MainButtonStyle())
                        .accessibilityIdentifier("vin.photo")
                }
            }
            .transition(reduceMotion ? .opacity : .words)
        case .camera:
            switch access {
            case _ where isLive: words("Looking for a VIN", "On the dashboard corner, the driver's door jamb or your registration.")
            case .notAsked:
                asked("Read it with your camera", "The camera is only used on this screen. What it sees is read on your phone and is not saved or sent anywhere.",
                      "Allow camera") { Task { access = await camera.requestAccess(); await startCameraIfNeeded() } }
            case .denied:
                asked("The camera is off for ClearDrive", "You can turn it on in Settings, or choose a photo or type the VIN instead.", "Open Settings", openSettings)
            case .restricted:
                words("This phone does not allow the camera", "That is set on the phone, for example by Screen Time. Choose a photo or type the VIN instead.")
            case .noCamera, .ready:
                words("No camera on this device", "Choose a photo or type the VIN instead.")
            }
        }
    }

    private func words(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Prose(title, .name).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            Prose(text).foregroundStyle(Palette.subtext)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .transition(reduceMotion ? .opacity : .words)
    }

    private func asked(_ title: String, _ text: String, _ button: String, _ act: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            words(title, text)
            Button(button, action: act).buttonStyle(MainButtonStyle())
        }
    }

    // MARK: Other ways

    private var ways: some View {
        Rules {
            if model.way == .typed, text.isEmpty {
                RowButton("Paste it", detail: "If you copied it") {
                    if let pasted = UIPasteboard.general.string { model.typed = VINRules.normalize(pasted) }
                }
                .accessibilityIdentifier("vin.paste")
            }
            if model.way != .camera {
                RowButton("Use the camera", detail: "Point it at the VIN") { choose(.camera) }.accessibilityIdentifier("vin.way.camera")
            }
            if model.way != .photo {
                RowButton("Choose a photo", detail: "One you already took of it") {
                    choose(.photo)
                    picksPhoto = true
                }
                .accessibilityIdentifier("vin.way.photo")
            }
            if model.way != .typed {
                RowButton("Type it", detail: "17 letters and numbers") { choose(.typed) }.accessibilityIdentifier("vin.way.typed")
            }
        }
    }

    private func choose(_ way: VINWay) {
        guard way != model.way else { return }
        withAnimation(reduceMotion ? Motion.fade : Motion.shot) { model.choose(way) }
    }

    private func typeInstead() {
        if let text = model.current?.text, !text.isEmpty { model.typed = text }
        choose(.typed)
    }

    // MARK: The camera and the photo

    private func startCameraIfNeeded() async {
        access = camera.access
        guard model.way == .camera, access == .ready else { return }
        await camera.start()
    }

    private func stopCamera() { camera.stop() }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    private func readPhoto(_ item: PhotosPickerItem) async {
        model.startReadingPhoto()
        defer { pickerItem = nil }
        guard let data = try? await item.loadTransferable(type: Data.self) else { model.couldNotReadPhoto(); return }
        let lines = await Task.detached(priority: .userInitiated) { () -> [String]? in
            guard let image = VINTextRecognizer.image(from: data) else { return nil }
            return try? VINTextRecognizer.lines(in: image)
        }.value
        if let lines { model.ingestPhoto(lines) } else { model.couldNotReadPhoto() }
    }

    private func confirm() {
        guard let result = model.result else { return }
        stopCamera()
        onVIN(result)
    }
}

