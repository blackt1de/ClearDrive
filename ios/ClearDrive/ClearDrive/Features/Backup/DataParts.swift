//
//  DataParts.swift
//  ClearDrive
//
//  The parts the Your data and Account screens are made of: the page, its rows, and the person's
//  cars standing on one line.
//

import SwiftUI

extension View {
    /// Graphite and ink whatever the system's appearance, on every screen and sheet here.
    func dataLook() -> some View {
        preferredColorScheme(.dark)
            .environment(\.colorScheme, .dark)
            .foregroundStyle(Palette.ink)
            .tint(Palette.link)
    }
}

extension Color {
    /// Destructive text: the stop zone's red, lifted to read at 4.5 to 1.
    static let dataDanger = Palette.zoneStop.mix(with: .white, by: 0.15)
}

extension EnvironmentValues {
    /// The garage, for cars whose picture is not one the owner took.
    @Entry var lineupGarage: [SavedVehicle] = []
    /// Debug pictures only: what a screen does by itself.
    @Entry var dataDemo = ""
    @Entry var dataDemoAnchor: UnitPoint?
}

// MARK: - Page

/// The light on the wall. Text scrolls over it, so it is no brighter than supporting text allows.
nonisolated let dataLight = 0.06

/// The same page as the rest of the app's. With cars, they come first.
struct DataPage<Content: View>: View {
    let title: String
    var cars: [LineupCar] = []
    var surface = Palette.page
    var close: PageClose?
    var foot: AnyView?
    var rewind: AnyHashable?
    let content: Content
    @Environment(\.dataDemoAnchor) private var demoAnchor

    init(_ title: String, cars: [LineupCar] = [], surface: Color = Palette.page, close: PageClose? = nil, foot: AnyView? = nil,
         rewind: AnyHashable? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.cars = cars
        self.surface = surface
        self.close = close
        self.foot = foot
        self.rewind = rewind
        self.content = content()
    }

    var body: some View {
        FormPage(title, surface: surface, light: dataLight / 0.13, close: close, foot: foot, rewind: rewind) {
            if !cars.isEmpty { CarLineup(cars: cars).padding(.horizontal, -Measure.margin) }
            content
        }
        .defaultScrollAnchor(demoAnchor)
        .dataLook()
    }
}

// MARK: - Cars

struct LineupCar: Identifiable, Equatable {
    let car: DataSummary.Car
    var photo: VehiclePhoto?
    /// Not on this phone yet.
    var isNew = false

    var id: UUID { car.id }

    static func == (a: LineupCar, b: LineupCar) -> Bool { a.car == b.car && a.isNew == b.isNew && (a.photo == nil) == (b.photo == nil) }

    /// The cars with their photos drawn, away from the main thread.
    @concurrent
    static func make(_ cars: [DataSummary.Car], new: Set<UUID> = []) async -> [LineupCar] {
        var out: [LineupCar] = []
        for car in cars.prefix(12) {
            let photo = car.photo.flatMap(UIImage.init(data:)).flatMap { VehiclePhoto($0, isOwners: true) }
            out.append(LineupCar(car: car, photo: photo, isNew: new.contains(car.id)))
        }
        return out
    }
}

/// How many cars stand side by side, and how wide each is. Only whole ones are ever shown.
nonisolated struct LineupPlan: Equatable, Sendable {
    static let gap: CGFloat = 18

    /// Seen at once.
    let shown: Int
    let slot: CGFloat
    /// From the edge of the wall to the first car, and from the last one to the other edge.
    let edge: CGFloat

    /// `width` is the wall's, edge to edge.
    init(count: Int, width: CGFloat, isLargeText: Bool) {
        // One car, or words too large for two, has the wall to itself.
        let most = isLargeText ? 1 : width >= 600 ? 3 : 2
        shown = max(1, min(count, most))
        let room = max(0, min(width, Measure.column) - Measure.margin * 2)
        slot = shown == 1 ? min(room, min(width, Measure.column) * 0.78) : (room - Self.gap * CGFloat(shown - 1)) / CGFloat(shown)
        edge = max(0, (width - slot * CGFloat(shown) - Self.gap * CGFloat(shown - 1)) / 2)
    }

    /// Cars past the right edge when the line has been moved this far.
    func waiting(count: Int, moved: CGFloat) -> Int {
        guard slot > 0 else { return 0 }
        return max(0, count - shown - Int((moved / (slot + Self.gap)).rounded()))
    }
}

