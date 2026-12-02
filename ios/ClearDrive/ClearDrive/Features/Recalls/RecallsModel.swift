//
//  RecallsModel.swift
//  ClearDrive
//
//  Loads recalls for one car and decides which of the five states the screen is in.
//

import Foundation
import Observation

@MainActor @Observable
final class RecallsModel {
    private(set) var state: RecallsState = .loading
    let carID: String
    let year: String
    let make: String
    let model: String
    private let client: RecallsClient
    private let cache: RecallsCache
    /// Set by fixtures: shows `state` as given and never asks the server.
    private let isFixed: Bool

    init(carID: String, year: String, make: String, model: String,
         client: RecallsClient = RecallsClient(), cache: RecallsCache = RecallsCache()) {
        self.carID = carID
        self.year = year.trimmingCharacters(in: .whitespaces)
        self.make = make.trimmingCharacters(in: .whitespaces)
        self.model = model.trimmingCharacters(in: .whitespaces)
        self.client = client
        self.cache = cache
        self.isFixed = false
    }

    /// A screen frozen in one state, for fixtures and captures.
    init(fixed state: RecallsState, year: String, make: String, model: String) {
        self.carID = "fixed"
        self.year = year
        self.make = make
        self.model = model
        self.client = RecallsClient()
        self.cache = RecallsCache(directory: FileManager.default.temporaryDirectory)
        self.isFixed = true
        self.state = state
    }

    var carName: String { [year, make, model].filter { !$0.isEmpty }.joined(separator: " ") }
    var hasDetails: Bool { !year.isEmpty && !make.isEmpty && !model.isEmpty }

    /// The saved answer, if any, without asking the server.
    var saved: RecallsSnapshot? {
        cache.snapshot(carID: carID, make: make, model: model, year: year)
    }

    func load() async {
        guard !isFixed else { return }
        guard hasDetails else { state = .couldNotCheck(.missingDetails); return }
        state = .loading
        switch await client.fetch(make: make, model: model, year: year) {
        case .answered(let snapshot):
            cache.save(snapshot, carID: carID)
            state = snapshot.records.isEmpty ? .none(snapshot) : .list(snapshot)
        case .noneUnderThisName:
            state = .couldNotCheck(.noneUnderThisName)
        case .unavailable:
            if let saved { state = .offline(saved) } else { state = .couldNotCheck(.unreachable) }
        }
    }
}
