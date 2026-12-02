//
//  ServiceFormSheet.swift
//  ClearDrive
//
//  The service and mileage forms as the car's screens open them.
//

import SwiftUI

enum ServiceForm: Identifiable, Hashable {
    case mileage, oil, log, service
    var id: Self { self }
}

/// A service form for one garage car, or the car's whole service page.
struct ServiceFormSheet: View {
    let form: ServiceForm
    let car: SavedVehicle
    /// What the car says its mileage is, when it is connected.
    let odometer: Double?
    @EnvironmentObject private var store: VehicleStore
    @Environment(\.dismiss) private var dismiss

    private var miles: Double? { odometer ?? car.currentMileage }

    var body: some View {
        Group {
            switch form {
            case .mileage:
                SetMileageForm(vehicleName: car.vehicle.displayName, detectedMiles: odometer, initialMiles: car.currentMileage ?? odometer, car: car) {
                    ServiceSaving.setMileage($0, for: car.id, in: store)
                    Feedback.play(.value)
                }
            case .oil:
                LogOilChangeForm(vehicleName: car.vehicle.displayName, currentMiles: miles, car: car) { date, miles in
                    ServiceSaving.logOilChange(date: date, miles: miles, for: car.id, in: store)
                    Feedback.play(.value)
                }
            case .log:
                LogServiceForm(vehicleName: car.vehicle.displayName, currentMiles: miles, car: car) { record in
                    ServiceSaving.log(record, for: car.id, in: store)
                    Feedback.play(.value)
                }
            case .service:
                NavigationStack { ServiceView(vehicleID: car.id, liveOdometer: odometer, onDone: { dismiss() }) }
                    .sheetRoot()
                    .presentationBackground(Palette.page)
                    .presentationCornerRadius(28)
                    .presentationDragIndicator(.visible)
            }
        }
        .environmentObject(store)
        .appDark()
    }
}
