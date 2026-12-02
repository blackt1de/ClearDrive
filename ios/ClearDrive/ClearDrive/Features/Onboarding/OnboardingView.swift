//
//  OnboardingView.swift
//  ClearDrive
//
//  The first-run screens: what ClearDrive does, the adapter and where the port usually is,
//  Bluetooth before the phone asks, and the first scan or the sample car. Every one can be
//  skipped, swiped and turned around. Nothing that uses Bluetooth exists until its own button.
//

import SwiftUI

struct OnboardingView: View {
    @State private var model: OnboardingModel
    @State private var place = OnboardingPlace()
    @State private var position: OnboardingModel.Page?
    @State private var isSavingPower = false
    @State private var movedByButton = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    /// `onFinish` hears `.scan` when the person wants to scan now, `.skipped` when they left.
    init(permission: any BluetoothPermitting, gate: OnboardingGate = OnboardingGate(), startingAt page: OnboardingModel.Page = .welcome,
         onFinish: @escaping (OnboardingModel.Outcome) -> Void) {
        _model = State(initialValue: OnboardingModel(permission: permission, gate: gate, startingAt: page, onFinish: onFinish))
        _position = State(initialValue: page)
    }

    private var isLarge: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        GeometryReader { proxy in
            let plan = WidePlan(proxy, isLargeText: isLarge)
            let column = plan.column
            let unit = plan.scaleUnit(keeping: 120, isLargeText: isLarge)
            VStack(spacing: 0) {
                top.frame(maxWidth: plan.isWide ? .infinity : Measure.column)
                ZStack(alignment: .top) {
                    pages(stage: plan.kind == .beside ? 24 : plan.kind == .stacked ? max(stageHeight(unit), plan.secondary.minY - 52) : stageHeight(unit), plan)
                    OnboardingStage(model: model, place: place, unit: unit, showsWords: !isLarge, reduceMotion: reduceMotion)
                        .stageSide(plan)
                        .animation(reduceMotion ? Motion.fade : nil, value: model.page)
                        .allowsHitTesting(model.page == .welcome)
                }
                bottom.wordsSide(plan)
            }
            .environment(\.readingWidth, column - Measure.margin * 2)
            .frame(maxWidth: .infinity)
        }
        .accessibilityHidden(true, isEnabled: model.showsSample)
        .background { QuietRoom() }
        .featureDark()
        .modifier(LowPower(isOn: $isSavingPower))
        .task { await arrive() }
        .onChange(of: position) { _, new in
            guard let new, new != model.page else { return }
            model.page = new
            if !movedByButton { Feedback.play(.detent) }
            movedByButton = false
        }
        .onChange(of: model.page) { _, page in
            if position != page { position = page }
            if page == .bluetooth { search() }
        }
        .onChange(of: model.bluetooth) { _, access in answered(access) }
        .onChange(of: scenePhase) { _, phase in if phase == .active { model.refreshBluetooth() } }
        .fullScreenCover(isPresented: $model.showsSample) { SampleCarView() }
    }

    private func stageHeight(_ unit: CGFloat) -> CGFloat { (isLarge ? 292 : 286) * unit }

    // MARK: Top

    private var top: some View {
        HStack {
            Text("ClearDrive")
                .font(.body.weight(.semibold))
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button(model.page == .ready ? "Done" : "Skip") { model.finish(model.page == .ready ? .done : .skipped) }
                .font(.body)
                .foregroundStyle(Palette.ink)
                .frame(minWidth: Measure.target, minHeight: Measure.target, alignment: .trailing)
                .contentShape(.rect)
                .buttonStyle(PressStyle())
                .accessibilityIdentifier("onboard.skip")
                .accessibilityHint("Goes to the app. You can scan any time.")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, Measure.margin)
        .frame(minHeight: 52)
    }

    // MARK: Pages

    private func pages(stage: CGFloat, _ plan: WidePlan) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(OnboardingModel.Page.allCases) { page in
                    ScrollView {
                        content(page)
                            .padding(.horizontal, Measure.margin)
                            .padding(.bottom, 24)
                            .frame(maxWidth: Measure.column, alignment: .leading)
                            .wordsSide(plan)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollIndicators(.hidden)
                    .scrollEdgeEffectHidden(true, for: .all)
                    .padding(.top, stage)
                    .containerRelativeFrame(.horizontal)
                    .scrollTransition(.interactive, axis: .horizontal) { [isCalm] view, phase in
                        view.opacity(1 - abs(phase.value))
                            .rotation3DEffect(.degrees(isCalm ? 0 : phase.value * -7), axis: (0, 1, 0),
                                              anchor: phase.value < 0 ? .trailing : .leading, perspective: 0.35)
                    }
                    .accessibilityHidden(true, isEnabled: page != model.page)
                    .id(page)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
        .scrollIndicators(.hidden)
        .scrollPosition(id: $position)
        .scrollEdgeEffectHidden(true, for: .all)
        .onScrollGeometryChange(for: Double.self) { ($0.contentOffset.x + $0.contentInsets.leading) / max($0.contentSize.width / Double(OnboardingModel.Page.allCases.count), 1) } action: { _, new in place.progress = new }
    }

    private var isCalm: Bool { reduceMotion || isSavingPower }

    @ViewBuilder
    private func content(_ page: OnboardingModel.Page) -> some View {
        switch page {
        case .welcome:
            VStack(alignment: .leading, spacing: 16) {
                text("Know what your car is telling you",
                     "Plug in, scan, and read one plain answer: OK, Caution or Stop. Whatever a scan could not read is shown as Unavailable, never guessed.")
                if isLarge {
                    VStack(alignment: .leading, spacing: 0) {
                        Hairline()
                        LedgerRow(label: "Example, drag the needle", value: model.example.title)
                    }
                    .accessibilityHidden(true)
                }
            }
        case .port:
            VStack(alignment: .leading, spacing: 16) {
                text("Find the port", "The adapter plugs into the OBD-II port, usually under the dash near the steering wheel. Your owner's manual shows the exact place.")
                VStack(alignment: .leading, spacing: 0) {
                    Hairline()
                    fact {
                        PortMouth()
                            .stroke(Palette.ink, lineWidth: 1.4)
                            .overlay { PortPins().fill(Palette.ink) }
                            .frame(width: 46, height: 19)
                            .accessibilityHidden(true)
                    } words: {
                        Prose("Look for a socket with two rows of eight pins", .label)
                    }
                    Hairline()
                    fact { EmptyView() } words: {
                        Prose("You need a Bluetooth LE adapter for that port, sold separately", .label)
                    }
                }
            }
        case .bluetooth:
            VStack(alignment: .leading, spacing: 16) {
                text("Bluetooth, for the adapter only", model.bluetoothAdvice)
                VStack(alignment: .leading, spacing: 0) {
                    if isLarge {
                        Hairline()
                        LedgerRow(label: "Bluetooth", value: model.bluetoothLine)
                    }
                    Hairline()
                    LedgerRow(label: "Notifications", value: "Only if you set a reminder")
                }
            }
            .contentTransition(.opacity)
            .animation(Motion.fade, value: model.bluetooth)
        case .ready:
            VStack(alignment: .leading, spacing: 16) {
                text("Ready when you are", "Plug the adapter in, turn the ignition on, and scan.")
                VStack(alignment: .leading, spacing: 0) {
                    Hairline()
                    fact { EmptyView() } words: {
                        VStack(alignment: .leading, spacing: 2) {
                            Prose("No adapter yet?")
                            Prose("The sample car shows a whole result with made-up data. Nothing is saved or sent.", .label)
                                .foregroundStyle(Palette.subtext)
                        }
                    }
                }
            }
        }
    }

    private func text(_ title: String, _ line: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Prose(title, .verdict)
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            Prose(line)
                .foregroundStyle(Palette.subtext)
        }
    }

    private func fact<Mark: View, Words: View>(@ViewBuilder mark: () -> Mark, @ViewBuilder words: () -> Words) -> some View {
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        return layout {
            mark()
            words().foregroundStyle(Palette.ink)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: Bottom

    private var bottom: some View {
        let main = model.mainAct(model.page), second = model.secondAct(model.page)
        return VStack(spacing: 4) {
            if isLarge { Hairline().padding(.horizontal, -Measure.margin) }
            StepTicks(model: model, place: place, reduceMotion: reduceMotion)
                .padding(.top, 8)
                .padding(.bottom, 10)
            Button { act(main) } label: {
                Text(model.title(main, isMain: true)).contentTransition(.opacity)
            }
            .buttonStyle(MainButtonStyle())
            .disabled(model.isAsking)
            .accessibilityIdentifier("onboard.main")
            ZStack {
                // Its room is kept where there is no second thing to do.
                Text(verbatim: " ").font(.body).frame(minHeight: Measure.target).accessibilityHidden(true)
                if let second {
                    Button { act(second) } label: {
                        Text(model.title(second, isMain: false))
                            .font(.body)
                            .foregroundStyle(Palette.link)
                            .multilineTextAlignment(.center)
                            .contentTransition(.opacity)
                            .frame(maxWidth: .infinity, minHeight: Measure.target)
                            .contentShape(.rect)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityIdentifier("onboard.second")
                    .transition(.opacity)
                }
            }
        }
        .animation(Motion.fade, value: main)
        .animation(Motion.fade, value: second)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.horizontal, Measure.margin)
        .padding(.bottom, 6)
        .frame(maxWidth: Measure.column)
    }

    private func act(_ act: OnboardingModel.Act) {
        switch act {
        case .next: advance()
        case .askBluetooth: Task { await model.askBluetooth() }
        case .openSettings: if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        case .scan: model.finish(.scan)
        case .sample: model.openSample()
        }
    }

    private func advance() {
        guard let next = model.page.next else { return }
        movedByButton = true
        if reduceMotion {
            position = next
        } else {
            withAnimation(Motion.unfold) { position = next }
        }
    }

    // MARK: Movements, each once

    private func arrive() async {
        Feedback.prepare()
        guard place.drawn == 0 else { return }
        let end = VerdictScale.needleAngle(for: model.example) ?? ScaleMeasure.rest
        guard !isCalm, model.page == .welcome else {
            place.drawn = 1
            place.needle = end
            place.lit = 1
            if model.page == .bluetooth { search() }
            return
        }
        try? await Task.sleep(for: .milliseconds(40))
        withAnimation(.easeOut(duration: Motion.draw.length)) { place.drawn = 1 }
        withAnimation(Motion.threadNeedle.delay(Motion.sweep.start)) { place.needle = end }
        withAnimation(.easeOut(duration: Motion.light.length).delay(Motion.light.start)) { place.lit = 1 }
        try? await Task.sleep(for: .seconds(Motion.sweep.start + 0.4))
        if !Task.isCancelled, model.page == .welcome { Feedback.play(.needle(model.example)) }
    }

    /// The scale looks along itself once, as the app will look for the adapter.
    private func search() {
        if model.bluetooth == .allowed { place.filled = 1 }
        guard !isCalm, model.bluetooth != .allowed else { return }
        place.band = 0
        place.bandShown = 1
        withAnimation(.easeInOut(duration: 1.1).delay(0.15)) { place.band = 1 }
        withAnimation(Motion.fade.delay(1.1)) { place.bandShown = 0 }
    }

    private func answered(_ access: BluetoothAccess) {
        if access == .allowed {
            withAnimation(isCalm ? Motion.fade : Motion.trace) { place.filled = 1 }
            Feedback.play(.stageDone)
        } else {
            withAnimation(Motion.fade) { place.filled = 0 }
        }
    }
}
