//
//  ScanWords.swift
//  ClearDrive
//
//  Under the car while it is scanned: what is happening, how long it has taken, and what each
//  finished stage found. Then the questions that have to be asked, and what went wrong.
//

import SwiftUI

/// What is happening, with the car.
struct ScanStage: View {
    let progress: ScanProgress
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 4) {
            Prose(progress.current?.doing ?? "Done", .verdict)
                .foregroundStyle(Palette.ink)
                // The verdict takes its place; nothing is said in between.
                .opacity(progress.current == nil ? 0 : 1)
                .multilineTextAlignment(.center)
                .id(progress.current)
                .transition(.asymmetric(insertion: .opacity.animation(Motion.takePlace), removal: .opacity.animation(Motion.giveWay)))
                .accessibilityAddTraits([.isHeader, .updatesFrequently])
                .accessibilityIdentifier("scan.stage")
            TimelineView(.periodic(from: progress.started, by: 1)) { timeline in
                let elapsed = max(0, timeline.date.timeIntervalSince(progress.started))
                let stage = max(0, timeline.date.timeIntervalSince(progress.stageStarted))
                Text("\(ScanProgress.note(for: progress.current, elapsed: stage))\n\(ScanProgress.elapsed(elapsed))")
                    .font(Face.body.font(size: Face.body.scaledSize(typeSize)))
                    .monospacedDigit()
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Palette.subtext)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Measure.margin)
        .padding(.top, HeroMetrics.wordsGap)
        .padding(.bottom, 22)
        .animation(Motion.calm(Motion.arrive, reduceMotion), value: progress.done)
    }
}

extension ScanProgress {
    /// How much is done once the stage under way is.
    var nextFraction: Double? { current == nil ? nil : Double(done.count + 1) / Double(max(stages.count, 1)) }
}

/// What each finished stage found, down the scale's own track: it is lit as
/// far as the stages that are done.
struct ScanStages: View {
    let progress: ScanProgress
    /// Room there is for them, so they go to the bottom of the screen.
    var room: CGFloat = 0
    @Environment(\.readingWidth) private var readingWidth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var line = 22.0

    private var pad: CGFloat {
        guard !typeSize.isAccessibilitySize, room > 0 else { return 9 }
        return min(max((room / CGFloat(max(progress.stages.count, 1)) - line) / 2, 9), 19)
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(progress.stages.enumerated()), id: \.element) { index, stage in row(stage, index) }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Measure.margin)
        .animation(Motion.calm(Motion.arrive, reduceMotion), value: progress.done)
    }

    private func row(_ stage: ScanProgress.Stage, _ index: Int) -> some View {
        let found = progress.found(stage)
        let isNow = stage == progress.current
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                                                  : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return layout {
            Prose(stage.name, isNow ? .strong : .body)
                .foregroundStyle(found != nil || isNow ? Palette.ink : Palette.subtext)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let found {
                Prose(found, .label).foregroundStyle(Palette.subtext)
                    .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing).transition(.opacity)
            }
        }
        .padding(.vertical, pad)
        .padding(.leading, 22)
        .overlay(alignment: .leading) {
            StageLight(isFirst: index == 0, isLast: index == progress.stages.count - 1, isDone: found != nil, isNow: isNow)
                .frame(maxHeight: .infinity)
        }
        .overlay(alignment: .bottom) { if index < progress.stages.count - 1 { Hairline().padding(.leading, 22) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(stage.name)
        .accessibilityValue(found ?? (isNow ? "Now" : "Not yet"))
    }
}

/// One stage's piece of the strip.
private struct StageLight: View {
    let isFirst: Bool, isLast: Bool
    let isDone: Bool, isNow: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let width: CGFloat = 5

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: isFirst ? 2.5 : 0, bottomLeadingRadius: isLast ? 2.5 : 0,
                                           bottomTrailingRadius: isLast ? 2.5 : 0, topTrailingRadius: isFirst ? 2.5 : 0)
        ZStack(alignment: .top) {
            shape.fill(Palette.track)
            shape.fill(Palette.trackNow).opacity(isNow ? 1 : 0)
            shape.fill(Palette.zoneOK)
                .scaleEffect(y: isDone ? 1 : 0, anchor: .top)
        }
        .frame(width: Self.width)
        .padding(.top, isFirst ? 6 : 0)
        .padding(.bottom, isLast ? 6 : 0)
        .animation(Motion.calm(Motion.fill, reduceMotion), value: isDone)
        .animation(Motion.fade, value: isNow)
        .accessibilityHidden(true)
    }
}

