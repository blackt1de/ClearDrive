//
//  ToolsIntentsSupportTests.swift
//  ClearDriveTests
//

import AppIntents
import XCTest
@testable import ClearDrive

@MainActor
final class ShortcutRouterTests: XCTestCase {
    func testARequestWaitsForTheAppAndIsTakenOnce() async {
        let router = ShortcutRouter()
        XCTAssertEqual(router.request(.startScan), "Opening ClearDrive to start a scan.")
        XCTAssertEqual(router.pending, .startScan)
        XCTAssertEqual(router.consume(), .startScan)
        XCTAssertNil(router.consume())
    }

    func testBlockedRequestsAreSaidPlainlyAndNotRouted() async {
        let router = ShortcutRouter()
        router.connect(scanBlockedReason: { "Bluetooth is turned off" }, lastResultBlockedReason: { "You have not scanned a car yet" })
        XCTAssertEqual(router.request(.startScan), "ClearDrive can't start a scan right now. Bluetooth is turned off.")
        XCTAssertNil(router.pending)
        XCTAssertEqual(router.notice, "ClearDrive can't start a scan right now. Bluetooth is turned off.")
        XCTAssertEqual(router.request(.lastResult), "There is no result to open. You have not scanned a car yet.")
        XCTAssertNil(router.pending)
    }

    func testAllowedRequestClearsAnEarlierNotice() async {
        let router = ShortcutRouter()
        var blocked = true
        router.connect(scanBlockedReason: { blocked ? "A scan is already running" : nil }, lastResultBlockedReason: { nil })
        router.request(.startScan)
        XCTAssertNotNil(router.notice)
        blocked = false
        XCTAssertEqual(router.request(.startScan), "Opening ClearDrive to start a scan.")
        XCTAssertNil(router.notice)
        XCTAssertEqual(router.pending, .startScan)
    }

    func testARequestFromBeforeTheAppConnectedIsCheckedWhenItConnects() async {
        let router = ShortcutRouter()
        router.request(.lastResult)
        XCTAssertEqual(router.pending, .lastResult)
        router.connect(scanBlockedReason: { nil }, lastResultBlockedReason: { "There is nothing saved yet" })
        XCTAssertNil(router.pending)
        XCTAssertEqual(router.notice, "There is no result to open. There is nothing saved yet.")
    }

    func testWordsAddAFullStopOnlyWhenNeeded() async {
        XCTAssertEqual(ShortcutWords.unavailable(.startScan, reason: "Bluetooth is off."), "ClearDrive can't start a scan right now. Bluetooth is off.")
        XCTAssertEqual(ShortcutWords.unavailable(.startScan, reason: " "), "ClearDrive can't start a scan right now.")
    }

    func testTheIntentsAnswerThroughTheSharedRouter() async throws {
        ShortcutRouter.shared.connect(scanBlockedReason: { "No adapter is connected" }, lastResultBlockedReason: { nil })
        defer { ShortcutRouter.shared.dismissNotice() }
        _ = try await StartScanIntent().perform()
        XCTAssertEqual(ShortcutRouter.shared.notice, "ClearDrive can't start a scan right now. No adapter is connected.")
        _ = try await OpenLastResultIntent().perform()
        XCTAssertEqual(ShortcutRouter.shared.pending, .lastResult)
        _ = ShortcutRouter.shared.consume()
    }

    func testBothShortcutsAreOffered() async {
        XCTAssertEqual(ClearDriveShortcuts.appShortcuts.count, 2)
    }
}

final class SupportTests: XCTestCase {
    private func manifest() throws -> [String: Any] {
        let url = try XCTUnwrap(Bundle(for: ShortcutRouterTests.self).url(forResource: "PrivacyInfo", withExtension: "xcprivacy")
            ?? Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"), "PrivacyInfo.xcprivacy is not in the app")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        return try XCTUnwrap(plist as? [String: Any])
    }

    func testManifestSaysNoTracking() throws {
        let manifest = try manifest()
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        XCTAssertEqual((manifest["NSPrivacyTrackingDomains"] as? [Any])?.count, 0)
    }

    func testManifestDeclaresOnlyTheRequiredReasonAPIsTheAppUses() throws {
        let types = try XCTUnwrap(try manifest()["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let byCategory = Dictionary(uniqueKeysWithValues: types.map { ($0["NSPrivacyAccessedAPIType"] as! String, $0["NSPrivacyAccessedAPITypeReasons"] as! [String]) })
        XCTAssertEqual(byCategory["NSPrivacyAccessedAPICategoryUserDefaults"], ["CA92.1"])
        XCTAssertEqual(byCategory["NSPrivacyAccessedAPICategoryFileTimestamp"], ["C617.1"])
        XCTAssertEqual(byCategory.count, 2, "no disk space or boot time reason is declared because none is used")
    }

    func testManifestCollectedDataMatchesWhatTheSummaryTells() throws {
        let collected = try XCTUnwrap(try manifest()["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        let kinds = collected.compactMap { $0["NSPrivacyCollectedDataType"] as? String }.sorted()
        XCTAssertEqual(kinds, ["NSPrivacyCollectedDataTypeOtherDataTypes", "NSPrivacyCollectedDataTypeOtherUserContent"])
        for item in collected {
            XCTAssertEqual(item["NSPrivacyCollectedDataTypeLinked"] as? Bool, false)
            XCTAssertEqual(item["NSPrivacyCollectedDataTypeTracking"] as? Bool, false)
        }
        // The in-app summary names each thing that is sent.
        let sent = SupportContent.sentToServer.map(\.title)
        XCTAssertEqual(sent, ["Your car", "What the scan found", "Your questions and ratings"])
    }

    func testTheSummaryNeverClaimsMoreThanItShould() {
        let everything = ([SupportContent.staysOnPhone, SupportContent.serverKeeps, SupportContent.notCollected] + SupportContent.sentToServer + SupportContent.permissions)
            .map(\.body).joined(separator: " ").lowercased()
        for word in ["anonymous", "encrypted", "never stored", "100%", "guarantee"] {
            XCTAssertFalse(everything.contains(word), word)
        }
        XCTAssertTrue(SupportContent.notAffiliated.contains("not affiliated"))
    }

    func testHostedLinksAreAddresses() {
        XCTAssertEqual(LegalDocument.privacy.url, AppLinks.privacy)
        XCTAssertEqual(LegalDocument.terms.url, AppLinks.terms)
    }
}
