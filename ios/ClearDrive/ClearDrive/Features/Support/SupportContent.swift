//
//  SupportContent.swift
//  ClearDrive
//
//  The words of the Support screen, kept apart from the view so they can be read, tested and
//  checked against PrivacyInfo.xcprivacy. The summary of what leaves the phone is written from
//  what APIClient.swift actually sends; if that changes, this and the manifest change together.
//

import Foundation

nonisolated enum SupportContent {
    static let supportEmail = AppLinks.supportEmail

    struct Item: Equatable, Sendable {
        let title: String
        let body: String
    }

    /// Kept on the phone and nowhere else.
    static let staysOnPhone = Item(
        title: "Stays on your phone",
        body: "Your cars, scan results, notes, service reminders, logbook and every picture. Pictures taken for your car or for reading a VIN are read on the phone and are never sent anywhere.")

    /// What the app sends to the ClearDrive server, and why. One entry for each thing sent.
    static let sentToServer: [Item] = [
        Item(title: "Your car", body: "Year, make, model and trim, to find the right information for your car. The VIN your car reports in a scan, or one you enter, is sent to look up which car it is."),
        Item(title: "What the scan found", body: "Trouble codes and the readings the car reported, such as engine speed, vehicle speed, coolant temperature, mileage and test results, so the explanation fits your car."),
        Item(title: "Your questions and ratings", body: "The words of a follow-up question you ask, and the rating you give a result."),
    ]

    static let notCollected = Item(
        title: "Not collected",
        body: "No account, name, email address, location or contacts. No advertising and no tracking. ClearDrive does not share what it receives with advertisers.")

    /// Why the server keeps what it receives. Stated plainly because the manifest says so.
    static let serverKeeps = Item(
        title: "What the server does with it",
        body: "The server uses what it receives to write your result. It may also keep scans and follow-up questions to check and improve ClearDrive. The full privacy policy says how long and how to ask for removal.")

    static let permissions: [Item] = [
        Item(title: "Bluetooth", body: "To connect to your OBD-II adapter and read your car's trouble codes. Nothing else is connected to."),
        Item(title: "Camera", body: "To take a picture of your car, and to read the VIN printed on it. Only while those screens are open."),
        Item(title: "Photos", body: "Only the one picture you choose, when you pick a photo of your car or of a VIN. ClearDrive cannot see the rest of your library."),
        Item(title: "Notifications", body: "Only if you turn on service reminders. They are scheduled on your phone."),
    ]

    static let notAffiliated = "ClearDrive is not affiliated with, endorsed by or sponsored by any vehicle maker. Makers' names and marks are shown only to say which car is yours."

    static let reminder = "ClearDrive explains trouble codes in plain words. It can be wrong. For anything that affects safety, ask a mechanic."

    /// One line for a thing before it is opened: its first words, never more than it says.
    static func line(_ item: Item) -> String {
        switch item.title {
        case "Stays on your phone": "Cars, results, notes, logbook and every picture"
        case "Your car": "Year, make, model, trim and VIN"
        case "What the scan found": "Trouble codes and readings"
        case "Your questions and ratings": "The words you write and the rating you give"
        case "What the server does with it": "Writes your result, and may keep it"
        case "Not collected": "Name, email, location, contacts"
        case "Bluetooth": "To talk to your adapter"
        case "Camera": "For a picture of your car, and for its VIN"
        case "Photos": "Only the picture you choose"
        case "Notifications": "Only if you turn on reminders"
        default: ""
        }
    }
}
