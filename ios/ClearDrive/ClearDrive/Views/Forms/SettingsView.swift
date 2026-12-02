//
//  SettingsView.swift
//  ClearDrive
//
//  Settings: the car on Home on the wall, then a plain list, the value on the right.
//

import SwiftUI

struct SettingsView<FeedbackSlot: View>: View {
    @EnvironmentObject private var apiClient: APIClient
    @EnvironmentObject private var obdManager: OBDManager
    @AppStorage("useMetricUnits") private var useMetricUnits = false
    @State private var isEmailCopied = false
    @State private var showingSample = false

    /// The car on Home.
    let car: SavedVehicle?
    /// Opens the adapter screen.
    let connect: () -> Void
    /// Where the feedback settings (sound, haptics) go: `SettingsView { FeedbackSettings() }`.
    /// Empty until that view is passed in; its rows join the group under Reminders.
    let feedback: FeedbackSlot

    init(car: SavedVehicle?, connect: @escaping () -> Void = {}, @ViewBuilder feedback: () -> FeedbackSlot) {
        self.car = car
        self.connect = connect
        self.feedback = feedback()
    }

    var body: some View {
        FormPage("Settings") {
            // The account is one row, as tall as the others, at the very top; the car stands close under it.
            if AccountFeature.isOffered {
                AccountRow()
            }
            if let car {
                FormCar(car: car, share: 0.74)
                    .padding(.horizontal, -Measure.margin)
                    .padding(.top, 6)
                    .padding(.bottom, 18)
            }
            Rules {
                adapterRow
                RowLink("Service", detail: car?.vehicle.displayName ?? "Add a car to track service") {
                    ServiceView(vehicleID: car?.id)
                }
            }
            GroupLabel("This phone")
            Rules {
                unitsRow
                ReminderToggle()
                feedback
            }
            GroupLabel("Help")
            Rules {
                RowLink("Adapter and scan problems") { HelpView() }
                RowButton("See a sample car", detail: "A made-up scan, so you can look around without an adapter") { showingSample = true }
                RowButton("Contact support", detail: isEmailCopied ? "\(AppLinks.supportEmail) copied, since no mail app is set up" : nil) {
                    if SupportContact.perform() { withAnimation(Motion.fade) { isEmailCopied = true } }
                } trailing: { FormValue(isEmailCopied ? "Copied" : "Email", color: Palette.link) }
                .accessibilityIdentifier("settings.contact")
            }
            GroupLabel("About")
            Rules {
                RowLink("About ClearDrive", detail: "Not affiliated with any vehicle manufacturer") { AboutView() }
                RowLink("Your privacy", detail: "What stays on this phone and what is sent") { SupportView(car: car) }
                LegalRow(.privacy)
                LegalRow(.terms)
            }
            GroupLabel("Your data")
            Rules {
                RowLink("Your data", detail: "Back up, restore, export or delete") { YourDataScreen() }
            }
            #if DEBUG
            GroupLabel("Testing")
            Rules {
                ToggleRow(title: "Demo Mode", detail: "Simulated vehicle data and random codes", isOn: $apiClient.isDemoMode)
                RowLink("Test Scenarios", detail: "The same data on every run") { ScenarioPickerView() }
            }
            #endif
        }
        .fullScreenCover(isPresented: $showingSample) { SampleCarView() }
    }

    private var unitsRow: some View {
        Menu {
            Picker("Units", selection: $useMetricUnits) {
                Text("Miles, \u{00B0}F").tag(false)
                Text("Kilometers, \u{00B0}C").tag(true)
            }
        } label: {
            FormRow("Units") { FormValue(useMetricUnits ? "Kilometers, \u{00B0}C" : "Miles, \u{00B0}F") }
        }
        .buttonStyle(RowPress())
        .accessibilityHint("Changes between miles and kilometers")
    }

    private var adapterRow: some View {
        let isConnected = obdManager.connectionState.isConnected
        return RowButton("Adapter", detail: isConnected ? obdManager.connectedDevice?.name : "Plugs in under the dash",
                         action: connect) {
            OpensMark { FormValue(isConnected ? "Connected" : "Not connected") }
        }
    }
}

extension SettingsView where FeedbackSlot == EmptyView {
    init(car: SavedVehicle?, connect: @escaping () -> Void = {}) {
        self.init(car: car, connect: connect) { EmptyView() }
    }
}
