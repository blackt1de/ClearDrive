//
//  ContentView.swift
//  ClearDrive
//
//  The app, with its own objects. Which car is shown is kept in one place, so a picture and a
//  report on screen are always of the same car.
//

import SwiftUI

struct ContentView: View {
    /// Coming from the first-run screens by their "Scan my car".
    var scansFirst = false
    @StateObject private var world = AppWorld()

    var body: some View {
        AppRoot(world: world)
            .accountUpkeep()
            .task { if scansFirst { world.model.wantsScan = true } }
    }
}