/// The verdict as the needle goes to it, where the report's own words then stand.
struct FinishedTitle: View {
    let result: ScanResult
    @Environment(\.isCentered) private var isCentered

    var body: some View {
        Prose(result.safetyRating.title, .verdict)
            .foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity, alignment: isCentered ? .center : .leading)
            .padding(.horizontal, Measure.margin)
            .padding(.top, HeroMetrics.wordsGap)
            // The report says it, once.
            .accessibilityHidden(true)
    }
}

/// The report's answer, where the report then stands. A touch goes straight to the report.
struct FinishedWords: View {
    let result: ScanResult

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VerdictWords(result: result)
            OwnershipOffer(result: result)
            if let action = result.mainAction(canScanAgain: true) {
                Button(action == .mechanic ? "Show my mechanic" : "Scan again") {}
                    .buttonStyle(MainButtonStyle())
                    .padding(.bottom, 14)
            }
        }
        .padding(.horizontal, Measure.margin)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The report's rows, in their places.
struct FinishedRows: View {
    let result: ScanResult
    let previous: ScanResult?
    let hasAdvanced: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(result.rows(previous: previous, canScanAgain: true), id: \.self) { page in
                Hairline()
                ResultRow(title: page.title(result), preview: page.preview(result, previous: previous), value: page.opening == .inPlace ? page.value(result) : nil,
                          isOpen: page.opening == .inPlace ? false : nil, leads: page.opening == .page)
            }
            if hasAdvanced {
                Hairline()
                ResultRow(title: "Advanced", leads: true)
            }
            if let line = result.restLine(previous: previous, canScanAgain: true) {
                Hairline()
                ResultRow(title: ResultPage.more.title(result), preview: line, leads: true)
            }
        }
        .padding(.horizontal, Measure.margin)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - What went wrong

struct FailedTitle: View {
    let failure: ScanSession.Failure
    @Environment(\.isCentered) private var isCentered

    var body: some View {
        VStack(alignment: isCentered ? .center : .leading, spacing: 4) {
            Prose(failure.title, .verdict).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            if let car = failure.typedCar {
                NotFoundName(car: car).padding(.vertical, 4)
                Prose("Check each word, or tell us which car it is another way.").foregroundStyle(Palette.subtext)
            } else {
                Prose(failure.advice).foregroundStyle(Palette.subtext)
            }
        }
        .multilineTextAlignment(isCentered ? .center : .leading)
        .frame(maxWidth: .infinity, alignment: isCentered ? .center : .leading)
        .padding(.horizontal, Measure.margin)
        .padding(.top, HeroMetrics.wordsGap)
        .padding(.bottom, 18)
        .accessibilityIdentifier("scan.failure")
    }
}

extension ScanSession.Failure {
    /// The car as it was typed, when that is what found nothing.
    var typedCar: String? { if case .noTrims(let car) = self { car } else { nil } }
}

/// The car read back as it was typed. The whole name found nothing, so the whole name is marked.
private struct NotFoundName: View {
    let car: String
    @State private var isDrawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            Prose(car, .name)
                .foregroundStyle(Palette.ink)
                .padding(.bottom, 3)
                .overlay(alignment: .bottom) {
                    Palette.zoneCaution.frame(height: 1.5)
                        .scaleEffect(x: isDrawn || reduceMotion ? 1 : 0, anchor: .leading)
                        .accessibilityHidden(true)
                }
            Prose("Not found", .labelStrong)
                .foregroundStyle(Palette.zoneCaution)
                .fixedSize()
                .opacity(isDrawn || reduceMotion ? 1 : 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(car), not found")
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(Motion.trace.delay(0.2)) { isDrawn = true }
        }
    }
}

/// What to do about it: one thing first, then every other way on.
struct FailedWords: View {
    let failure: ScanSession.Failure
    let again: () -> Void
    let adapter: () -> Void
    let enter: () -> Void
    @State private var showsChecks = true
    @State private var showsSample = false

