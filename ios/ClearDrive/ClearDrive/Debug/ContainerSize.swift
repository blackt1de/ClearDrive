//
//  ContainerSize.swift
//  ClearDrive
//
//  DEBUG only. Lays the whole app out in a fixed container, as a Duo or a split screen would:
//    -containerSize 951x669          one size
//    -containerSizeCycle YES         the outer display and the inner one, in turn
//    -containerSizeCycle 466x678,951x669,669x951   those, in turn
//    -containerSizeSeconds 2.5       how long each is kept (2 otherwise)
//    -containerSizeHold 6            and how long the first is
//    -containerFold 40               the fold's width, as a later build will be told
//  Larger than the window, it is drawn smaller. Release builds have none of it.
//

import SwiftUI

extension View {
    /// In release this is nothing at all.
    @ViewBuilder
    func testContainer() -> some View {
        #if DEBUG
        if ContainerSize.sizes.isEmpty { self } else { modifier(ContainerSize()) }
        #else
        self
        #endif
    }
}

#if DEBUG
struct ContainerSize: ViewModifier {
    @State private var index = 0

    nonisolated static let sizes: [CGSize] = {
        let defaults = UserDefaults.standard
        if let cycle = defaults.string(forKey: "containerSizeCycle") {
            let given = parse(cycle)
            return given.isEmpty ? [CGSize(width: 466, height: 678), CGSize(width: 951, height: 669)] : given
        }
        return parse(defaults.string(forKey: "containerSize") ?? "")
    }()

    nonisolated static func parse(_ text: String) -> [CGSize] {
        text.split(separator: ",").compactMap { one in
            let sides = one.lowercased().split(separator: "x").compactMap { Double($0) }
            return sides.count == 2 && sides.allSatisfy { $0 >= 200 } ? CGSize(width: sides[0], height: sides[1]) : nil
        }
    }

    func body(content: Content) -> some View {
        let size = Self.sizes[index % Self.sizes.count]
        GeometryReader { proxy in
            let fits = min(1, proxy.size.width / size.width, proxy.size.height / size.height)
            content
                .environment(\.foldGap, UserDefaults.standard.double(forKey: "containerFold"))
                .frame(width: size.width, height: size.height)
                .clipped()
                .scaleEffect(fits)
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .background(Color.black)
        .ignoresSafeArea()
        .statusBarHidden()
        .task {
            guard Self.sizes.count > 1 else { return }
            let defaults = UserDefaults.standard
            let hold = defaults.double(forKey: "containerSizeHold"), every = defaults.double(forKey: "containerSizeSeconds")
            if hold > 0 { try? await Task.sleep(for: .seconds(hold)) }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(every > 0 ? every : 2))
                withAnimation(Motion.calm(Motion.shot, UIAccessibility.isReduceMotionEnabled)) { index += 1 }
            }
        }
    }
}
#endif