/// The cars side by side, one width, their tires on one line. Each rolls in once and stops. A car
/// that would be cut by an edge is not drawn until it stands there in full.
struct CarLineup: View {
    let cars: [LineupCar]
    @Environment(\.readingWidth) private var readingWidth
    @Environment(\.columnPlan) private var columns
    @Environment(\.lineupGarage) private var garage
    @State private var arrived: Set<UUID> = []
    @State private var moved: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let plan = LineupPlan(count: cars.count, width: readingWidth + Measure.margin * 2, isLargeText: typeSize.isAccessibilitySize)
        // Signs are not as tall as cars.
        let isSigns = cars.allSatisfy { car in car.photo == nil && !garage.contains { $0.id == car.id && $0.imageURL?.isEmpty == false } }
        let height = plan.slot * (isSigns ? (plan.shown == 1 ? 0.34 : 0.56) : 0.5)
        VStack(spacing: 10) {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: LineupPlan.gap) {
                    ForEach(Array(cars.enumerated()), id: \.element.id) { index, car in
                        let isHere = arrived.contains(car.id) || reduceMotion
                        VStack(spacing: isSigns ? 14 : 30) {
                            picture(car, CGSize(width: plan.slot, height: height))
                                .offset(x: isHere ? 0 : 46)
                                .opacity(isHere ? 1 : 0)
                                .animation(reduceMotion ? Motion.fade : Motion.settle.delay(0.07 * Double(min(index, 4))), value: isHere)
                            caption(car, plan.slot)
                        }
                        .frame(width: plan.slot)
                        .scrollTransition(.animated(Motion.fade).threshold(.visible(0.97)), axis: .horizontal) { view, phase in view.opacity(phase.isIdentity ? 1 : 0) }
                        .accessibilityElement(children: .combine)
                        .onAppear { arrived.insert(car.id) }
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, plan.edge, for: .scrollContent)
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            // Beside other rows it keeps to its own column.
            .scrollClipDisabled(columns?.first == nil)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x + $0.contentInsets.leading } action: { moved = $1 }
            .background(alignment: .top) {
                // They stand on the page's floor, whichever of them is there.
                Color.clear.frame(height: height).standsInRoom(plan.slot / 378, isOn: !isSigns)
            }
            if cars.count > plan.shown {
                // The others are out of sight, so they are said.
                let waiting = plan.waiting(count: cars.count, moved: moved)
                Prose(waiting == 0 ? "That is all of them" : "\(waiting) more to the right", .label)
                    .foregroundStyle(Palette.onWall)
                    .contentTransition(.opacity)
                    .animation(Motion.fade, value: waiting)
                    .accessibilityHidden(true)
            }
        }
        .padding(.top, 18)
        .padding(.bottom, 20)
    }

    @ViewBuilder private func picture(_ car: LineupCar, _ slot: CGSize) -> some View {
        if let photo = car.photo {
            VehiclePhotoView(photo: photo, slot: slot)
        } else if let saved = garage.first(where: { $0.id == car.id }) {
            // As it stands everywhere else in the app.
            LineupFigure(saved: saved, slot: slot)
        } else if Brand.mark(for: car.car.make) != nil {
            MakerSign(make: car.car.make, model: car.car.model, size: min(84, slot.width * 0.46)).frame(width: slot.width, height: slot.height)
        } else {
            Text(car.car.make.isEmpty ? car.car.model : car.car.make)
                .font(.system(size: 34, weight: .semibold))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .foregroundStyle(Palette.ink)
                .frame(width: slot.width, height: slot.height)
        }
    }

    private func caption(_ car: LineupCar, _ slot: CGFloat) -> some View {
        VStack(spacing: 2) {
            Prose([car.car.year, car.car.make].filter { !$0.isEmpty }.joined(separator: " "), .label).foregroundStyle(Palette.onWall)
            Prose(car.car.model, .strong)
            if car.isNew { Prose("New on this phone", .label).foregroundStyle(Palette.link) }
        }
        .multilineTextAlignment(.center)
        .environment(\.readingWidth, slot)
    }
}

/// A garage car with no photo of its owner's: the picture or letters the rest of the app has.
private struct LineupFigure: View {
    let saved: SavedVehicle
    let slot: CGSize
    @State private var pictures = CarPictures()
    @Environment(\.carPhotos) private var photos

    var body: some View {
        let subject = CarSubject(saved, photos: photos)
        RoomCar(subject: subject, phase: pictures.phase(subject), width: slot.width, lift: 0.1)
            .frame(width: slot.width, height: slot.height, alignment: .bottom)
            .task(id: subject.pictureKey) { await pictures.load(subject) }
    }
}

// MARK: - Rows

/// Rows with a hairline above, below and between.
struct DataRules<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        Group(subviews: content) { subviews in
            VStack(alignment: .leading, spacing: 0) {
                Hairline()
                ForEach(subviews) { subview in
                    subview
                    Hairline()
                }
            }
        }
    }
}