    private var connects: Bool { failure == .noAdapter || failure == .adapterNotStarted }
    private var isNoMatch: Bool { failure.typedCar != nil }

    private var mainTitle: String {
        switch failure {
        case .noAdapter: "Connect an adapter"
        case .adapterNotStarted: "Set up the adapter"
        case .noTrims: "Change the car"
        default: "Try again"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(mainTitle) { connects ? adapter() : again() }
                .buttonStyle(MainButtonStyle())
                .accessibilityIdentifier("scan.again")
                .padding(.bottom, 14)
            if failure.offersAdapter {
                AppRow(title: "What to check") {
                    withAnimation(Motion.unfold) { showsChecks.toggle() }
                }
                .accessibilityValue(showsChecks ? "Open" : "Closed")
                if showsChecks { AdapterChecks().padding(.bottom, 14).transition(.opacity) }
                if !connects { AppRow(title: "Use a different adapter", leads: true, action: adapter) }
            }
            if failure.offersEntry || failure == .noAdapter {
                AppRow(title: "Enter my car myself", detail: "Year, make and model", leads: true, action: enter)
                    .accessibilityIdentifier("scan.enter")
            }
            if isNoMatch || failure.offersEntry {
                MarkRow(title: "Read its VIN instead", detail: "On the door jamb or behind the windshield", action: {
                    EnterCar.readsVINNext = true
                    enter()
                }) { VINMark() }
                .accessibilityIdentifier("scan.vin")
            }
            if isNoMatch {
                MarkRow(title: "Connect an adapter", detail: "It reads the car's own VIN", action: adapter) { PortMark() }
                    .accessibilityIdentifier("scan.adapter")
                MarkRow(title: "See a sample car", detail: "What a scan gives you, from made-up data", action: { showsSample = true }) {
                    MiniScale(rating: .safe, unit: 0.16).frame(width: 62, height: 26, alignment: .top).offset(y: -7)
                }
                .accessibilityIdentifier("scan.sample")
            }
            Hairline()
        }
        .padding(.horizontal, Measure.margin)
        .fullScreenCover(isPresented: $showsSample) { SampleCarView() }
    }
}

/// The three things that stop a car from answering, in the order they are met.
private struct AdapterChecks: View {
    private static let checks = [
        ("The port", "Push the adapter in all the way. The port is usually under the dash, near the steering wheel."),
        ("The ignition", "Turn it to ON. The engine can be off."),
        ("The adapter", "Wait for its light, and close any other app or phone that is using it.")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Self.checks, id: \.0) { name, words in
                HStack(alignment: .top, spacing: 14) {
                    Capsule().fill(Palette.zoneOK).frame(width: 2).padding(.vertical, 2).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Prose(name, .strong).foregroundStyle(Palette.ink)
                        Prose(words, .label).foregroundStyle(Palette.subtext)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .modifier(Indented(by: 16))
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 2)
    }
}

// MARK: - Entering a car

struct EnterCar: View {
    let session: ScanSession
    @FocusState private var focus: Field?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var readsVIN = false

    /// Set by a way in that asks for the VIN: the reader opens over the form, once.
    static var readsVINNext = false

