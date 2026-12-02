//
//  SupportView.swift
//  ClearDrive
//
//  Help, privacy and legal in one place. What stays and what goes is said first, in a line each;
//  the rest opens where it stands. It is written out in the app, so it reads with no connection;
//  the full policy and the terms are web pages, and their rows say so.
//

import SwiftUI

struct SupportView: View {
    /// The car on Home, to stand at the top.
    var car: SavedVehicle?
    @State private var open: Set<String>
    @State private var emailCopied = false

    init(car: SavedVehicle? = nil, open: Set<String> = []) {
        self.car = car
        _open = State(initialValue: open)
    }

    var body: some View {
        FormPage("Your privacy") {
            stage
            PrivacyLine()
                .padding(.top, 10)

            GroupLabel("Private")
            Rules {
                item(SupportContent.staysOnPhone)
                item(SupportContent.notCollected)
            }

            GroupLabel("Sent to the ClearDrive server")
            Rules {
                ForEach(SupportContent.sentToServer, id: \.title) { item($0) }
                item(SupportContent.serverKeeps)
                LegalRow(.privacy, title: "The full privacy policy", detail: "Opens a web page. This page needs no connection.")
            }

            GroupLabel("What ClearDrive asks to use")
            Rules { ForEach(SupportContent.permissions, id: \.title) { item($0) } }
            Prose("You can change any of these in the Settings app, under ClearDrive.", .label)
                .foregroundStyle(Palette.subtext)
                .padding(.top, 10)

            GroupLabel("Contact and terms")
            Rules {
                RowButton("Write to us", detail: "Questions, a wrong result, or something that did not work") {
                    if SupportContact.perform() { withAnimation(Motion.fade) { emailCopied = true } }
                } trailing: { FormValue(emailCopied ? "Copied" : "Email", color: Palette.link) }
                .accessibilityIdentifier("support.contact")
                if emailCopied { FormRow(SupportContent.supportEmail, detail: "Copied, since no mail app is set up") }
                LegalRow(.terms)
            }
            VStack(alignment: .leading, spacing: 10) {
                Prose(SupportContent.reminder, .label)
                Prose(SupportContent.notAffiliated, .label)
            }
            .foregroundStyle(Palette.subtext)
            .padding(.top, Measure.section)
        }
        .graphite()
    }

    @ViewBuilder private var stage: some View {
        if let car {
            FormCar(car: car).padding(.horizontal, -Measure.margin).padding(.top, 4)
        } else {
            FormMark().padding(.horizontal, -Measure.margin)
        }
    }

    private func item(_ item: SupportContent.Item) -> some View {
        UnfoldRow(title: item.title, detail: SupportContent.line(item), isOpen: Binding {
            open.contains(item.title)
        } set: { if $0 { open.insert(item.title) } else { open.remove(item.title) } }) {
            Prose(item.body).foregroundStyle(Palette.subtext)
        }
    }
}

/// The page in two sentences.
private struct PrivacyLine: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Prose("Pictures stay on this phone", .verdict).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            Prose("A scan's codes, its readings and which car it is go to the ClearDrive server, to write your result.").foregroundStyle(Palette.subtext)
        }
        .accessibilityElement(children: .combine)
    }
}
