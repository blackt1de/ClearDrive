//
//  ClearCodesFlow.swift
//  ClearDrive
//
//  Clearing codes. OFF, and nothing in the app can send it: `ClearCodes.isEnabled` is false,
//  no page links here while it is, and the only sender there is refuses. It stays so until it
//  has been tested on a car, through the engine's own address only.
//

import SwiftUI

enum ClearCodes {
    static let isEnabled = false

    enum Sent: Equatable { case refused, sent, failed }

    /// What may be known before anything could be sent.
    struct Facts: Equatable {
        /// A scan of this car was saved since the app opened.
        var hasScanThisSession = false
        var isConnected = false
        /// Nil is unknown, which blocks.
        var speed: Double?
        var rpm: Double?
        /// The person says the engine is off and the ignition is on.
        var isEngineOffConfirmed = false
        var areStoredReadable = false
        var arePendingReadable = false
        var arePermanentReadable = false
        var isReadinessReadable = false
        var isFreezeFrameReadable = false
        var verdict: SafetyRating?
    }

    /// Why clearing is not allowed. Empty when nothing is in the way.
    static func blocks(_ facts: Facts) -> [String] {
        var out: [String] = []
        if !facts.hasScanThisSession { out.append("Scan the car first. The scan is the only record of what is about to be erased.") }
        if !facts.isConnected { out.append("Connect the adapter.") }
        if facts.speed == nil { out.append("The car's speed is not known.") }
        if let speed = facts.speed, speed != 0 { out.append("The car is moving.") }
        if facts.rpm == nil { out.append("The engine's speed is not known.") }
        if let rpm = facts.rpm, rpm != 0 { out.append("The engine is running. Turn it off and turn the ignition on.") }
        if !facts.isEngineOffConfirmed { out.append("Confirm that the engine is off and the ignition is on.") }
        if !facts.areStoredReadable { out.append("The stored codes could not be read.") }
        if !facts.arePendingReadable { out.append("The pending codes could not be read.") }
        if !facts.arePermanentReadable { out.append("The permanent codes could not be read.") }
        if !facts.isReadinessReadable { out.append("Readiness could not be read.") }
        if !facts.isFreezeFrameReadable { out.append("The freeze frame could not be read.") }
        switch facts.verdict {
        case .critical: out.append("The verdict is Stop. Codes are not cleared on a car that should not be driven.")
        case .insufficientData, nil: out.append("There was not enough data for a verdict.")
        case .safe, .caution: break
        }
        return out
    }

    static let warnings = [
        "It erases the freeze frame, the record of what the car was doing when the code was stored.",
        "It resets readiness. The car can fail an emissions test until its checks have finished again, which takes driving.",
        "It repairs nothing. The warning light goes out and the fault stays.",
        "The code may come back."
    ]

    enum After: String, Equatable {
        case notFound = "not found now", still = "still there", unknown = "could not confirm"
    }

    /// What a second read says about each code. A read that failed confirms nothing.
    static func after(_ before: [String], now: [String]?) -> [(code: String, after: After)] {
        before.map { code in (code, now.map { $0.contains(code) ? .still : .notFound } ?? .unknown) }
    }

    /// The word kept in the car's history.
    static let event = "codes cleared by you"

    /// The only way through. Off, or with anything in the way, the sender is never called.
    static func run(_ facts: Facts, sender: any ClearCodesSender, isEnabled: Bool? = nil) async -> Sent {
        guard isEnabled ?? Self.isEnabled, blocks(facts).isEmpty else { return .refused }
        return await sender.send()
    }
}

protocol ClearCodesSender {
    func send() async -> ClearCodes.Sent
}

/// The only sender in the app. It has no adapter and cannot reach one.
struct RefusingClearCodes: ClearCodesSender {
    func send() async -> ClearCodes.Sent { .refused }
}

struct ClearCodesFlow: View {
    let session: AdvancedSession
    let isScanFromThisSession: Bool
    var onCleared: (Date) -> Void = { _ in }
    private let sender: any ClearCodesSender = RefusingClearCodes()

    @State private var isEngineOff = false
    @State private var asksPlainly = false
    @State private var outcome: ClearCodes.Sent?
    @State private var before: [String] = []
    @State private var clearedAt: Date?
    @Environment(\.dismiss) private var dismiss

