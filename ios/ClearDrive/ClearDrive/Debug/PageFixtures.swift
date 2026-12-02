//
//  PageFixtures.swift
//  ClearDrive
//
//  DEBUG only. More of `-formsFixture`: the pages about one car, the VIN screen, the report and
//  the notice, on made-up data that says it is.
//    vin, vin-found, vin-ask, vin-mismatch, vin-other, vin-typed, vin-typing, vin-photo, vin-nothing, vin-off
//    logbook, logbook-empty, entry, entry-expense, entry-edit
//    recalls-list, recalls-none, recalls-loading, recalls-could, recalls-nameless, recalls-offline
//    support, support-open, report, notice, service-none, history-none, home-of-rows
//  `-formsFilm YES` plays what a person would do. Recalls are only ever of a car nobody makes.
//

#if DEBUG
import SwiftUI

enum PageFixtures {
    static let names: Set<String> = [
        "vin", "vin-found", "vin-ask", "vin-mismatch", "vin-other", "vin-typed", "vin-typing", "vin-photo", "vin-nothing", "vin-off",
        "logbook", "logbook-empty", "entry", "entry-expense", "entry-edit",
        "recalls-list", "recalls-none", "recalls-loading", "recalls-could", "recalls-nameless", "recalls-offline",
        "support", "support-open", "report", "notice", "service-none", "history-none", "pages"]
    static let note = "Test data, not a real car"
    static var films: Bool { UserDefaults.standard.bool(forKey: "formsFilm") }

    /// The check-digit worked example in public documentation.
    static let vin = "1M8GDM9AXKP042788"

    /// Nobody makes it.
    static let invented = VehicleInfo(year: "1999", make: "Synthmake", model: "Samplemodel")

    static func recalls(_ count: Int) -> RecallsSnapshot {
        let parts = [("SYNTHETIC COMPONENT: HOSE", "A made-up hose on a made-up car may come loose. Not a real recall.", "The made-up hose could leak.", "A dealer that does not exist replaces the hose."),
                     ("SYNTHETIC COMPONENT: LABEL", "A made-up label may have the wrong color. Not a real recall.", "The made-up label could be misread.", "A new label is sent by nobody."),
                     ("SYNTHETIC COMPONENT: LAMP", "A made-up lamp may stay on. Not a real recall.", "The made-up lamp could use up a battery.", "The lamp's made-up switch is replaced.")]
        return RecallsSnapshot(make: invented.make, model: invented.model, year: invented.year, source: "Synthetic fixture, not NHTSA",
                               retrievedAt: .now.addingTimeInterval(-3_600),
                               records: parts.prefix(count).enumerated().map { index, part in
            RecallRecord(campaign: "SYNTH-\(index + 1)", component: part.0, summary: part.1, consequence: part.2, remedy: part.3,
                         reportDate: "0\(index + 1)/02/2000", manufacturer: "Synthmake")
        })
    }

    static func recallsModel(_ name: String) -> RecallsModel {
        let a4 = AppFixtures.a4.vehicle
        func fixed(_ state: RecallsState, _ car: VehicleInfo = invented) -> RecallsModel {
            RecallsModel(fixed: state, year: car.year, make: car.make, model: car.model)
        }
        switch name {
        case "recalls-none": return fixed(.none(recalls(0)))
        case "recalls-loading": return fixed(.loading, a4)
        case "recalls-could": return fixed(.couldNotCheck(.unreachable), a4)
        case "recalls-nameless": return fixed(.couldNotCheck(.noneUnderThisName))
        case "recalls-offline": return fixed(.offline(recalls(2)))
        default: return fixed(.list(recalls(3)))
        }
    }

