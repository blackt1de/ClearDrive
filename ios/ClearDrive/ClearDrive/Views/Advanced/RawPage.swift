//
//  RawPage.swift
//  ClearDrive
//
//  Every command and reply this session, as sent, with the VIN hidden until it is asked for.
//

import SwiftUI

struct RawPage: View {
    let session: AdvancedSession

    /// Entries shown before asking for the rest.
    static let first = 12

    @State private var revealsVIN = false
    @State private var showsAll = false
    @State private var showsSupported = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var report: CarReport { session.report }

    var body: some View {
        PageColumn(session: session, page: .raw, showsRefresh: false) {
            StatusLine(session: session)
            if session.source == .none {
                NotConnected()
            } else {
                // Nothing is read from this directly: it only says the log has grown. Not followed
                // while another page is in front.
                let _ = session.page == .raw ? session.trafficVersion : 0
                traffic
                facts
            }
        }
    }

    private var entries: [TrafficEntry] {
        session.source == .stored ? session.kept?.entries ?? [] : session.link?.traffic.entries ?? []
    }

    @ViewBuilder private var traffic: some View {
        let all = entries
        if all.isEmpty {
            Remark(session.source == .stored ? "The traffic was not kept with this scan." : "Nothing sent yet.")
        } else {
            let shown = showsAll ? all : Array(all.suffix(Self.first))
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(shown) { entry in RawRow(entry: entry, reply: session.shield.shown(command: entry.command, reply: entry.reply, reveals: revealsVIN)) }
            }
            .padding(.top, 10)
            if all.count > Self.first {
                LinkButton(showsAll ? "Show the last \(Self.first)" : "Show all \(all.count)", .label) {
                    Feedback.play(.row)
                    withAnimation(reduceMotion ? Motion.fade : Motion.unfold) { showsAll.toggle() }
                }
            }
        }
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline().padding(.top, 8)
            LedgerRow(label: "Protocol", value: Reading.text(report.protocolName))
            Hairline()
            LedgerRow(label: "Adapter", value: Reading.text(report.adapter))
            Hairline()
            supported
            Hairline()
            Button {
                guard session.vin != nil else { return }
                Feedback.play(.value)
                withAnimation(Motion.fade) { revealsVIN.toggle() }
            } label: {
                LedgerRow(label: "VIN", value: session.vin.map { revealsVIN ? $0 : "Tap to show" } ?? Reading.unavailable)
                    .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .disabled(session.vin == nil)
            .accessibilityHint(revealsVIN ? "Hides it" : "Shows it")
            .accessibilityIdentifier("advanced.vin")
            Hairline()
        }
        .onDisappear { revealsVIN = false }
    }

    @ViewBuilder private var supported: some View {
        if let ids = report.supported.value {
            Unfolding(isOpen: showsSupported, label: "Supported readings, \(ids.count)") { showsSupported.toggle() } head: {
                LedgerRow(label: "Supported readings", value: "\(ids.count)")
            } more: {
                Bytes(ids.sorted().joined(separator: " "), color: Palette.subtext)
            }
        } else {
            LedgerRow(label: "Supported readings", value: Reading.unavailable)
        }
    }
}

private struct RawRow: View {
    let entry: TrafficEntry
    let reply: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 18))
        layout {
            Bytes(entry.command, color: Palette.accent).frame(width: typeSize.isAccessibilitySize ? nil : 66, alignment: .leading)
            Bytes(reply, color: entry.reply == nil ? Palette.subtext : Palette.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6.5)
        .accessibilityElement(children: .combine)
    }
}
