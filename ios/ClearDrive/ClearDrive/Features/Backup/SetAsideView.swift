//
//  SetAsideView.swift
//  ClearDrive
//
//  When saved data could not be read: what was set aside, that nothing was deleted, and the two
//  ways to get it back. Shown once by itself, and from Your data after that.
//

import SwiftUI
import UniformTypeIdentifiers

extension View {
    /// Tells the person, once, when saved data could not be read. For the app's root.
    func setAsideNotice(_ store: VehicleStore) -> some View { modifier(SetAsideNotice(store: store)) }
}

private struct SetAsideNotice: ViewModifier {
    @ObservedObject var store: VehicleStore
    @State private var isShown = false
    @State private var wasShown = false

    func body(content: Content) -> some View {
        content
            .task {
                guard !wasShown, !store.unseenSetAside.isEmpty else { return }
                wasShown = true
                isShown = true
            }
            .sheet(isPresented: $isShown, onDismiss: store.rememberSetAsideSeen) {
                SetAsideSheet().environmentObject(store)
            }
    }
}

/// The page as a sheet of its own.
struct SetAsideSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SetAsideView(surface: Palette.surface, close: PageClose { dismiss() })
        }
        .sheetRoot()
        .appSheet()
    }
}

struct SetAsideView: View {
    var surface = Palette.page
    var close: PageClose?
    @EnvironmentObject private var store: VehicleStore
    @Environment(\.carPhotos) private var photos
    @State private var files: [SetAsideCopy] = []
    /// The cars that could be read, so it is seen that they are still here.
    @State private var cars: [LineupCar] = []
    @State private var isChoosing = false
    @State private var restore: RestoreSource?
    @State private var outcome: Outcome?

    private struct Outcome: Equatable {
        let kind: DataOutcome.Kind
        let title: String
        let detail: String
    }

    private var data: AppData {
        AppData(store: store, photos: photos, account: AccountFeature.shared, sections: AppSections.all(store: store))
    }

    private var copies: [SetAsideCopy] { store.setAside + files }

    var body: some View {
        DataPage("Saved data", cars: cars, surface: surface, close: close, rewind: outcome?.title ?? "") {
            if let outcome { DataOutcome(kind: outcome.kind, title: outcome.title, detail: outcome.detail) }
            if copies.isEmpty {
                Prose("Everything saved can be read", .name).accessibilityAddTraits(.isHeader)
            } else {
                Prose("Some saved data could not be read", .name).accessibilityAddTraits(.isHeader)
                Prose("Nothing was deleted. ClearDrive set it aside on this phone as it was, and keeps working with what it could read.")
                    .foregroundStyle(Palette.subtext)
                    .padding(.top, 4)
                    .padding(.bottom, 18)
                DataRules {
                    ForEach(copies) { copy in
                        DataRow(title: copy.kind.name.prefix(1).uppercased() + copy.kind.name.dropFirst(), detail: copy.detail)
                            .accessibilityElement(children: .combine)
                    }
                }
            }
            Button("Restore a backup") { outcome = nil; isChoosing = true }
                .buttonStyle(MainButtonStyle())
                .padding(.top, 22)
            if !copies.isEmpty {
                DataRules {
                    DataButton(title: "Try reading it again", detail: "An update of the app can make it readable", action: again)
                }
                .padding(.top, 18)
            }
            DataNote("Restoring shows what is in the backup first. Add to this phone changes nothing that is here.",
                     "Delete everything, in Your data, deletes what was set aside too.")
        }
        .onAppear { files = SetAsideFiles.all() }
        .environment(\.lineupGarage, store.savedVehicles)
        .task(id: store.savedVehicles.count) {
            let summary = await data.summary()
            cars = await LineupCar.make(summary.cars)
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): restore = .file(url)
            case .failure: outcome = Outcome(kind: .bad, title: ArchiveProblem.unreadable.title, detail: ArchiveProblem.unreadable.message)
            }
        }
        .sheet(item: $restore) { source in
            RestoreView(data: data, source: source)
        }
    }

    private func again() {
        let before = copies.count, back = store.readSetAsideAgain()
        files = SetAsideFiles.all()
        let result = Self.words(back: back, isAllRead: copies.count < before && copies.isEmpty)
        Feedback.play(.value)
        withAnimation(Motion.settle) { outcome = Outcome(kind: back > 0 || copies.isEmpty ? .good : .note, title: result.title, detail: result.detail) }
    }

    static func words(back: Int, isAllRead: Bool) -> (title: String, detail: String) {
        if isAllRead { return ("It can be read now", back > 0 ? "\(DataSummary.count(back, "record")) came back." : "Everything in it is here.") }
        return back > 0 ? ("Some of it came back", "\(DataSummary.count(back, "record")) came back. The rest stays set aside.")
                        : ("It still cannot be read", "It stays set aside. Nothing was changed.")
    }
}
