//
//  ScenarioPickerView.swift
//  ClearDrive
//

import SwiftUI

// MARK: - Scenario Picker (DEBUG)
//
// Drives the full pipeline from a named backend fixture so UI work needs no car
// and no adapter. Deterministic: the same scenario returns identical data every
// run, so anything that changes on screen is a change you made.

#if DEBUG
struct ScenarioPickerView: View {
    @EnvironmentObject var apiClient: APIClient
    @EnvironmentObject var vehicleStore: VehicleStore
    @State private var scenarios: [APIClient.ScenarioSummary] = []
    @State private var result: ScanResult?
    @State private var loadingName: String?
    @State private var errorText: String?

    var body: some View {
        FormPage("Test Scenarios") {
            if let errorText { Prose(errorText, .label).foregroundStyle(Palette.danger).padding(.bottom, 10) }
            Rules {
                ForEach(scenarios) { scenario in
                    Button { run(scenario.name) } label: {
                        FormRow(scenario.vehicle, detail: "\(scenario.codes.isEmpty ? "no codes" : scenario.codes.joined(separator: ", "))\n\(scenario.description)") {
                            if loadingName == scenario.name { ProgressView().tint(Palette.link) }
                        }
                    }
                    .buttonStyle(PressStyle())
                    .disabled(loadingName != nil)
                }
            }
        }
        .task {
            do { scenarios = try await apiClient.listScenarios() }
            catch { errorText = "Could not load scenarios: \(error.localizedDescription)" }
        }
        .sheet(item: $result) { scan in
            // Environment objects are passed explicitly — sheet content does not
            // reliably inherit them across presentation boundaries.
            ResultsView(result: scan)
                .environmentObject(apiClient)
                .environmentObject(vehicleStore)
        }
    }

    private func run(_ name: String) {
        loadingName = name
        errorText = nil
        Task {
            do { result = try await apiClient.interpretScenario(name) }
            catch { errorText = "Scenario failed: \(error.localizedDescription)" }
            loadingName = nil
        }
    }
}
#endif

