//
//  TabCapsule.swift
//  ClearDrive
//
//  The floating capsule: four symbols, and a short mark that slides to the one in front and settles
//  there like the needle.
//

import SwiftUI

struct TabCapsule: View {
    let model: AppModel
    let deck: CarDeck
    /// Up the trailing side, where a low screen or an upright hinge has no room for it below.
    var isAtSide = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What a screen leaves free at its bottom.
    static let room: CGFloat = 96
    /// What it stands on, above the safe area.
    static let zone: CGFloat = 72
    private var item: CGSize { isAtSide ? CGSize(width: 50, height: 60) : CGSize(width: 64, height: 50) }

    var body: some View {
        let layout = isAtSide ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            ForEach(AppTab.allCases) { tab in item(tab) }
        }
        .padding(isAtSide ? .vertical : .horizontal, 7)
        .frame(width: isAtSide ? 62 : nil, height: isAtSide ? nil : 62)
        .background {
            Capsule()
                .fill(Palette.bar)
                .shadow(color: .black.opacity(0.4), radius: 5, y: 3)
        }
        .padding(.bottom, isAtSide ? 0 : 8)
        .padding(.trailing, isAtSide ? 8 : 0)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
        // Over it and not in it: only the tabs are there to be found.
        .overlay(alignment: isAtSide ? .topTrailing : .bottomLeading) {
            mark.padding(isAtSide ? EdgeInsets(top: 7, leading: 0, bottom: 0, trailing: 13) : EdgeInsets(top: 0, leading: 7, bottom: 15, trailing: 0))
        }
    }

    private func item(_ tab: AppTab) -> some View {
        let isSelected = model.tabs.selected == tab
        func select() {
            withAnimation(Motion.calm(Motion.marker, reduceMotion)) { model.go(tab, carrying: deck.subject(model.currentCar) ?? deck.garage.first, reduceMotion: reduceMotion) }
        }
        return Button(action: select) {
            Group {
                if tab == .garage {
                    GarageMark(isFilled: isSelected)
                } else {
                    Image(systemName: tab.symbol(isSelected: isSelected))
                        .font(.system(size: 20, weight: .regular))
                        .contentTransition(.opacity)
                }
            }
                .foregroundStyle(isSelected ? Palette.ink : Palette.ink.mix(with: Palette.bar, by: 0.46))
                .frame(width: item.width, height: item.height)
                .contentShape(.rect)
                .modifier(GarageTabPlace(isGarage: tab == .garage, places: model.places))
        }
        .buttonStyle(TabPress())
        // One button with its name, whatever it is drawn with: one of nothing but a drawing is read as two.
        .accessibilityRepresentation { Button(tab.name, action: select) }
        .accessibilityIdentifier("tab.\(tab.name.lowercased())")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer {
            Label(tab.name, systemImage: tab.symbol(isSelected: true))
        }
        .keyboardShortcut(KeyEquivalent(Character("\(tab.rawValue + 1)")), modifiers: .command)
    }

    private var mark: some View {
        Capsule()
            .fill(Palette.zoneOK)
            .frame(width: isAtSide ? 3 : 18, height: isAtSide ? 18 : 3)
            .offset(x: isAtSide ? 0 : item.width * (CGFloat(model.tabs.selected.rawValue) + 0.5) - 9,
                    y: isAtSide ? item.height * (CGFloat(model.tabs.selected.rawValue) + 0.5) - 9 : 0)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityHidden(true)
    }

    private struct TabPress: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.88 : 1)
                .animation(Motion.press, value: configuration.isPressed)
        }
    }

    private struct GarageTabPlace: ViewModifier {
        let isGarage: Bool
        let places: CarPlaces
        func body(content: Content) -> some View {
            if isGarage {
                content.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                    // A car lands here no larger than the symbol.
                    places.frames[.garageTab] = CGRect(x: $0.midX - 14, y: $0.midY - 4, width: 28, height: 16)
                }
            } else {
                content
            }
        }
    }
}

extension View {
    /// Hides the capsule as this page scrolls down, and brings it back on the way up.
    func hidesCapsule(_ model: AppModel, _ tab: AppTab) -> some View { modifier(HidesCapsule(model: model, tab: tab)) }
}

extension View {
    /// Ends what scrolls above the capsule while it is there, so no row rests under it and no tap
    /// on a row can reach a tab. The page is as long with it as without.
    func endsAboveCapsule(_ isThere: Bool, leaving foot: CGFloat) -> some View { modifier(EndsAboveCapsule(isThere: isThere, foot: foot)) }
}

private struct EndsAboveCapsule: ViewModifier {
    let isThere: Bool
    /// What the page leaves free at its end, the capsule's own room included.
    let foot: CGFloat
    @Environment(\.capsuleZone) private var zone
    /// As it was when the page last came to rest. A page that changed its end while it was moving
    /// would stop there.
    @State private var wasThere: Bool?
    @State private var isMoving = false
    /// The keyboard is over the capsule then, so there is nothing to end above.
    @State private var isTyping = false

    func body(content: Content) -> some View {
        let held = !isTyping && (isMoving ? wasThere ?? isThere : isThere) ? zone : 0
        content
            .environment(\.capsuleMargin, held > 0 ? max(0, foot - held) : nil)
            .contentMargins(.bottom, max(0, foot - held), for: .scrollContent)
            .padding(.bottom, held)
            .modifier(KeyboardWatch(isUp: $isTyping))
            .onScrollPhaseChange { _, phase in
                if phase == .idle {
                    isMoving = false
                } else if !isMoving {
                    wasThere = isThere
                    isMoving = true
                }
            }
    }
}

private struct HidesCapsule: ViewModifier {
    let model: AppModel
    let tab: AppTab
    @State private var hide = ScrollHide()

    private struct Moved: Equatable { let offset: CGFloat, longest: CGFloat }

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Moved.self) { geometry in
                Moved(offset: geometry.contentOffset.y + geometry.contentInsets.top,
                      longest: geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom - geometry.containerSize.height)
            } action: { _, now in
                let was = hide.isHidden
                hide.moved(to: now.offset, longest: now.longest)
                if hide.isHidden != was { withAnimation(Motion.capsule) { model.tabs.set(.scrolledDown, hide.isHidden, for: tab) } }
            }
    }
}
