//
//  WideLayoutTests.swift
//  ClearDriveTests
//
//  Where a screen's parts go, from the container alone.
//

import SwiftUI
import XCTest
@testable import ClearDrive

@MainActor
final class WideLayoutTests: XCTestCase {
    private typealias Kind = WidePlan.Kind

    private func plan(_ width: CGFloat, _ height: CGFloat, _ insets: EdgeInsets = EdgeInsets(), large: Bool = false, fold: CGFloat = 0) -> WidePlan {
        WidePlan(size: CGSize(width: width - insets.leading - insets.trailing, height: height - insets.top - insets.bottom), insets: insets,
                 isLargeText: large, foldGap: fold)
    }

    /// With what the capsule takes when it is at the side, as the app's root gives its screens.
    private func inApp(_ width: CGFloat, _ height: CGFloat, _ insets: EdgeInsets = EdgeInsets(), large: Bool = false) -> WidePlan {
        var insets = insets
        if plan(width, height, insets, large: large).hasSideBar { insets.trailing += WidePlan.sideBar }
        return plan(width, height, insets, large: large)
    }

    private let landscapePhone = EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62)
    private let pad = EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0)

    // MARK: Which layout

    func testTheLayoutIsChosenByTheContainer() {
        let expected: [(CGFloat, CGFloat, EdgeInsets, Kind, Bool, Bool)] = [
            // width, height, insets, kind, short, the capsule at the side
            (466, 678, EdgeInsets(), .narrow, false, false), (678, 466, EdgeInsets(), .beside, true, true),
            (951, 669, EdgeInsets(), .beside, false, true), (669, 951, EdgeInsets(), .stacked, false, false),
            (320, 568, EdgeInsets(), .narrow, false, false), (402, 874, EdgeInsets(), .narrow, false, false),
            (440, 956, EdgeInsets(), .narrow, false, false), (956, 440, landscapePhone, .beside, true, true),
            (667, 375, EdgeInsets(), .beside, true, true), (568, 320, EdgeInsets(), .narrow, true, false),
            (744, 1133, pad, .stacked, false, false), (1133, 744, pad, .beside, false, true),
            (1032, 1376, pad, .stacked, false, false), (1376, 1032, pad, .beside, false, true),
            // Split and slid over.
            (375, 1133, pad, .narrow, false, false), (561, 744, pad, .narrow, false, false), (683, 1032, pad, .stacked, false, false),
            (320, 744, pad, .narrow, false, false), (800, 800, pad, .beside, false, true)
        ]
        for (width, height, insets, kind, short, side) in expected {
            let plan = plan(width, height, insets)
            XCTAssertEqual(plan.kind, kind, "\(width)x\(height)")
            XCTAssertEqual(plan.isShort, short, "\(width)x\(height)")
            XCTAssertEqual(plan.hasSideBar, side, "\(width)x\(height)")
        }
    }

    func testTheRootAndTheScreensAgree() {
        for size in [(678, 466), (951, 669), (669, 951), (466, 678), (320, 568), (744, 1133), (1133, 744), (956, 440)] {
            for large in [false, true] {
                let root = plan(CGFloat(size.0), CGFloat(size.1), large: large), screen = inApp(CGFloat(size.0), CGFloat(size.1), large: large)
                if !large { XCTAssertEqual(root.kind, screen.kind, "\(size)") }
                XCTAssertEqual(root.hasSideBar, screen.hasSideBar, "\(size)")
            }
        }
    }

    func testTheLargestTextHasAWholeColumn() {
        XCTAssertEqual(inApp(678, 466, large: true).kind, .narrow)
        XCTAssertEqual(inApp(669, 951, large: true).kind, .narrow)
        XCTAssertEqual(inApp(956, 440, landscapePhone, large: true).kind, .narrow)
        // A low one still has no room under the words for the capsule.
        XCTAssertTrue(plan(678, 466, large: true).hasSideBar)
        XCTAssertEqual(inApp(1376, 1032, pad, large: true).kind, .beside)
    }

    func testAKeyboardDoesNotChangeTheLayout() {
        for (width, height) in [(951.0, 669.0), (669, 951), (466, 678), (678, 466)] as [(CGFloat, CGFloat)] {
            let up = plan(width, height, EdgeInsets(top: 0, leading: 0, bottom: height * 0.45, trailing: 0))
            XCTAssertEqual(up.kind, plan(width, height).kind)
            XCTAssertGreaterThan(up.primary.height, 0)
            XCTAssertLessThanOrEqual(up.primary.maxY, up.size.height)
        }
    }

    // MARK: The hinge

    func testNothingIsInTheGutterAndItIsWhereAFoldIs() {
        for (width, height) in [(951.0, 669.0), (1133, 744), (1376, 1032), (669, 951), (744, 1133), (1032, 1376), (678, 466), (956, 440)] as [(CGFloat, CGFloat)] {
            let plan = inApp(width, height)
            XCTAssertFalse(plan.primary.intersects(plan.secondary), "\(width)x\(height)")
            XCTAssertFalse(plan.primary.intersects(plan.gutter), "\(width)x\(height)")
            XCTAssertFalse(plan.secondary.intersects(plan.gutter), "\(width)x\(height)")
            if plan.kind == .beside, !plan.isShort { XCTAssertEqual(plan.gutter.midX, width / 2, accuracy: 0.01) }
            if plan.kind == .stacked { XCTAssertEqual(plan.gutter.midY, height / 2, accuracy: 0.01) }
            // With the margins there are at least 56 points with nothing in them.
            let clear = plan.kind == .beside ? plan.gutter.width : plan.gutter.height + 22
            XCTAssertGreaterThanOrEqual(clear + Measure.margin * 2, 56)
            // And the words have the width of a small phone, at least.
            XCTAssertGreaterThanOrEqual(min(plan.half, plan.column) - Measure.margin * 2, 246, "\(width)x\(height)")
        }
    }

    func testTheCapsuleNeverCrossesTheGutterOrTheWords() {
        for (width, height) in [(951.0, 669.0), (1133, 744), (678, 466), (956, 440)] as [(CGFloat, CGFloat)] {
            let plan = inApp(width, height)
            // 62 wide, 8 from the edge.
            let capsule = CGRect(x: width - 70, y: height / 2 - 127, width: 62, height: 254)
            XCTAssertLessThanOrEqual(plan.secondary.maxX, capsule.minX)
            XCTAssertGreaterThanOrEqual(capsule.minY, 0)
            XCTAssertFalse(capsule.intersects(plan.gutter))
        }
    }

    func testAFoldsOwnWidthMovesBothSidesAway() {
        for (width, height) in [(951.0, 669.0), (669, 951), (678, 466)] as [(CGFloat, CGFloat)] {
            let plan = plan(width, height, fold: 60)
            XCTAssertGreaterThanOrEqual(max(plan.kind == .stacked ? plan.gutter.height : plan.gutter.width, 0), 84)
            // A low container is parted in its middle too once it says that it folds there.
            XCTAssertEqual(plan.kind == .stacked ? plan.gutter.midY : plan.gutter.midX, (plan.kind == .stacked ? height : width) / 2, accuracy: 0.01)
        }
    }

    // MARK: The car in its side

    func testTheCarItsNameAndItsWordsFitTheirSide() {
        for (width, height) in [(951.0, 669.0), (669, 951), (678, 466), (744, 1133), (1133, 744), (1376, 1032), (1032, 1376), (956, 440)] as [(CGFloat, CGFloat)] {
            let plan = inApp(width, height)
            for extra in [0, 44] as [CGFloat] {
                let metrics = HeroMetrics(width: plan.stage, height: plan.size.height, isLargeText: false, reduceMotion: false, isLettered: false,
                                          extra: extra, rest: 64, pane: plan.primary.height)
                XCTAssertLessThanOrEqual(metrics.paneTop + metrics.rest + metrics.height + 88, plan.primary.height + 1, "\(width)x\(height)")
                XCTAssertLessThanOrEqual(ScaleMeasure.width * metrics.unit, plan.stage + 1)
                XCTAssertGreaterThanOrEqual(metrics.unit, 0.6)
            }
        }
    }

    func testAPinnedHeroTravelsNowhere() {
        let metrics = HeroMetrics(width: 440, height: 669, isLargeText: false, reduceMotion: false, isLettered: false, rest: 64, pane: 669)
        for scrolled in stride(from: 0.0, through: 900, by: 60) {
            XCTAssertEqual(metrics.place(scrolled), HeroMetrics.Place(scale: 1, offset: .zero))
            XCTAssertEqual(metrics.title(top: 400 - scrolled, size: 32), HeroMetrics.Place(scale: 1, offset: .zero))
            XCTAssertEqual(metrics.barFormed(scrolled), 0)
            XCTAssertEqual(metrics.wallShown(scrolled), 1)
            XCTAssertEqual(metrics.resting(scrolled, longest: 1_000), scrolled)
        }
    }

    func testANarrowHeroIsAsItWas() {
        let metrics = HeroMetrics(width: 402, height: 760, isLargeText: false, reduceMotion: false, isLettered: false, rest: 64)
        XCTAssertFalse(metrics.isPinned)
        XCTAssertEqual(metrics.paneTop, 0)
        XCTAssertEqual(metrics.unit, 1)
        XCTAssertTrue(metrics.titleTravels)
    }

    // MARK: Columns

    func testColumnsBreakEvenlyAndNeverAfterAHeading() {
        XCTAssertEqual(ColumnsLayout.split([52, 200, 110, 50, 160, 50, 220]), 3)
        XCTAssertEqual(ColumnsLayout.split([52, 300]), 2)
        for heights in [[52, 40, 400, 40, 90, 40, 300], [52, 90, 44, 90, 44, 90, 44, 600]] as [[CGFloat]] {
            let split = ColumnsLayout.split(heights)
            XCTAssertGreaterThan(heights[split - 1], 70)
        }
    }

    func testTheColumnsPartWhereTheHingeIs() throws {
        for (width, side) in [(951.0, 78.0), (1133, 78), (1376, 78), (744, 0), (951, 0)] as [(CGFloat, CGFloat)] {
            let plan = ColumnPlan(width: width, sideRoom: side)
            let first = try XCTUnwrap(plan.first)
            let start = (width - plan.whole) / 2 + Measure.margin
            XCTAssertEqual(start + first + plan.gap / 2, width / 2, accuracy: 0.6, "\(width)")
            // The second ends before the capsule.
            let both = plan.whole - plan.trailing - Measure.margin * 2
            XCTAssertLessThanOrEqual(start + both, width - max(side, Measure.margin) + 1)
            XCTAssertGreaterThan(plan.line, 240)
        }
        XCTAssertNil(ColumnPlan(width: 466).first)
        XCTAssertNil(ColumnPlan(width: 951, isLargeText: true).first)
        XCTAssertEqual(ColumnPlan(width: 466).line, 422)
    }

    // MARK: The garage with room

    func testTheDeepGarageHasNoJumps() {
        var last = DeepBay(away: -5.2)
        for step in stride(from: -5.2, through: 5.2, by: 0.02) {
            let now = DeepBay(away: step)
            XCTAssertEqual(now.x, last.x, accuracy: 11)
            XCTAssertEqual(now.y, last.y, accuracy: 4)
            XCTAssertEqual(now.scale, last.scale, accuracy: 0.02)
            XCTAssertEqual(now.light, last.light, accuracy: 0.02)
            last = now
        }
        XCTAssertEqual(DeepBay(away: 0), DeepBay(away: -0.0))
        XCTAssertEqual(DeepBay(away: 0).scale, 1)
        XCTAssertEqual(DeepBay(away: 3).opacity, 1, "Three on each side are in sight")
    }

    func testTheGaragesWordsAreUnderTheCarsBehindAndClearOfTheGutter() {
        for (width, height) in [(951.0, 669.0), (669, 951), (678, 466), (744, 1133), (1133, 744), (956, 440)] as [(CGFloat, CGFloat)] {
            let plan = inApp(width, height)
            let measure = WideGarageMeasure(plan: plan, insets: EdgeInsets())
            XCTAssertGreaterThanOrEqual(measure.words, plan.kind == .stacked ? plan.secondary.minY : 0)
            XCTAssertLessThanOrEqual(measure.words + 150, plan.size.height, "\(width)x\(height)")
            XCTAssertGreaterThan(measure.ground - 250 * measure.unit, 40, "The car is under the title")
            XCTAssertLessThanOrEqual(GarageMeasure.carWidth * measure.unit, plan.primary.width + 1)
            if plan.kind == .stacked { XCTAssertLessThanOrEqual(measure.ground, plan.primary.maxY) }
        }
    }

    // MARK: Debug containers

    func testContainerSizesAreRead() {
        XCTAssertEqual(ContainerSize.parse("951x669"), [CGSize(width: 951, height: 669)])
        XCTAssertEqual(ContainerSize.parse("466x678,951X669"), [CGSize(width: 466, height: 678), CGSize(width: 951, height: 669)])
        XCTAssertEqual(ContainerSize.parse("YES"), [])
        XCTAssertEqual(ContainerSize.parse("10x10"), [])
    }

    /// Under a level hinge what comes after the rows goes under the answer, so neither column is empty;
    /// in one column, and beside a car, it goes under the rows.
    func testWhatComesAfterFillsTheColumnThatIsEmpty() async {
        final class Found { var frames: [String: CGRect] = [:] }
        func placed(_ plan: WidePlan) async -> [String: CGRect] {
            let found = Found()
            func box(_ name: String, _ height: CGFloat) -> some View {
                Color.clear.frame(height: height).onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { found.frames[name] = $0 }
            }
            let host = UIHostingController(rootView: ScrollView {
                PaneLayout(plan: plan) {
                    box("car", 300).pane(.primary)
                    box("answer", 120).pane(.answer)
                    box("rows", 400).pane(.rows)
                    box("after", 150).pane(.after)
                }
            }.ignoresSafeArea())
            let window = UIWindow(windowScene: UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first!)
            window.frame = CGRect(origin: .zero, size: plan.full)
            window.rootViewController = host
            window.isHidden = false
            try? await Task.sleep(for: .milliseconds(300))
            window.isHidden = true
            return found.frames
        }
        let pad = await placed(plan(744, 1133))
        XCTAssertEqual(pad["after"]!.minX, pad["answer"]!.minX, accuracy: 1)
        XCTAssertEqual(pad["after"]!.minY, pad["answer"]!.maxY, accuracy: 1)
        XCTAssertEqual(pad["rows"]!.minY, pad["answer"]!.minY, accuracy: 1)
        for plan in [plan(402, 874), plan(951, 669)] {
            let one = await placed(plan)
            XCTAssertEqual(one["after"]!.minX, one["rows"]!.minX, accuracy: 1)
            XCTAssertEqual(one["after"]!.minY, one["rows"]!.maxY, accuracy: 1)
        }
    }
}