    private enum Field: Hashable { case year, make, model }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                                                          : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
                layout {
                    Prose(session.isAdding ? "Add your car" : "Which car is it?", .verdict)
                        .foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    TextLink("Read your VIN") {
                        focus = nil
                        readsVIN = true
                    }
                    .disabled(session.isLookingUp)
                    .accessibilityIdentifier("enter.vin")
                }
                .padding(.bottom, 4)
                field("Year", "For example 2025", .year, \.year)
                field("Make", "For example Audi", .make, \.make)
                field("Model", "For example A4", .model, \.model)
                Hairline()
            }
            .padding(.horizontal, Measure.margin)
            SheetFoot(title: "Find my car", isValid: session.entry.isComplete && !session.isLookingUp,
                      missing: session.isLookingUp ? "Looking it up" : session.entry.missing, ground: Palette.page, identifier: "enter.find") {
                focus = nil
                session.lookUp()
            }
            // Its bar is this column's, not the whole screen's.
            .clipped()
            .padding(.top, 8)
            .modifier(OverKeyboard(reach: reach))
        }
        .sheet(isPresented: $readsVIN) {
            VINScanView(onVIN: { scanned in
                readsVIN = false
                session.useVIN(scanned.vin)
            }, onCancel: { readsVIN = false })
            .appSheet()
        }
        .padding(.top, HeroMetrics.wordsGap)
        .onAppear {
            if Self.readsVINNext {
                Self.readsVINNext = false
                readsVIN = true
            }
        }
    }

    /// How far the button may go up over the form before it covers what is being typed in.
    private var reach: CGFloat {
        guard !typeSize.isAccessibilitySize else { return 0 }
        return switch focus {
        case .year: 2 * (Measure.target + 8)
        case .make: Measure.target + 8
        case .model: 0
        case nil: .infinity
        }
    }

    private func field(_ title: String, _ hint: String, _ field: Field, _ path: WritableKeyPath<CarEntry, String>) -> some View {
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 16))
        let font = Face.body.font(size: Face.body.scaledSize(typeSize))
        return VStack(spacing: 0) {
            Hairline()
            layout {
                Prose(title).foregroundStyle(Palette.ink).accessibilityHidden(true)
                TextField("", text: Binding { session.entry[keyPath: path] } set: { session.entry[keyPath: path] = $0 },
                          prompt: Text("Required").foregroundStyle(Palette.subtext))
                    .font(font)
                    .foregroundStyle(Palette.ink)
                    .tint(Palette.link)
                    .multilineTextAlignment(large ? .leading : .trailing)
                    .keyboardType(field == .year ? .numberPad : .default)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .focused($focus, equals: field)
                    .submitLabel(field == .model ? .search : .next)
                    .onSubmit {
                        switch field {
                        case .year: focus = .make
                        case .make: focus = .model
                        case .model: session.lookUp()
                        }
                    }
                    .spokenField(title, value: session.entry[keyPath: path], empty: "Required", hint: hint)
                    .accessibilityIdentifier("enter.\(title.lowercased())")
            }
            .frame(minHeight: Measure.target + 8)
            .contentShape(.rect)
            .onTapGesture { focus = field }
            .overlay(alignment: .bottom) {
                Palette.accent.frame(height: 1).scaleEffect(x: focus == field ? 1 : 0, anchor: .leading)
                    .animation(Motion.fade, value: focus)
                    .accessibilityHidden(true)
            }
        }
    }
}

extension CarEntry {
    /// What is still to be typed, as a thing to do. Empty when nothing is.
    var missing: String {
        let car = cleaned
        let names = [("year", car.year), ("make", car.make), ("model", car.model)].filter(\.1.isEmpty).map(\.0)
        guard let last = names.last else { return "" }
        return "Enter the " + (names.count == 1 ? last : names.dropLast().joined(separator: ", ") + " and " + last)
    }
}

/// Stands on the keyboard while one covers its place, unless it would then cover the field that is
/// being typed in. The keyboard's own key does what it does.
private struct OverKeyboard: ViewModifier {
    let reach: CGFloat
    @State private var foot: CGFloat = 0
    @State private var keyboard: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .offset(y: lift)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { foot = $0 }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
                      // A keyboard floating over the page is not at its foot.
                      frame.minX <= 0, frame.minY > 0, frame.height > 0 else { return keyboard = nil }
                // One going away ends below the screen, where it covers nothing.
                withAnimation(Motion.calm(Motion.settle, reduceMotion)) { keyboard = frame.minY }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                withAnimation(Motion.fade) { keyboard = nil }
            }
    }

    private var lift: CGFloat {
        guard let keyboard, foot > keyboard, foot - keyboard <= reach else { return 0 }
        return keyboard - foot
    }
}

// MARK: - Choosing the trim

/// Trim, body, transmission and color, one page, under the car they change.
struct ChooseCar: View {
    let choice: CarChoice
    let isAdding: Bool
    let chose: (CarChoice.Picked) -> Void

    @State private var trim: TrimOption?
    @State private var style: BodyStyleOption?
    @State private var transmission: TransmissionOption?
    @State private var color: TrimColor?

    private var title: String {
        choice.asksTrim ? "Which \(choice.car.model) is it?" : choice.asksTransmission ? "Which transmission?" : "Which color?"
    }

