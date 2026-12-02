//
//  FreezePage.swift
//  ClearDrive
//
//  What the car recorded at the moment a code was stored.
//

import SwiftUI

struct FreezePage: View {
    let session: AdvancedSession
    let units: LiveUnits

    var body: some View {
        PageColumn(session: session, page: .freeze) {
            StatusLine(session: session)
            switch session.report.freeze {
            case _ where session.source == .none:
                NotConnected()
            case .notAsked:
                Remark(session.source == .stored ? "No freeze frame was recorded with this scan."
                       : session.busy == .freeze ? "Reading the freeze frame." : "Not read.")
            case .notSupported:
                title("Not reported")
                Remark("This car has no freeze frame to read.")
            case .unreadable:
                title("Unavailable")
                Remark("The freeze frame could not be read. That does not mean there is none.")
            case .read(nil):
                title("None stored")
                Remark("The car answered and has no freeze frame. Clearing codes erases it.")
            case .read(let frame?):
                title(frame.code)
                let text = session.scan?.codeDefinitions.first { $0.code == frame.code }?.description
                Prose(text ?? "No definition available").padding(.top, 2)
                Remark("The readings when this code was stored.")
                Hairline()
                ForEach(frame.items) { item in
                    LedgerRow(label: item.definition.name, value: AdvancedExport.text(item.value, item.definition, units: units))
                    Hairline()
                }
                if frame.items.isEmpty { Remark("The car listed no readings with it.") }
                if session.busy == .freeze { Remark("Reading more.") }
            }
        }
    }

    private func title(_ text: String) -> some View {
        Prose(text, .name).padding(.top, 26).accessibilityAddTraits(.isHeader)
    }
}