    @MainActor
    static func logbook(_ id: UUID, isEmpty: Bool) -> LogbookStore {
        let file = URL.temporaryDirectory.appending(path: "PageFixtures", directoryHint: .isDirectory).appending(path: isEmpty ? "empty.json" : "full.json")
        try? FileManager.default.removeItem(at: file)
        let store = LogbookStore(fileURL: file)
        guard !isEmpty else { return store }
        let us = LogbookUnits(locale: Locale(identifier: "en_US"))
        func day(_ back: Int) -> Date { Calendar.current.date(byAdding: .day, value: -back, to: .now)! }
        func fill(_ back: Int, _ miles: Double, _ cost: Decimal, _ gallons: Double, _ full: Bool, _ note: String = "") {
            store.add(LogEntry(kind: .fillUp, date: day(back), odometerKm: us.kilometers(fromShown: miles), cost: Money(amount: cost, currencyCode: "USD"),
                               fuelLiters: us.liters(fromShown: gallons), isFullTank: full, note: note), to: id)
        }
        func expense(_ back: Int, _ category: LogCategory, _ cost: Decimal?, _ note: String = "") {
            store.add(LogEntry(kind: .expense, category: category, date: day(back), cost: cost.map { Money(amount: $0, currencyCode: "USD") }, note: note), to: id)
        }
        fill(6, 47_730, 47.9, 12, true, "Test entry")
        expense(9, .parking, nil)
        expense(12, .maintenance, 89.99, "Oil and filter")
        fill(20, 47_430, 31, 8, false)
        fill(44, 47_100, 52.4, 13.2, true)
        expense(75, .tires, 640)
        fill(131, 45_900, 49.1, 12.4, true)
        expense(212, .insurance, 418.2)
        fill(398, 41_200, 44.75, 12.1, true)
        return store
    }

    /// A plate of nobody's, for the simulator's missing camera.
    @MainActor
    static var plate: UIImage? {
        let renderer = ImageRenderer(content: PlateStandIn())
        renderer.scale = 3
        return renderer.uiImage
    }
}

private struct PlateStandIn: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.34), Color(white: 0.14), Color(white: 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [.white.opacity(0.35), .clear], center: .init(x: 0.7, y: 0.2), startRadius: 0, endRadius: 260)
            VStack(spacing: 6) {
                Text(PageFixtures.vin)
                    .font(.system(size: 25, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color(white: 0.1))
                Text("TEST PLATE, NOT A CAR").font(.system(size: 8, weight: .medium)).foregroundStyle(Color(white: 0.25))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(LinearGradient(colors: [Color(white: 0.86), Color(white: 0.66), Color(white: 0.8)], startPoint: .top, endPoint: .bottom))
            .rotation3DEffect(.degrees(12), axis: (0.6, 1, 0))
            .offset(y: 26)
        }
        .frame(width: 402, height: 322)
    }
}

struct PageFixtureRoot: View {
    let name: String
    let car: SavedVehicle
    let store: VehicleStore
    @State private var vin: VINScanModel
    @State private var isSheetShown = true
    @State private var router = true
    private let logbook: LogbookStore
    private let plate: UIImage?

    init(name: String, car: SavedVehicle, store: VehicleStore) {
        self.name = name
        self.car = car
        self.store = store
        logbook = PageFixtures.logbook(car.id, isEmpty: name == "logbook-empty")
        let model = VINScanModel()
        switch name {
        case "vin-typed": model.way = .typed
        case "vin-typing": model.way = .typed; model.typed = PageFixtures.films ? "" : String(PageFixtures.vin.prefix(12))
        case "vin-photo", "vin-nothing": model.way = .photo
        default: model.way = .camera
        }
        _vin = State(initialValue: model)
        plate = name.hasPrefix("vin") && name != "vin-off" ? PageFixtures.plate : nil
    }

    var body: some View {
        content
            .environment(\.fixtureNote, PageFixtures.note)
            .task { await play() }
    }

