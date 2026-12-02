//
//  UnderClock.swift
//  ClearDrive
//
//  A page with no bar of its own scrolls its rows up past the clock. They go out softly just
//  before they would be under it, the way the rows go out above the capsule, and the room behind
//  the page stays where it is. Where there is no clock over the page, nothing is cut.
//

import SwiftUI

extension View {
    /// For a scroll view whose page has no pinned bar: what scrolls up is gone before the clock.
    func goesOutBeforeClock() -> some View { modifier(GoesOutBeforeClock()) }
}

private struct GoesOutBeforeClock: ViewModifier {
    /// Where the clock's room ends, in the window.
    @State private var line: CGFloat = 0
    /// Over how much, above that line, the rows go out.
    private static let band: CGFloat = 16

    /// The bottom of the clock's room in the window, in points.
    @MainActor private static func clockLine() -> CGFloat {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return (windows.first(where: \.isKeyWindow) ?? windows.first)?.safeAreaInsets.top ?? 0
    }

    func body(content: Content) -> some View {
        content
            // The window's, not the page's: a page may keep more than the clock's room at its top.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { _ in line = Self.clockLine() }
            .mask {
                GeometryReader { proxy in
                    // Lower than this the clock is not over the page: a sheet's top, or a phone on its side.
                    let cut = line > 20 ? line - proxy.frame(in: .global).minY : -.infinity
                    if cut.isFinite {
                        VStack(spacing: 0) {
                            LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
                                .frame(height: Self.band)
                            Color.black
                        }
                        .frame(height: max(0, proxy.size.height - cut + Self.band))
                        .offset(y: cut - Self.band)
                    } else {
                        Color.black
                    }
                }
                .ignoresSafeArea()
            }
    }
}
