//
//  HelpView.swift
//  ClearDrive
//
//  Help: the adapter, scan and live-data problems from the old Troubleshooting screen, each
//  opening in place.
//

import SwiftUI

struct HelpTopic: Identifiable, Equatable {
    let title: String
    let answer: String
    var id: String { title }
}

struct HelpGroup: Identifiable, Equatable {
    let title: String
    let topics: [HelpTopic]
    var id: String { title }

    static let all: [HelpGroup] = [
        HelpGroup(title: "Adapter", topics: [
            HelpTopic(title: "OBD adapter not connecting",
                      answer: "Ensure the OBD adapter is plugged into your car's OBD-II port (usually under the dashboard) and the ignition is ON. Make sure Bluetooth is enabled on your device."),
            HelpTopic(title: "No data received",
                      answer: "Turn your car ignition to ON (not just accessory mode). Wait 10-15 seconds after connecting for the ECU to initialize and respond."),
            HelpTopic(title: "Bluetooth pairing issues",
                      answer: "Go to your device's Bluetooth settings and forget the OBD adapter, then pair it again. Some adapters require a PIN code (usually 1234 or 0000).")
        ]),
        HelpGroup(title: "Scan", topics: [
            HelpTopic(title: "The diagnosis is taking a long time",
                      answer: "Working out a diagnosis can take up to two minutes. It needs the internet, so try a place with a better signal if it does not come back."),
            HelpTopic(title: "VIN not detected",
                      answer: "Not all vehicles support OBD VIN reading (especially pre-2008 models). You can enter your vehicle info manually instead."),
            HelpTopic(title: "Some data not available",
                      answer: "Not all vehicles support every OBD-II parameter. Older vehicles may only support basic data like engine RPM and speed.")
        ]),
        HelpGroup(title: "Live data", topics: [
            HelpTopic(title: "RPM or speed showing incorrect values",
                      answer: "Ensure your vehicle is running (not just accessory mode). Some vehicles require the engine to be on for accurate readings."),
            HelpTopic(title: "Fuel level not showing",
                      answer: "Fuel level (PID 012F) is not supported by all vehicles.")
        ])
    ]
}

struct HelpView: View {
    /// Titles of the topics that are open.
    @State private var open: Set<String>

    init(open: Set<String> = []) { _open = State(initialValue: open) }

    var body: some View {
        FormPage("Adapter and scan problems") {
            Prose("The adapter plugs in under the dash", .name).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader).padding(.top, 8)
            Prose("Most problems are the ignition, Bluetooth or a loose plug. Look there first.").foregroundStyle(Palette.subtext).padding(.top, 4)
            ForEach(HelpGroup.all) { group in
                GroupLabel(group.title)
                Rules {
                    ForEach(group.topics) { topic in
                        UnfoldRow(title: topic.title, isOpen: binding(for: topic)) {
                            Prose(topic.answer).foregroundStyle(Palette.subtext)
                        }
                    }
                }
            }
            Prose("Still stuck? Contact support from Settings.", .label)
                .foregroundStyle(Palette.subtext)
                .padding(.top, Measure.section)
        }
    }

    private func binding(for topic: HelpTopic) -> Binding<Bool> {
        Binding(get: { open.contains(topic.title) },
                set: { if $0 { open.insert(topic.title) } else { open.remove(topic.title) } })
    }
}