struct DataHeading: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View { SubHeading(text).padding(.top, Measure.section + 8).padding(.bottom, 8) }
}

/// A title, a line under it, and a word on the right, which goes under at accessibility sizes.
struct DataRow: View {
    let title: String
    var detail: String?
    var value: String?
    var color = Palette.ink
    var opens = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                      : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 16))
            layout {
                VStack(alignment: .leading, spacing: 3) {
                    Prose(title).foregroundStyle(isEnabled ? color : Palette.subtext)
                    if let detail { Prose(detail, .label).foregroundStyle(Palette.subtext) }
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                if let value { Prose(value).foregroundStyle(Palette.subtext).monospacedDigit() }
            }
            if opens {
                if typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                OpensChevron()
            }
        }
        .padding(.vertical, Measure.rowPadding)
        .frame(maxWidth: .infinity, minHeight: Measure.target, alignment: .leading)
        .contentShape(.rect)
    }
}

struct DataButton: View {
    let title: String
    var detail: String?
    var color = Palette.ink
    var opens = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { DataRow(title: title, detail: detail, color: color, opens: opens) }.buttonStyle(RowPress())
    }
}

struct DataToggle: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 3) {
                Prose(title)
                Prose(detail, .label).foregroundStyle(Palette.subtext)
            }
            .frame(minHeight: Measure.target, alignment: .leading)
        }
        .contentShape(.accessibility, .rect)
        .tint(Palette.fill.mix(with: Palette.accent, by: 0.55))
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: Measure.target, alignment: .leading)
        .onChange(of: isOn) { Feedback.play(.detent) }
    }
}

/// One of two things to choose, marked beside its words.
struct DataChoice: View {
    let title: String
    let detail: String
    let isChosen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                ZoneTick(rating: isChosen ? .safe : nil)
                VStack(alignment: .leading, spacing: 3) {
                    Prose(title, isChosen ? .strong : .body)
                    Prose(detail, .label).foregroundStyle(Palette.subtext)
                }
                .modifier(Indented(by: 18))
            }
            .padding(.vertical, Measure.rowPadding)
            .frame(maxWidth: .infinity, minHeight: Measure.target, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// Quiet paragraphs under rows.
struct DataNote: View {
    let texts: [String]
    init(_ texts: String...) { self.texts = texts }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(texts, id: \.self) { Prose($0, .label).foregroundStyle(Palette.subtext) }
        }
        .padding(.vertical, 14)
    }
}

/// The main button, with a turning mark while it works.
struct DataMainButton: View {
    let title: String
    var working: String?
    var identifier = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if working != nil { ProgressView().tint(Palette.onFill).controlSize(.small) }
                Text(working ?? title)
            }
        }
        .buttonStyle(MainButtonStyle())
        .disabled(working != nil)
        .accessibilityIdentifier(identifier)
        .padding(.top, 20)
    }
}

/// Something that finished, or did not. The words say which; the mark only agrees.
struct DataOutcome: View {
    enum Kind { case good, bad, note }
    let kind: Kind
    let title: String
    var detail: String?
    @State private var isIn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    /// A first sentence and the rest.
    init(kind: Kind, words: String) {
        self.kind = kind
        let end = words.range(of: ". ")
        title = end.map { String(words[..<$0.lowerBound]) } ?? words.trimmingCharacters(in: ["."])
        detail = end.map { String(words[$0.upperBound...]) }
    }

    init(kind: Kind, title: String, detail: String? = nil) {
        self.kind = kind
        self.title = title
        self.detail = detail
    }

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            ZoneTick(rating: kind == .good ? .safe : kind == .bad ? .caution : nil)
                .opacity(isIn || reduceMotion ? 1 : 0.2)
            VStack(alignment: .leading, spacing: 3) {
                Prose(title, .strong)
                if let detail { Prose(detail, .label).foregroundStyle(Palette.subtext) }
            }
            .modifier(Indented(by: isLarge ? 0 : 16))
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .onAppear { withAnimation(Motion.settle) { isIn = true } }
    }
}

extension Int {
    var asBytes: String { formatted(.byteCount(style: .file)) }
}

/// The last word on deleting: only tinted, never filled, so it is never the main button.
struct DataDangerButton: View {
    let title: String
    var working: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if working != nil { ProgressView().tint(.dataDanger).controlSize(.small) }
                Prose(working ?? title, .strong).foregroundStyle(Color.dataDanger).multilineTextAlignment(.center)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: Measure.button)
            .background(Palette.zoneStop.mix(with: Palette.page, by: 0.86), in: .rect(cornerRadius: Measure.buttonRadius, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .disabled(working != nil)
    }
}