    @ViewBuilder private var content: some View {
        switch name {
        case _ where name.hasPrefix("vin"):
            behind.sheet(isPresented: $isSheetShown) {
                VINScanView(model: vin, onVIN: { _ in isSheetShown = false }, onCancel: { isSheetShown = false })
                    .environment(\.vinStandIn, plate)
                    .appSheet()
            }
        case _ where name.hasPrefix("recalls"):
            page { RecallsView(model: PageFixtures.recallsModel(name), car: ["recalls-loading", "recalls-could"].contains(name) ? car : nil) }
        case "logbook", "logbook-empty":
            page { LogbookView(carID: car.id, carName: car.vehicle.displayName, car: car, store: logbook, fixedUnits: LogbookUnits(locale: Locale(identifier: "en_US"))) }
        case "entry", "entry-expense", "entry-edit":
            behind.sheet(isPresented: $isSheetShown) {
                LogEntryForm(carID: car.id, existing: name == "entry-edit" ? logbook.entries(for: car.id).first : nil, store: logbook,
                             units: LogbookUnits(locale: Locale(identifier: "en_US")), car: car, carName: car.vehicle.displayName,
                             startsAs: name == "entry-expense" ? .expense : .fillUp)
            }
        case "support", "support-open":
            NavigationStack { SupportView(car: car, open: name == "support" ? [] : ["Stays on your phone", "What the scan found"]) }
        case "report":
            behind.sheet(isPresented: $isSheetShown) { MechanicReportView(result: AppFixtures.scan(AppFixtures.a4, .critical, ["P0420", "P0300"], daysAgo: 1)).appSheet() }
        case "notice":
            behind.overlay(alignment: .top) { ShortcutNoticeBanner(text: ShortcutWords.unavailable(.startScan, reason: "Bluetooth is turned off")) {} }
        case "service-none": NavigationStack { ServiceView(vehicleID: nil) }
        case "history-none": NavigationStack { ServiceHistoryView(vehicleID: car.id) }
        default: page { PagesList(car: car, logbook: logbook) }
        }
    }

    private var behind: some View { Palette.page.ignoresSafeArea() }

    private func page(@ViewBuilder _ content: () -> some View) -> some View {
        let inside = content()
        return behind.sheet(isPresented: $isSheetShown) {
            NavigationStack { inside.toolbar { BarButton(title: "Done") { isSheetShown = false } } }
                .appDark()
                .presentationBackground(Palette.page)
        }
    }

    private func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    private func play() async {
        let wrong = VINRules.replacing(PageFixtures.vin, at: 11, with: "O"), bad = VINRules.replacing(PageFixtures.vin, at: 8, with: "5")
        await wait(PageFixtures.films ? 3 : 0.4)
        func read(_ text: String) { vin.ingestFrame([text]); vin.ingestFrame([text]) }
        switch name {
        case "vin-found": withAnimation(Motion.settle) { read(PageFixtures.vin) }
        case "vin-ask":
            withAnimation(Motion.settle) { read(wrong) }
        case "vin-mismatch": read(bad)
        case "vin-other": read("JH4KA7561PC008269")
        case "vin-nothing": vin.ingestPhoto(["FRONT 35 PSI"])
        case "vin-typing" where PageFixtures.films:
            for character in PageFixtures.vin {
                vin.typed.append(character)
                await wait(0.16)
            }
        default: break
        }
    }
}

/// Rows that open the pages, for touching and filming.
private struct PagesList: View {
    let car: SavedVehicle
    let logbook: LogbookStore

    var body: some View {
        FormPage("Pages", isRaised: true) {
            FormCar(car: car, share: 0.8).padding(.horizontal, -Measure.margin).padding(.bottom, 16)
            Rules {
                RowLink("Logbook") { LogbookView(carID: car.id, carName: car.vehicle.displayName, car: car, store: logbook) }
                RowLink("Recalls") { RecallsView(model: PageFixtures.recallsModel("recalls-list")) }
                RowLink("Service") { ServiceView(vehicleID: car.id) }
                RowLink("Help") { HelpView() }
                RowLink("Privacy") { SupportView(car: car) }
                RowLink("About") { AboutView() }
            }
        }
    }
}
#endif
