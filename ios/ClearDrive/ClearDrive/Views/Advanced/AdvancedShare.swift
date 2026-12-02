//
//  AdvancedShare.swift
//  ClearDrive
//
//  A text report or the readings as CSV, through the system's share sheet.
//

import SwiftUI

struct AdvancedShare: View {
    let session: AdvancedSession
    let units: LiveUnits

    @State private var includesVIN = false
    @State private var report: URL?
    @State private var csv: URL?
    @State private var failed = false
    @State private var height: CGFloat = 380
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline) {
                        Prose("Share", .name).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        HeaderButton("Done") { dismiss() }
                    }
                    .padding(.top, 14)
                    Remark("Everything on these pages. Nothing is sent anywhere until you choose where.")
                    Hairline()
                    if session.vin != nil {
                        Toggle(isOn: $includesVIN) { Prose("Include the VIN") }
                            .tint(Palette.fill)
                            .padding(.vertical, 8)
                            .accessibilityIdentifier("advanced.share.vin")
                        Hairline()
                    }
                    link("Report", "Plain text", report, "advanced.share.report")
                    Hairline()
                    link("Readings", "CSV, for a spreadsheet", csv, "advanced.share.csv")
                    Hairline()
                    if failed { Remark("The files could not be written.") }
                }
                .padding(.horizontal, Measure.margin)
                .padding(.bottom, 24)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 + 20 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .environment(\.readingWidth, proxy.size.width - 2 * Measure.margin)
        }
        .background(AdvancedLook.sheet)
        .presentationDetents([.height(min(height, 700))])
        .presentationDragIndicator(.visible)
        .task(id: includesVIN) { write() }
    }

    @ViewBuilder private func link(_ title: String, _ detail: String, _ url: URL?, _ id: String) -> some View {
        if let url {
            ShareLink(item: url) { row(title, detail, Palette.link) }
                .buttonStyle(PressStyle())
                .simultaneousGesture(TapGesture().onEnded { Feedback.play(.press) })
                .accessibilityIdentifier(id)
        } else {
            row(title, detail, Palette.subtext)
        }
    }

    private func row(_ title: String, _ detail: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Prose(title).foregroundStyle(color)
            Prose(detail, .label).foregroundStyle(Palette.subtext)
        }
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .padding(.vertical, 6)
        .contentShape(.rect)
    }

    private func write() {
        let export = AdvancedExport(session: session, units: units, includesVIN: includesVIN)
        do {
            report = try export.file("ClearDrive report.txt", export.report())
            csv = try export.file("ClearDrive readings.csv", export.csv())
            failed = false
        } catch {
            report = nil; csv = nil; failed = true
        }
    }
}
