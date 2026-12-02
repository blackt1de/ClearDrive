//
//  AboutView.swift
//  ClearDrive
//

import SwiftUI

struct AboutView: View {
    var version = AppVersion.current

    var body: some View {
        FormPage("About ClearDrive") {
            FormMark()
                .padding(.horizontal, -Measure.margin)
            Prose(version.text, .label)
                .foregroundStyle(Palette.subtext)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("about.version")

            Prose("Reads your car, says it plainly", .name)
                .foregroundStyle(Palette.ink)
                .padding(.top, 34)
            Paragraphs(texts: [
                "ClearDrive reads trouble codes and live data from your car through a Bluetooth OBD-II adapter, then explains in plain English what they mean, how urgent they are and what a repair may cost."
            ], color: Palette.subtext)
            .padding(.top, 6)

            GroupLabel("Works with")
            Rules {
                FormRow("Gasoline cars") { FormValue("Most since 1996") }
                FormRow("Diesels") { FormValue("Most since 1997") }
            }
            Prose("Sold in the US, with OBD-II. What a car reports varies, so some readings may be unavailable.", .label)
                .foregroundStyle(Palette.subtext)
                .padding(.top, 10)

            GroupLabel("Good to know")
            Rules {
                note("Not a substitute for a mechanic",
                     "ClearDrive explains what your car reports. It cannot see, hear or test the car. If something feels unsafe, stop driving and have the car inspected.")
                note("Not affiliated with any manufacturer",
                     "ClearDrive is not affiliated with any vehicle manufacturer. Manufacturer names and marks belong to their owners. Brand icons are from Simple Icons 16.39.0.")
            }
        }
    }

    private func note(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Prose(title, .strong)
            Prose(text).foregroundStyle(Palette.subtext)
        }
        .padding(.vertical, Measure.rowPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
