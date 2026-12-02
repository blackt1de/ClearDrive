//
//  AdapterScreen.swift
//  ClearDrive
//
//  Finding and connecting the adapter. The scale searches while the phone does, and fills when
//  the adapter answers. The Bluetooth work and the adapter's own setup are the manager's.
//

import SwiftUI

/// The adapter as the screen shows it.
struct AdapterState: Equatable {
    enum Step: Equatable { case asking, idle, looking, connecting, connected, settingUp, ready, problem(String) }

    struct Device: Identifiable, Equatable {
        let id: UUID
        let name: String
        let rssi: Int
        let isLikely: Bool

        /// Bluetooth reports 127 when it does not know.
        var signal: String {
            switch rssi {
            case 0...: "Signal unknown"
            case (-60)...: "Strong signal"
            case (-80)..<(-60): "Fair signal"
            default: "Weak signal"
            }
        }
    }

    var step: Step
    var devices: [Device]
    /// The connected adapter's name.
    var name: String?

    var likely: [Device] { devices.filter(\.isLikely) }
    var others: [Device] { devices.filter { !$0.isLikely } }

    var title: String {
        switch step {
        case .asking: "Find your adapter"
        case .idle: devices.isEmpty ? "Nothing found" : "Choose your adapter"
        case .looking: "Looking nearby"
        case .connecting: "Connecting"
        case .connected: name ?? "Connected"
        case .settingUp: "Setting up"
        case .ready: "Connected"
        case .problem: "That didn't work"
        }
    }

    var advice: String {
        switch step {
        case .asking: "Your phone asks about Bluetooth next. ClearDrive uses it only to find your adapter and read the car through it."
        case .idle: devices.isEmpty ? "Plug the adapter in under the dash and turn the ignition on." : "Tap the one plugged into your car."
        case .looking: "Plug the adapter in under the dash and turn the ignition on."
        case .connecting: "Keep your phone near the car."
        case .connected: "It is connected but not set up yet."
        case .settingUp: "The adapter is starting. This takes a few seconds."
        case .ready: name.map { "\($0) is ready." } ?? "The adapter is ready."
        case .problem(let what): what
        }
    }

    /// What happened to an attempt, in the person's words.
    static func words(for error: String) -> String {
        switch error {
        case "Bluetooth is turned off": "Bluetooth is off. Turn it on in Control Center, then try again."
        case "Bluetooth permission denied": "ClearDrive isn't allowed to use Bluetooth. Turn it on in Settings, then try again."
        case "Bluetooth not supported": "This device can't connect to a Bluetooth adapter."
        case "Bluetooth is not available": "Bluetooth isn't ready. Check that it is on, then try again."
        case "Failed to connect to device": "The adapter didn't answer. Move closer, or unplug it and plug it back in."
        case "Failed to discover services": "That device isn't an adapter ClearDrive can use."
        case "Failed to initialize adapter": "The adapter didn't start. Unplug it, plug it back in, and try again."
        default: error
        }
    }
}

struct AdapterScreen: View {
    let close: () -> Void

    @EnvironmentObject private var obd: OBDManager
    @State private var isSettingUp = false
    @State private var problem: String?
    @State private var wanted: String?
    /// The person has not been told why Bluetooth is about to be asked for.
    @State private var explains = OBDManager.isBluetoothUnasked

    var body: some View {
        AdapterPage(state: state, close: close, look: look, stop: { obd.stopScanning() }, connect: connect, setUp: setUp, disconnect: { obd.disconnect() })
            .onAppear { if !explains, obd.connectionState == .disconnected { look() } }
            .onDisappear { if obd.connectionState == .scanning { obd.stopScanning() } }
            .onChange(of: obd.connectionState) { old, new in
                if new == .connected, old != .connected { setUp() }
                if old == .connecting, new == .disconnected, problem == nil { problem = obd.lastError ?? "Failed to connect to device" }
            }
            .onChange(of: obd.lastError) { _, error in if let error { problem = error } }
    }

