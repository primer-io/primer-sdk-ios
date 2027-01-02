//
//  TestBundleSetupTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerSDK
import XCTest

/// Lives in Utilities so every manifest's Tests bundle proves its bootstrap ran.
final class TestBundleSetupTests: XCTestCase {

    func test_bundleLoad_installsNoopAnalyticsAndLogSinks() async {
        XCTAssertFalse(LoggingService.shared is LoggingService)
        let apiClient = await Analytics.Service.shared.apiClient
        XCTAssertFalse(apiClient is PrimerAPIClient)
        let storage = await Analytics.Service.shared.storage
        XCTAssertFalse(storage is Analytics.DefaultStorage)
    }

    func test_guard_blocksRemoteLogs() async {
        await expectBlockedRequest(to: "data.primer.io/v1/sdk-logs") {
            await LoggingService(networkClient: LogNetworkClient(), payloadBuilder: LogPayloadBuilder())
                .logInfo(message: "guard", event: "guard", snapshot: LogSessionSnapshot())
        }
    }

    func test_guard_blocksLegacyAnalytics() async {
        let url = Analytics.Service.defaultSdkLogsUrl
        await expectBlockedRequest(to: url.absoluteString) {
            _ = try? await PrimerAPIClient().sendRawAnalyticsEvents(url: url, body: Data("[]".utf8))
        }
    }

    func test_guard_blocksAnalyticsSentThroughCustomSessions() async {
        let url = URL(string: "https://analytics.sandbox.data.primer.io/v1/sdk-analytic-events")!
        for configuration in [URLSessionConfiguration.default, .ephemeral] {
            await expectBlockedRequest(to: url.absoluteString) {
                _ = try? await URLSession(configuration: configuration).data(from: url)
            }
        }
    }

    func test_guard_blocksSdkLogsOnAnyHost() async {
        let url = URL(string: "https://guard.invalid/sdk-logs")!
        await expectBlockedRequest(to: url.absoluteString) {
            _ = try? await URLSession.shared.data(from: url)
        }
    }

    // On the main actor, so the test resumes only after the guard has recorded on main.
    @MainActor
    func test_guard_failsTheTestThatSentARequest() async {
        XCTExpectFailure("The guard fails a test that sends to an analytics host")
        _ = try? await URLSession.shared.data(from: URL(string: "https://guard.data.primer.io/sdk-logs")!)
    }

    private func expectBlockedRequest(to url: String, during send: () async -> Void) async {
        let blocked = expectation(description: "The guard blocks \(url)")
        blocked.assertForOverFulfill = false
        let report = TestBundleSetup.reportBlockedRequest
        TestBundleSetup.reportBlockedRequest = { $0.absoluteString.contains(url) ? blocked.fulfill() : report($0) }
        await send()
        await fulfillment(of: [blocked], timeout: 1)
        TestBundleSetup.reportBlockedRequest = report
    }
}
