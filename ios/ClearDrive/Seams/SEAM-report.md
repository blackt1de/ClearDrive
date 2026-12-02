# Mechanic report: what the integrator adds

New files only: `Features/Report/*.swift`, `ClearDriveTests/Features/ReportTests.swift`, `FeatureFixtures.swift`, `FeatureCaptureTests.swift`. No project-file edit. No server change. No Info.plist key (the share sheet needs none).

## Entry
```swift
.sheet(isPresented: $showsReport) { MechanicReportView(result: result, isSample: false) }
```
Put the trigger on the results screen's mechanic page, next to or in place of "Share this note" in `MechanicSheet`. For the bundled Sample car pass `isSample: true` (scans with `isSynthetic` are labeled on their own). It presents its own NavigationStack and forces the dark scheme.

## Behavior to keep
- Server text is printed as stored (all twelve sections; blank or missing prints "Unavailable"). Test: `ReportTests` extracts the PDF text and compares it with the stored strings.
- VIN: left out unless the owner flips the switch, then printed; the file name never carries it.
- Codes that could not be confirmed are never printed as "No codes".
- Pure-code entry points if wanted elsewhere: `MechanicReport.blocks(for:options:)`, `ReportPDF.render(blocks:title:)`, `ReportFile.make(for:options:)`.

## Delete everything
The share file is written to `tmp/ClearDrive-reports/` and can hold the VIN. "Delete everything" should remove that folder: `try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appending(path: "ClearDrive-reports"))`.

## Depends on (existing, move with them)
`PageFrame`, `Prose`, `Hairline`, `MainButtonStyle`, `Palette`, `ScanResult` (incl. `noVerdictNote`, `notAllClearNote`), `SafetyRating.title`.