    private var state: AdapterState {
        #if DEBUG
        if let shown = AppFixtures.adapter { return shown }
        #endif
        let devices = obd.discoveredDevices.map { AdapterState.Device(id: $0.id, name: $0.name, rssi: $0.rssi, isLikely: $0.isLikelyOBD) }
        return AdapterState(step: step, devices: devices, name: obd.connectedDevice?.name ?? wanted)
    }

    private var step: AdapterState.Step {
        if explains { return .asking }
        if isSettingUp { return .settingUp }
        if obd.connectionState == .ready { return .ready }
        if let problem { return .problem(AdapterState.words(for: problem)) }
        return switch obd.connectionState {
        case .scanning: .looking
        case .connecting: .connecting
        case .connected: .connected
        case .ready: .ready
        case .error(let message): .problem(AdapterState.words(for: message))
        case .disconnected: .idle
        }
    }

    private func look() {
        explains = false
        problem = nil
        obd.lastError = nil
        obd.startScanning()
        // It says so when it cannot look.
        if obd.connectionState != .scanning { problem = obd.lastError ?? "Bluetooth is not available" }
    }

    private func connect(_ device: AdapterState.Device) {
        guard let found = obd.discoveredDevices.first(where: { $0.id == device.id }) else { return }
        problem = nil
        obd.lastError = nil
        wanted = device.name
        obd.stopScanning()
        obd.connect(to: found)
    }

    private func setUp() {
        guard !isSettingUp, obd.connectionState == .connected else { return }
        problem = nil
        isSettingUp = true
        Task {
            let worked = await obd.initializeAdapter()
            isSettingUp = false
            if worked { Feedback.play(.stageDone) } else { problem = "Failed to initialize adapter" }
        }
    }
}

struct AdapterPage: View {
    let state: AdapterState
    let close: () -> Void
    let look: () -> Void
    let stop: () -> Void
    let connect: (AdapterState.Device) -> Void
    let setUp: () -> Void
    let disconnect: () -> Void