    private var facts: ClearCodes.Facts {
        let report = session.car
        func number(_ pid: String) -> Double? {
            guard let reading = session.reading(pid), reading.freshness == .fresh, case .number(let value) = reading.value else { return nil }
            return value
        }
        return ClearCodes.Facts(
            hasScanThisSession: isScanFromThisSession && session.scan != nil && !session.isOtherCar,
            isConnected: session.source == .live && session.status == .ready,
            speed: number("0D"), rpm: number("0C"), isEngineOffConfirmed: isEngineOff,
            areStoredReadable: report.stored.value != nil, arePendingReadable: report.pending.value != nil,
            arePermanentReadable: report.permanent.value != nil, isReadinessReadable: report.readiness.value != nil,
            isFreezeFrameReadable: report.freeze.value != nil, verdict: session.scan?.safetyRating)
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline) {
                        Prose("Clear codes", .name).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        HeaderButton("Done") { dismiss() }
                    }
                    .padding(.top, 14)
                    if let outcome { result(outcome) } else { ask }
                }
                .padding(.horizontal, Measure.margin)
                .padding(.bottom, 32)
            }
            .environment(\.readingWidth, proxy.size.width - 2 * Measure.margin)
        }
        .background(AdvancedLook.sheet)
        .presentationDragIndicator(.visible)
        .confirmationDialog("Clear the codes?", isPresented: $asksPlainly, titleVisibility: .visible) {
            Button("Clear codes", role: .destructive) { confirm() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This erases the freeze frame and readiness. It repairs nothing.")
        }
    }

    @ViewBuilder private var ask: some View {
        let blocks = ClearCodes.blocks(facts)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(ClearCodes.warnings.enumerated()), id: \.offset) { index, warning in
                if index > 0 { Hairline() }
                Prose(warning).padding(.vertical, Measure.rowPadding)
            }
            Hairline()
            Toggle(isOn: $isEngineOff) { Prose("The engine is off and the ignition is on") }
                .tint(Palette.fill)
                .padding(.vertical, 10)
            Hairline()
            if !ClearCodes.isEnabled {
                Remark("Clearing is off in this version. It has not been tested on a car.")
            } else if !blocks.isEmpty {
                SubHeading("Not yet").padding(.top, Measure.section)
                ForEach(blocks, id: \.self) { Prose($0).padding(.top, 10) }
            }
            let isAllowed = ClearCodes.isEnabled && blocks.isEmpty
            HoldButton(title: "Hold to clear", isEnabled: isAllowed) { confirm() }
                .padding(.top, Measure.section)
            LinkButton("Confirm without holding", .label) { asksPlainly = true }
                .disabled(!isAllowed)
                .opacity(isAllowed ? 1 : 0.6)
        }
        .padding(.top, 6)
    }

    @ViewBuilder private func result(_ outcome: ClearCodes.Sent) -> some View {
        switch outcome {
        case .refused: Remark("Nothing was sent to the car.")
        case .failed: Remark("The car did not accept it. Nothing is known to have changed.")
        case .sent:
            ForEach(ClearCodes.after(before, now: reread), id: \.code) { item in
                LedgerRow(label: item.code, value: item.after.rawValue.prefix(1).uppercased() + item.after.rawValue.dropFirst())
                Hairline()
            }
            Remark("A code that is not found now may come back when the car runs its check again.")
        }
    }

    /// The stored codes, only if they were read after clearing.
    private var reread: [String]? {
        guard let clearedAt, let read = session.car.time("03"), read > clearedAt else { return nil }
        return session.car.stored.value
    }

    private func confirm() {
        before = session.car.stored.value ?? []
        let facts = facts
        Task {
            let sent = await ClearCodes.run(facts, sender: sender)
            if sent == .sent {
                clearedAt = Date()
                onCleared(Date())
                session.refresh(.codes)
            }
            outcome = sent
        }
    }
}

/// Filled while it is held; lets go if the finger does.
private struct HoldButton: View {
    let title: String
    let isEnabled: Bool
    let action: () -> Void

    static let seconds = 2.0
    @State private var isHeld = false
    @ScaledMetric(relativeTo: .body) private var height = Measure.button

    var body: some View {
        Prose(title)
            .foregroundStyle(Palette.onFill)
            .frame(maxWidth: .infinity, minHeight: min(height, 76))
            .background {
                ZStack(alignment: .leading) {
                    Palette.fill
                    Palette.zoneStop.opacity(0.55).scaleEffect(x: isHeld ? 1 : 0, anchor: .leading)
                }
                .clipShape(.rect(cornerRadius: Measure.buttonRadius, style: .continuous))
            }
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(.rect)
            .onLongPressGesture(minimumDuration: Self.seconds, maximumDistance: 40) {
                guard isEnabled else { return }
                Feedback.play(.delete)
                action()
            } onPressingChanged: { pressing in
                guard isEnabled else { return }
                if pressing { Feedback.play(.press) }
                withAnimation(pressing ? .linear(duration: Self.seconds) : Motion.press) { isHeld = pressing }
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Use Confirm without holding instead")
            .allowsHitTesting(isEnabled)
    }
}
