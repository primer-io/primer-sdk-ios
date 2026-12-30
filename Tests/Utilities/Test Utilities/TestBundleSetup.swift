//
//  TestBundleSetup.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerNetworking
@_spi(PrimerInternal) @testable import PrimerSDK
import XCTest

/// Created by `PrimerTestBundleLoader` when the bundle loads, before any test, so no test posts analytics or logs.
@objc(PrimerTestBundleSetup)
final class TestBundleSetup: NSObject, XCTestObservation {
    /// The guard's self-test swaps this to see a request blocked without failing.
    static var reportBlockedRequest: (URL) -> Void {
        get { lock.withLock { report } }
        set { lock.withLock { report = newValue } }
    }

    private static let lock = NSLock()
    private static var report: (URL) -> Void = fail
    private static var runningTest: XCTestCase?
    private static var missedRequests: [URL] = []

    override init() {
        LoggingService.shared = NoopLoggingService()
        Analytics.Service.shared = Analytics.Service(
            sdkLogsUrl: Analytics.Service.defaultSdkLogsUrl,
            batchSize: Analytics.Service.maximumBatchSize,
            storage: NoopAnalyticsStorage(),
            apiClient: NoopAnalyticsClient()
        )
        // A fresh simulator has no documents folder yet, and the SDK reads its currencies from a copy it writes there.
        _ = try? FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        super.init()
        XCTestObservationCenter.shared.addTestObserver(self)
    }

    @objc(blockedRequestTo:)
    func blockedRequest(to url: URL) {
        Self.reportBlockedRequest(url)
    }

    // XCTest crashes on a failure recorded between tests, so the next test fails for it.
    func testCaseWillStart(_ testCase: XCTestCase) {
        Self.lock.withLock { Self.runningTest = testCase }
        for url in Self.missedRequests {
            testCase.record(XCTIssue(type: .assertionFailure, compactDescription: "An earlier test sent a request to \(url.absoluteString)"))
        }
        Self.missedRequests = []
    }

    func testCaseDidFinish(_ testCase: XCTestCase) {
        Self.lock.withLock { Self.runningTest = nil }
    }

    // Records on the main thread, where tests start and finish, so the test can't end between the check and the record.
    private static func fail(_ url: URL) {
        let sender = lock.withLock { runningTest }
        DispatchQueue.main.async {
            guard let test = runningTest else { return missedRequests.append(url) }
            let culprit = test === sender ? "A test" : "An earlier test"
            test.record(XCTIssue(type: .assertionFailure, compactDescription: "\(culprit) sent a request to \(url.absoluteString)"))
        }
    }
}

private actor NoopLoggingService: ComponentsLoggingServiceProtocol {
    func logErrorIfReportable(_ error: Error, message: String?, userInfo: [String: Any]?) async {}
    func logInfo(message: String, event: String, userInfo: [String: Any]?) async {}
    func logWarning(message: String, event: String, userInfo: [String: Any]?) async {}
    func logError(message: String, event: String?, errorMessage: String?, stack: String?, userInfo: [String: Any]?) async {}
}

/// The real storage rewrites its whole file for every event, and the backlog of a full run blocked the service for minutes.
private struct NoopAnalyticsStorage: AnalyticsStorage {
    func loadEvents() -> [StoredEvent] { [] }
    func save(_ events: [StoredEvent]) {}
    func delete(_ events: [StoredEvent]) {}
    func delete(eventsWithUrl url: URL) {}
    func deleteAnalyticsFile() {}
}

private final class NoopAnalyticsClient: PrimerAPIClientAnalyticsProtocol {
    func sendAnalyticsEvents(clientToken: DecodedJWTToken?, url: URL, body: [Analytics.Event]?, completion: @escaping ResponseHandler) {
        completion(.success(.init(id: nil, result: nil)))
    }

    func sendAnalyticsEvents(clientToken: DecodedJWTToken?, url: URL, body: [Analytics.Event]?) async throws -> Analytics.Service.Response {
        .init(id: nil, result: nil)
    }

    func sendRawAnalyticsEvents(url: URL, body: Data) async throws -> Analytics.Service.Response {
        .init(id: nil, result: nil)
    }
}