    private var isReady: Bool { choice.isAnswered(trim: trim, body: style, transmission: transmission) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Prose(title, .verdict)
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 14)
            if choice.asksTrim {
                ForEach(choice.trims) { option in
                    ChoiceRow(title: option.name.isEmpty ? "Standard" : option.name, detail: detail(option), isChosen: trim?.id == option.id) { pick(option) }
                }
            }
            if let trim {
                let bodies = choice.bodies(trim), transmissions = choice.transmissions(trim)
                if !bodies.isEmpty {
                    heading("Body")
                    ForEach(bodies) { option in
                        ChoiceRow(title: option.fullName.flatMap { $0.isEmpty ? nil : $0 } ?? option.name, isChosen: style?.id == option.id) {
                            withAnimation(Motion.unfold) { style = option }
                        }
                    }
                }
                if !transmissions.isEmpty {
                    if choice.asksTrim { heading("Transmission") }
                    ForEach(transmissions) { option in
                        ChoiceRow(title: option.label, isChosen: transmission?.id == option.id) {
                            withAnimation(Motion.unfold) { transmission = option }
                        }
                    }
                }
                if !trim.colorsExterior.isEmpty {
                    if choice.asksTrim || !transmissions.isEmpty { heading("Color") }
                    ColorChoice(colors: trim.colorsExterior, chosen: $color)
                }
            }
            Hairline().padding(.bottom, 16)
            Button(isAdding ? "Add this car" : "This is my car") {
                if let trim, isReady { chose(.init(trim: trim, body: style, transmission: transmission, color: color)) }
            }
            .buttonStyle(MainButtonStyle())
            .disabled(!isReady)
            .accessibilityIdentifier("choose.done")
        }
        .padding(.horizontal, Measure.margin)
        .padding(.top, HeroMetrics.wordsGap)
        .onAppear { if choice.trims.count == 1 { trim = choice.trims[0] } }
    }

    private func pick(_ option: TrimOption) {
        guard trim?.id != option.id else { return }
        withAnimation(Motion.unfold) {
            trim = option
            style = nil
            transmission = nil
            color = nil
        }
    }

    private func heading(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            SubHeading(text).padding(.top, 18).padding(.bottom, 8)
        }
    }

    private func detail(_ option: TrimOption) -> String? {
        let parts = [option.engine, option.driveType].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

private struct ChoiceRow: View {
    let title: String
    var detail: String?
    let isChosen: Bool
    let action: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Hairline()
            Button(action: action) {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 1) {
                        Prose(title, isChosen ? .strong : .body).foregroundStyle(Palette.ink)
                        if let detail { Prose(detail, .label).foregroundStyle(Palette.subtext) }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Palette.link)
                        .opacity(isChosen ? 1 : 0)
                        .scaleEffect(isChosen ? 1 : 0.6)
                        .accessibilityHidden(true)
                }
                .padding(.vertical, Measure.rowPadding)
                .frame(minHeight: Measure.target)
                .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .accessibilityAddTraits(isChosen ? .isSelected : [])
        }
    }
}

/// The trim's own colors. It can be left out.
private struct ColorChoice: View {
    let colors: [TrimColor]
    @Binding var chosen: TrimColor?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        VStack(spacing: 4) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 46), spacing: 4)], spacing: 4) {
                ForEach(Array(colors.enumerated()), id: \.offset) { _, color in swatch(color) }
            }
            Prose(chosen?.name ?? "Leave it out if you're not sure", .label)
                .foregroundStyle(Palette.subtext)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 12)
                .accessibilityHidden(true)
        }
        .padding(.top, 8)
    }

    private func swatch(_ color: TrimColor) -> some View {
        let isChosen = chosen == color
        return Button {
            withAnimation(Motion.settle) { chosen = isChosen ? nil : color }
        } label: {
            Circle()
                .fill(color.color)
                .overlay { Circle().strokeBorder(Palette.ink.opacity(0.35), lineWidth: 1 / displayScale) }
                .frame(width: 30, height: 30)
                .overlay { Circle().stroke(Palette.ink, lineWidth: 2).padding(-4).opacity(isChosen ? 1 : 0).scaleEffect(isChosen ? 1 : 0.85) }
                .frame(width: 46, height: 46)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle(scale: 0.9))
        .accessibilityLabel(color.name)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
