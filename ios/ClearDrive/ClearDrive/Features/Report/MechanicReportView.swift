//
//  MechanicReportView.swift
//  ClearDrive
//
//  Entry view for the mechanic report: MechanicReportView(result:isSample:). Present it as a
//  sheet. Shows the first page, a switch for the VIN (off), and the share sheet.
//

import PDFKit
import SwiftUI

/// A report written to disk, ready to share.
struct ReportDocument: Equatable {
    let url: URL
    let pageCount: Int
    let preview: UIImage?
}

enum ReportFile {
    /// Builds the PDF and writes it where the share sheet can take it.
    static func make(for result: ScanResult, options: ReportOptions, directory: URL? = nil) -> ReportDocument? {
        let blocks = MechanicReport.blocks(for: result, options: options)
        let title = "ClearDrive report: \(result.vehicle.displayName)"
        let data = ReportPDF.render(blocks: blocks, title: title, note: options.isSample || result.isSampleCar ? MechanicReport.sampleFooter : nil)
        let folder = directory ?? FileManager.default.temporaryDirectory.appending(path: "ClearDrive-reports", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appending(path: MechanicReport.fileName(for: result, options: options))
            try data.write(to: url, options: .atomic)
            let document = PDFDocument(data: data)
            let thumb = document?.page(at: 0)?.thumbnail(of: CGSize(width: 612, height: 792), for: .mediaBox)
            return ReportDocument(url: url, pageCount: document?.pageCount ?? 0, preview: thumb)
        } catch {
            return nil
        }
    }
}

struct MechanicReportView: View {
    let result: ScanResult
    var isSample = false
    /// For the owner's photo of this car.
    @EnvironmentObject private var store: VehicleStore
    @State private var includeVIN = false
    @State private var document: ReportDocument?
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hasVIN: Bool { !(result.vehicle.vin ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
    private var options: ReportOptions { ReportOptions(includeVIN: includeVIN && hasVIN, isSample: isSample) }

    var body: some View {
        NavigationStack {
            FormPage("Report", surface: Palette.surface, close: PageClose { dismiss() }) {
                VStack(alignment: .leading, spacing: 1) {
                    Prose("\(result.vehicle.displayName), for your mechanic", .label).foregroundStyle(Palette.subtext)
                    if result.isSynthetic || isSample {
                        Prose(MechanicReport.sampleLabel, .label).foregroundStyle(Palette.zoneCaution)
                    }
                }
                FormCar(scan: result, garage: store.garage, look: .verdict(result.safetyRating), share: 0.8)
                    .padding(.horizontal, -Measure.margin)
                    .padding(.top, 4)
                Prose("One document to hand over", .name).foregroundStyle(Palette.ink).padding(.top, 14)
                Prose("The codes, what the scan checked and could not check, and the scan's own words, unchanged.")
                    .foregroundStyle(Palette.subtext)
                    .padding(.top, 4)
                if let document {
                    ShareLink(item: document.url,
                              preview: SharePreview(document.url.lastPathComponent)) {
                        Text("Share the report")
                    }
                    .buttonStyle(MainButtonStyle())
                    .accessibilityIdentifier("report.share")
                    .padding(.top, 18)
                }
                Rules {
                    ToggleRow(title: "Include the VIN",
                              detail: hasVIN ? "A VIN identifies one car, so only if the shop needs it" : "No VIN is saved for this car",
                              isOn: $includeVIN)
                        .disabled(!hasVIN)
                        .accessibilityIdentifier("report.vin")
                    FormRow("Pages") {
                        FormValue(document.map { "\($0.pageCount)" } ?? Reading.unavailable, color: Palette.subtext)
                    }
                }
                .padding(.top, 18)
                preview.padding(.top, 34)
            }
        }
        .sheetRoot()
        .graphite()
        .tint(Palette.accent)
        .task(id: options) { build() }
    }

    @ViewBuilder private var preview: some View {
        if let document, let image = document.preview {
            ReportPaper(image: image, label: "Preview of page 1 of \(document.pageCount)")
                .id(document.url)
        } else if failed {
            Prose("The report could not be made.").foregroundStyle(Palette.ink)
        }
    }

    private func build() {
        let made = ReportFile.make(for: result, options: options)
        failed = made == nil
        withAnimation(reduceMotion ? Motion.fade : Motion.settle) { document = made }
    }
}

/// The first page. It rises into place once.
private struct ReportPaper: View {
    let image: UIImage
    let label: String
    @State private var isUp = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(uiImage: image)
            .resizable().scaledToFit()
            .clipShape(.rect(cornerRadius: 3))
            .rotation3DEffect(.degrees(isUp || reduceMotion ? 0 : 24), axis: (1, 0, 0), anchor: .bottom, perspective: 0.5)
            .offset(y: isUp || reduceMotion ? 0 : 40)
            .opacity(isUp ? 1 : 0)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isImage)
            .onAppear { withAnimation(reduceMotion ? Motion.fade : Motion.carry.delay(0.1)) { isUp = true } }
    }
}
