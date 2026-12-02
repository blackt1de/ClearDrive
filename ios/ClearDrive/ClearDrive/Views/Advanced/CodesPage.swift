//
//  CodesPage.swift
//  ClearDrive
//
//  Stored, pending and permanent codes with how well each definition is known and the bytes
//  the car sent, then which of the car's own checks have finished.
//

import SwiftUI

struct CodesPage: View {
    let session: AdvancedSession
    /// Opens clearing. Not reachable while clearing is off.
    let clear: () -> Void

    @State private var opened: String?

    private var report: CarReport { session.report }

    var body: some View {
        PageColumn(session: session, page: .codes) {
            StatusLine(session: session)
            if session.source == .none {
                NotConnected()
            } else {
                codes
                readiness
                if ClearCodes.isEnabled, session.source == .live {
                    LinkButton("Clear codes", action: clear).padding(.top, 22)
                }
            }
        }
    }

    @ViewBuilder private var codes: some View {
        if let all = report.scanCodes {
            GroupLine(title: "Codes in this scan", detail: all.isEmpty ? "None" : "\(all.count)", isFirst: true)
            rows(all, "scan", command: nil)
            Remark("This scan did not keep stored and pending codes apart.")
        } else {
            section("Stored", report.stored, command: "03", isFirst: true, none: "None")
            section("Pending", report.pending, command: "07", none: "None")
            section("Permanent", report.permanent, command: "0A", none: "None")
        }
    }

    @ViewBuilder private func section(_ title: String, _ part: CarReport.Part<[String]>, command: String, isFirst: Bool = false, none: String) -> some View {
        switch part {
        case .notAsked:
            GroupLine(title: title, detail: waiting, isFirst: isFirst)
        case .notSupported:
            GroupLine(title: title, detail: "Not reported", isFirst: isFirst)
            Remark("This car does not report \(title.lowercased()) codes.")
        case .unreadable:
            GroupLine(title: title, detail: "Unavailable", isFirst: isFirst)
            Remark("The \(title.lowercased()) codes could not be read. That does not mean there are none.")
            reply(command)
        case .read(let codes):
            GroupLine(title: title, detail: codes.isEmpty ? none : "\(codes.count)", isFirst: isFirst)
            rows(codes, title, command: command)
        }
    }

    private var waiting: String { session.source == .stored ? "Not recorded" : session.busy == .codes ? "Reading" : session.status == .preparing ? "Waiting" : "Not read" }

    @ViewBuilder private func rows(_ codes: [String], _ list: String, command: String?) -> some View {
        ForEach(Array(codes.enumerated()), id: \.element) { index, code in
            if index > 0 { Hairline() }
            CodeRow(code: code, list: list, definition: session.scan?.codeDefinitions.first { $0.code == code },
                    description: session.scan?.codes.first { $0.code == code }?.description,
                    reply: command.flatMap { command in report.replies[command]?.text.map { session.shield.shown(command: command, reply: $0) } },
                    isOpen: opened == list + code) { opened = opened == list + code ? nil : list + code }
        }
    }

    @ViewBuilder private func reply(_ command: String) -> some View {
        if let text = report.replies[command]?.text {
            Bytes(session.shield.shown(command: command, reply: text), color: Palette.subtext).padding(.bottom, 6)
        }
    }

    // MARK: Readiness

    @ViewBuilder private var readiness: some View {
        switch report.readiness {
        case .notAsked: GroupLine(title: "Readiness", detail: waiting)
        case .notSupported:
            GroupLine(title: "Readiness", detail: "Not reported")
            Remark("This car does not report which of its checks have finished.")
        case .unreadable:
            GroupLine(title: "Readiness", detail: "Unavailable")
            Remark("The readiness reply could not be read.")
        case .read(let now):
            GroupLine(title: "Readiness", detail: now.monitors.isEmpty ? "None listed" : "\(now.ready) of \(now.monitors.count) ready")
            ForEach(now.monitors) { monitor in
                LedgerRow(label: monitor.name, value: monitor.isReady ? "Ready" : "Not ready", remark: thisDrive(monitor))
                Hairline()
            }
            if let lamp = now.lamp {
                LedgerRow(label: "Warning light", value: lamp ? "On" : "Off",
                          remark: now.codeCount.map { ", \($0) \($0 == 1 ? "code" : "codes") counted" } ?? "")
            }
            Remark("Ready means the check has finished since codes were last cleared. It does not mean it passed.")
        }
    }

    /// Whether the same check has also finished since the engine was started.
    private func thisDrive(_ monitor: Readiness.Monitor) -> String {
        guard let drive = report.thisDrive.value?.monitors.first(where: { $0.key == monitor.key }) else { return "" }
        return drive.isReady ? ", done this drive" : ", not this drive"
    }
}

private struct CodeRow: View {
    let code: String
    let list: String
    let definition: CodeDefinition?
    let description: String?
    let reply: String?
    let isOpen: Bool
    let toggle: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    private var text: String {
        if let text = definition?.description, !text.isEmpty { return text }
        if let description, !description.isEmpty { return description }
        return "No definition available"
    }

    private var tier: String {
        let known = definition?.tierLabel ?? (description?.isEmpty == false ? "From the saved scan" : "Not looked up. A scan looks it up.")
        return list == "Pending" ? "Seen once, not confirmed yet. " + known : known
    }

    var body: some View {
        Unfolding(isOpen: isOpen, label: "\(code), \(text), \(tier)", toggle: toggle) {
            let isLarge = typeSize.isAccessibilitySize
            let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 16))
            layout {
                Prose(code, .strong).frame(width: isLarge ? nil : 62, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Prose(text).multilineTextAlignment(.leading)
                    Prose(tier, .label).foregroundStyle(Palette.subtext).multilineTextAlignment(.leading)
                }
            }
            .padding(.vertical, 12)
        } more: {
            VStack(alignment: .leading, spacing: 6) {
                if let caveat = definition?.caveat { Prose(caveat, .label).foregroundStyle(Palette.subtext) }
                if let definition { Prose("Source: \(definition.source)", .label).foregroundStyle(Palette.subtext) }
                if let bytes = CarReport.bytes(of: code) { pair("Bytes", bytes) }
                if let reply { pair("Reply", reply) }
            }
            .padding(.leading, typeSize.isAccessibilitySize ? 0 : 78)
        }
        .accessibilityIdentifier("advanced.code.\(code)")
    }

    private func pair(_ label: String, _ bytes: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Prose(label, .label).foregroundStyle(Palette.subtext)
            Bytes(bytes)
        }
    }
}