    @State private var showsHelp = false
    @State private var showsOthers = false
    @State private var shown = ScaleLook.blank
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.foldGap) private var fold

    private var isLooking: Bool { state.step == .looking || state.step == .connecting || state.step == .settingUp }

    var body: some View {
        GeometryReader { proxy in
            let plan = WidePlan(proxy, isLargeText: typeSize.isAccessibilitySize, foldGap: fold)
            let unit = plan.isWide ? max(0.42, min(plan.stage / ScaleMeasure.width, (plan.primary.height - 230) / 176, 1.35))
                                   : min(plan.stage / ScaleMeasure.width, 1.2) * (typeSize.isAccessibilitySize ? 0.7 : 1)
            let top = plan.isWide ? max(0, (plan.primary.height - 176 * unit - 210) * 0.4) : 0
            PanePage(plan: plan, insets: proxy.safeAreaInsets, top: top, lightAt: top + 220, unit: unit, strength: 0.7, foot: 30) {
                VStack(spacing: 0) {
                    ScreenTitle(title: "Adapter") { if !plan.isWide { done } }
                        .padding(.top, 12)
                        .frame(width: plan.stage)
                    scale(unit)
                    words
                }
            } band: {
                EmptyView()
            } answer: {
                actions
            } rows: {
                list
            }
            .overlay(alignment: .topTrailing) { if plan.isWide { done.padding(.horizontal, Measure.margin).frame(minHeight: HeroMetrics.bar) } }
        }
        .animation(Motion.calm(Motion.arrive, reduceMotion), value: state)
        .onChange(of: state.step, initial: true) { _, step in move(step) }
    }

    private var done: some View {
        TextLink("Done", tone: Palette.ink, action: close).accessibilityIdentifier("adapter.done")
    }

    private func scale(_ unit: CGFloat) -> some View {
        ZStack(alignment: .top) {
            StageScale(look: shown, unit: unit)
            if isLooking, !reduceMotion {
                Searching(unit: unit)
                    .transition(.opacity)
            }
        }
        .frame(height: 176 * unit, alignment: .top)
        .padding(.top, 8)
    }

    private func move(_ step: AdapterState.Step) {
        var next = ScaleLook.blank
        if step == .ready { next = .scanning(1) }
        if isLooking, reduceMotion { next = .searching(0.5) }
        withAnimation(Motion.calm(Motion.fill, reduceMotion)) { shown = next }
    }

    private var words: some View {
        VStack(spacing: 6) {
            Prose(state.title, .verdict)
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits([.isHeader, .updatesFrequently])
                .accessibilityIdentifier("adapter.title")
            Prose(state.advice).foregroundStyle(Palette.subtext)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Measure.margin + 10)
        .padding(.top, -34)
        .padding(.bottom, 20)
    }

    @ViewBuilder
    private var actions: some View {
        VStack(spacing: 4) {
            switch state.step {
            case .asking:
                Button("Continue", action: look).buttonStyle(MainButtonStyle()).accessibilityIdentifier("adapter.continue")
            case .idle, .problem:
                Button("Look again", action: look).buttonStyle(MainButtonStyle()).accessibilityIdentifier("adapter.look")
            case .connected:
                Button("Set up", action: setUp).buttonStyle(MainButtonStyle())
                TextLink("Disconnect", action: disconnect)
            case .ready:
                Button("Done", action: close).buttonStyle(MainButtonStyle())
                TextLink("Disconnect", action: disconnect)
            case .looking: TextLink("Stop looking", action: stop)
            case .connecting: TextLink("Cancel", action: disconnect)
            case .settingUp: EmptyView()
            }
        }
        .padding(.horizontal, Measure.margin)
        .padding(.bottom, 16)
    }

    private var isChoosing: Bool {
        switch state.step {
        case .asking, .idle, .looking, .problem: true
        default: false
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            if isChoosing {
                ForEach(state.likely) { device in
                    AppRow(title: device.name, detail: device.signal, value: "Connect", isLink: true) { connect(device) }
                        .transition(.opacity)
                }
                if !state.others.isEmpty {
                    AppRow(title: "Other Bluetooth devices", detail: showsOthers ? nil : "\(state.others.count) nearby") {
                        withAnimation(Motion.unfold) { showsOthers.toggle() }
                    }
                    if showsOthers {
                        ForEach(state.others) { device in
                            AppRow(title: device.name, detail: device.signal, value: "Connect", isLink: true) { connect(device) }
                        }
                    }
                }
                AppRow(title: "Can't find it?", detail: showsHelp ? nil : "Where the port is, and what to try") {
                    withAnimation(Motion.unfold) { showsHelp.toggle() }
                }
                .accessibilityIdentifier("adapter.help")
                if showsHelp { AdapterSteps().padding(.bottom, 12).transition(.opacity) }
            }
            if isChoosing { Hairline() }
        }
        .padding(.horizontal, Measure.margin)
    }
}

/// How to plug the adapter in.
struct AdapterSteps: View {
    private let steps = [
        "Plug the adapter into your car's OBD-II port. It is usually under the dashboard, near the steering wheel.",
        "Turn the ignition to ON. The engine can be off.",
        "Wait for the adapter's light to come on.",
        "Keep your phone in the car and tap Look again.",
        "Choose your adapter from the list. If another phone or app is using it, close that first."
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Prose("\(index + 1)", .label).foregroundStyle(Palette.link).frame(minWidth: 14, alignment: .leading)
                    Prose(step, .label).foregroundStyle(Palette.ink)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }
}

/// The lit stretch going back and forth, only while something is being looked for.
private struct Searching: View {
    let unit: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60)) { timeline in
            let swing = (1 - cos(timeline.date.timeIntervalSinceReferenceDate * 2.1)) / 2
            BandOnly(place: 0.08 + 0.84 * swing, unit: unit, opacity: 1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
