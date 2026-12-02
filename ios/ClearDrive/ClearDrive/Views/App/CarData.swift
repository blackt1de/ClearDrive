//
//  CarData.swift
//  ClearDrive
//
//  What is kept about a car outside the store, so removing the car removes it too.
//

import Foundation

@MainActor
enum CarData {
    /// One car's logbook and saved recall list.
    static func forget(_ id: UUID) {
        LogbookStore.shared.removeAll(for: id)
        RecallsCache().remove(carID: id.uuidString)
    }

    /// What each scan sent and heard, kept for its Advanced pages.
    static func forgetTraffic() { try? FileManager.default.removeItem(at: AdvancedStore.shared.folder) }
}
