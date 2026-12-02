//
//  ClearDriveApp.swift
//  ClearDrive
//
//  Created by Conor P Brennan on 1/12/26.
//

import SwiftUI

@main
struct ClearDriveApp: App {
    /// Decided once, from what is stored, before anything of the app's own exists.
    @State private var onboards = OnboardingGate().shouldShow()
    @State private var scansFirst = false
    /// After the first-run screens, not after skipping them. Never while accounts are off.
    @State private var offersAccount = false

    init() {
        // The room's light is read before the first frame needs it.
        Task.detached(priority: .userInitiated) { await LuxPlates.warm() }
        Task.detached(priority: .utility) { KnownTypes.warm() }
    }

    var body: some Scene {
        WindowGroup {
            opened.testContainer()
        }
    }

    @ViewBuilder
    private var opened: some View {
        #if DEBUG
        if let fixture = AdvancedFixture.requested {
            AdvancedFixtureRoot(fixture: fixture)
        } else if let fixture = ResultFixtures.requested {
            ResultFixtureRoot(result: fixture).appDark()
        } else if let forms = FormsFixture.requested {
            FormsFixtureRoot(name: forms)
        } else if AppFixtures.isOn {
            AppFixtureRoot()
        } else {
            root
        }
        #else
        root
        #endif
    }

    @ViewBuilder
    private var root: some View {
        if onboards {
            OnboardingView(permission: SystemBluetoothPermission()) { outcome in
                scansFirst = outcome == .scan
                withAnimation(Motion.fade) {
                    onboards = false
                    offersAccount = outcome != .skipped && AccountFeature.isOffered
                }
            }
            .transition(.opacity)
        } else if offersAccount {
            AccountStep { withAnimation(Motion.fade) { offersAccount = false } }
                .transition(.opacity)
        } else {
            ContentView(scansFirst: scansFirst)
                .transition(.opacity)
        }
    }
}

/// The long names of the screens' own types, worked out off the main thread before a screen is first
/// made: a good part of making a first report is spent on them.
nonisolated private enum KnownTypes {
    static func warm() {
        let types: [Any.Type] = [ResultsView.Body.self, GarageScreen.Body.self, HistoryScreen.Body.self, VehicleScreen.Body.self, HealthScreen.Body.self,
                                 SettingsView<FeedbackSettings>.Body.self, Hero.Body.self, HeroBar.Body.self, ReportWall.Body.self, ResultPart.Body.self,
                                 ResultRow.Body.self, ResultPageView.Body.self, HomeAnswer.Body.self, HomeRows.Body.self]
        for type in types { _ = ObjectIdentifier(type) }
    }
}
