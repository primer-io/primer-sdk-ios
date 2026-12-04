//
//  TestBundleSetup.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import XCTest

/// Created by `PrimerTestBundleLoader` when the bundle loads, so its network guard can fail the running test.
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

final class TestBundleSetupTests: XCTestCase {
    func test_guard_blocksAnalytics() async {
        let url = URL(string: "https://analytics.production.data.primer.io/sdk-logs")!
        let blocked = expectation(description: "The guard blocks \(url)")
        blocked.assertForOverFulfill = false
        let report = TestBundleSetup.reportBlockedRequest
        TestBundleSetup.reportBlockedRequest = { $0 == url ? blocked.fulfill() : report($0) }
        _ = try? await URLSession.shared.data(from: url)
        await fulfillment(of: [blocked], timeout: 1)
        TestBundleSetup.reportBlockedRequest = report
    }

    // On the main actor, so the test resumes only after the guard has recorded on main.
    @MainActor
    func test_guard_failsTheTestThatSentARequest() async {
        XCTExpectFailure("The guard fails a test that sends to an analytics host")
        _ = try? await URLSession.shared.data(from: URL(string: "https://guard.data.primer.io/sdk-logs")!)
    }
}
