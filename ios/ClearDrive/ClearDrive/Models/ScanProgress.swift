//
//  ScanProgress.swift
//  ClearDrive
//
//  What a scan has really done. A stage is done when the code that does it has returned, and
//  the scale fills only then. Stages are a list, so one added later (monitors, freeze frame)
//  is one more case.
//

import Foundation

nonisolated struct ScanProgress: Equatable, Sendable {
    enum Stage: String, CaseIterable, Sendable {
        case adapter, vehicle, codes, readings, diagnosis

        /// What is happening while it runs.
        var doing: String {
            switch self {
            case .adapter: "Reaching the adapter"
            case .vehicle: "Finding your car"
            case .codes: "Reading codes"
            case .readings: "Reading live data"
            case .diagnosis: "Working it out"
            }
        }

        /// What it is called in the list.
        var name: String {
            switch self {
            case .adapter: "Adapter"
            case .vehicle: "Vehicle"
            case .codes: "Trouble codes"
            case .readings: "Live readings"
            case .diagnosis: "Diagnosis"
            }
        }
    }

    /// A scan through the adapter, and one where the server does the reading.
    static let throughAdapter: [Stage] = [.adapter, .vehicle, .codes, .readings, .diagnosis]
    static let throughServer: [Stage] = [.vehicle, .diagnosis]

    let stages: [Stage]
    /// When it began, leaving out time spent choosing the car.
    private(set) var started: Date
    /// When the stage under way began.
    private(set) var stageStarted: Date
    private(set) var done: [Stage: String] = [:]

    init(stages: [Stage], started: Date = .now) {
        self.stages = stages
        self.started = started
        stageStarted = started
    }

    /// The stage under way. Nil once all are done.
    var current: Stage? { stages.first { done[$0] == nil } }

    /// How much is really done, 0 to 1.
    var fraction: Double { stages.isEmpty ? 0 : Double(done.count) / Double(stages.count) }

    var isComplete: Bool { current == nil }

    /// Records what a stage found. Only the stage under way can finish, and only once.
    @discardableResult
    mutating func finish(_ stage: Stage, _ found: String, at date: Date = .now) -> Bool {
        guard stage == current else { return false }
        done[stage] = found
        stageStarted = date
        return true
    }

    /// Waiting for the person is not scanning.
    mutating func leaveOut(_ seconds: TimeInterval) { started.addTimeInterval(max(0, seconds)) }

    func found(_ stage: Stage) -> String? { done[stage] }

    static func elapsed(_ seconds: TimeInterval) -> String {
        let whole = max(0, Int(seconds))
        return "\(whole / 60):\(String(format: "%02d", whole % 60))"
    }

    /// The line under the stage's name. The server's answer is the long wait, and the app
    /// gives it two minutes.
    static func note(for stage: Stage?, elapsed: TimeInterval) -> String {
        switch stage {
        case .adapter, .vehicle, .codes, .readings: "The car is answering."
        case .diagnosis: elapsed > 30 ? "Still working. This can take 2 minutes." : "The readings are being worked through."
        case nil: ""
        }
    }
}
