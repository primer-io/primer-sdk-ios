//
//  HTTPRequestResolverTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
@_spi(PrimerInternal) import PrimerNetworking
@testable import PrimerSDK
@_spi(PrimerInternal) import PrimerStepResolver
import XCTest

final class HTTPRequestResolverTests: XCTestCase {

    override func setUp() {
        super.setUp()
        PrimerInternal.shared.sdkIntegrationType = .headless
        PrimerInternal.shared.sdkIntegrationProduct = .checkoutComponents
    }

    override func tearDown() {
        PrimerInternal.shared.sdkIntegrationType = nil
        PrimerInternal.shared.sdkIntegrationProduct = nil
        super.tearDown()
    }

    // MARK: - Headers

    func testSendsPrimerHeadersToAPrimerHost() async throws {
        let dispatcher = ScriptedRequestDispatcher(statuses: [200])
        let sut = HTTPRequestResolver(dispatcher: dispatcher, primerHosts: { ["https://example.com/sdk"] })
        _ = try await sut.resolve(step())
        XCTAssertNotNil(dispatcher.lastRequest?.value(forHTTPHeaderField: "Primer-SDK-Version"))
        XCTAssertEqual(dispatcher.lastRequest?.value(forHTTPHeaderField: "Primer-SDK-Integration-Type"), "CHECKOUT_COMPONENTS")
    }

    func testSendsNoPrimerHeadersToAnotherHost() async throws {
        let dispatcher = ScriptedRequestDispatcher(statuses: [200])
        let sut = HTTPRequestResolver(dispatcher: dispatcher, primerHosts: { ["https://api.primer.io"] })
        _ = try await sut.resolve(step())
        XCTAssertNil(dispatcher.lastRequest?.value(forHTTPHeaderField: "Primer-SDK-Version"))
        XCTAssertNil(dispatcher.lastRequest?.value(forHTTPHeaderField: "Primer-Client-Token"))
        XCTAssertNil(dispatcher.lastRequest?.value(forHTTPHeaderField: "Primer-SDK-Integration-Type"))
    }

    func testSchemaHeadersStillReachAnotherHost() async throws {
        let dispatcher = ScriptedRequestDispatcher(statuses: [200])
        let sut = HTTPRequestResolver(dispatcher: dispatcher, primerHosts: { [] })
        var params: [String: CodableValue] = ["url": .string("https://example.com/pay"), "method": .string("POST")]
        params["headers"] = .object(["X-Schema": .string("yes")])
        _ = try await sut.resolve(.object(params))
        XCTAssertEqual(dispatcher.lastRequest?.value(forHTTPHeaderField: "X-Schema"), "yes")
    }

    func testKeepsTheSessionAndHostsItWasMadeWith() async throws {
        defer {
            PrimerInternal.shared.checkoutSessionId = nil
            SDKSessionHelper.tearDown()
        }
        let dispatcher = ScriptedRequestDispatcher(statuses: [200, 200, 200])
        try SDKSessionHelper.open("old")
        let sut = HTTPRequestResolver(dispatcher: dispatcher)
        try SDKSessionHelper.open("new")

        for host in ["old", "core-old"] {
            _ = try await sut.resolve(.object(["url": .string("https://\(host).example.com/pay"), "method": .string("POST")]))
            XCTAssertEqual(dispatcher.lastRequest?.value(forHTTPHeaderField: "Primer-Client-Token"), "token-old")
            XCTAssertEqual(dispatcher.lastRequest?.value(forHTTPHeaderField: "Primer-SDK-Checkout-Session-ID"), "checkout-old")
        }

        _ = try await sut.resolve(.object(["url": .string("https://new.example.com/pay"), "method": .string("POST")]))
        XCTAssertNil(dispatcher.lastRequest?.value(forHTTPHeaderField: "Primer-Client-Token"))
    }

    // MARK: - Attempts

    func testSingleAttemptWhenNoRetryPolicy() async throws {
        let dispatcher = ScriptedRequestDispatcher(statuses: [503, 200])
        let sut = HTTPRequestResolver(dispatcher: dispatcher)

        let result = try await sut.resolve(step())

        XCTAssertEqual(dispatcher.dispatchCount, 1)
        XCTAssertEqual(result.outcome, .error)
    }

    func testRetriesListedStatusUntilSuccess() async throws {
        let dispatcher = ScriptedRequestDispatcher(statuses: [503, 503, 200])
        let sut = HTTPRequestResolver(dispatcher: dispatcher)

        let result = try await sut.resolve(step(retry: retry(maxAttempts: 3, retryOn: [503])))

        XCTAssertEqual(dispatcher.dispatchCount, 3)
        XCTAssertEqual(result.outcome, .success)
    }

    func testDoesNotRetryUnlistedStatus() async throws {
        let dispatcher = ScriptedRequestDispatcher(statuses: [500, 200])
        let sut = HTTPRequestResolver(dispatcher: dispatcher)

        let result = try await sut.resolve(step(retry: retry(maxAttempts: 3, retryOn: [503])))

        XCTAssertEqual(dispatcher.dispatchCount, 1)
        XCTAssertEqual(result.outcome, .error)
    }

    func testEmptyRetryOnRetriesNothing() async throws {
        let dispatcher = ScriptedRequestDispatcher(statuses: [503, 200])
        let sut = HTTPRequestResolver(dispatcher: dispatcher)

        let result = try await sut.resolve(step(retry: retry(maxAttempts: 3, retryOn: [])))

        XCTAssertEqual(dispatcher.dispatchCount, 1)
        XCTAssertEqual(result.outcome, .error)
    }

    func testExhaustedAttemptsReturnLastResponse() async throws {
        let dispatcher = ScriptedRequestDispatcher(statuses: [503, 503])
        let sut = HTTPRequestResolver(dispatcher: dispatcher)

        let result = try await sut.resolve(step(retry: retry(maxAttempts: 2, retryOn: [503])))

        XCTAssertEqual(dispatcher.dispatchCount, 2)
        XCTAssertEqual(result.outcome, .error)

        guard case let .object(payload) = result.data else {
            return XCTFail("Expected a payload, got \(String(describing: result.data))")
        }
        XCTAssertEqual(payload["status"], .int(503))
    }

    // MARK: - Policy defaults

    func testDefaultsWhenPolicyAbsent() {
        let policy = HTTPRequestResolver.RetryPolicy()

        XCTAssertEqual(policy.maxAttempts, 1)
        XCTAssertEqual(policy.backoff, .exponential)
        XCTAssertEqual(policy.baseDelay, 0.25)
        XCTAssertTrue(policy.retryOn.isEmpty)
    }

    func testDefaultsSurviveAnIncompletePolicy() throws {
        let policy = try decodePolicy(.object(["retryOn": .array([.int(503)])]))

        XCTAssertEqual(policy.maxAttempts, 1)
        XCTAssertEqual(policy.backoff, .exponential)
        XCTAssertEqual(policy.baseDelay, 0.25)
        XCTAssertEqual(policy.retryOn, [503])
    }

    func testHostileValuesAreClamped() throws {
        let policy = try decodePolicy(
            .object(["maxAttempts": .int(0), "baseDelayMs": .int(-100)])
        )

        XCTAssertEqual(policy.maxAttempts, 1)
        XCTAssertEqual(policy.baseDelay, 0)
    }

    private func decodePolicy(_ value: CodableValue) throws -> HTTPRequestResolver.RetryPolicy {
        try value.casted(to: HTTPRequestResolver.RetryPolicy.self)
    }

    // MARK: - Backoff

    func testExponentialBackoffDoubles() {
        let policy = HTTPRequestResolver.RetryPolicy(backoff: .exponential, baseDelay: 1)

        assertDelay(policy.delay(after: 1), within: 1)
        assertDelay(policy.delay(after: 2), within: 2)
        assertDelay(policy.delay(after: 3), within: 4)
    }

    func testFixedBackoffDoesNotGrow() {
        let policy = HTTPRequestResolver.RetryPolicy(backoff: .fixed, baseDelay: 1)

        assertDelay(policy.delay(after: 1), within: 1)
        assertDelay(policy.delay(after: 5), within: 1)
    }

    func testBackoffIsCapped() {
        let policy = HTTPRequestResolver.RetryPolicy(backoff: .exponential, baseDelay: 1)

        assertDelay(policy.delay(after: 20), within: 30)
    }

    /// Every delay lands in `[maxWait/2, maxWait]`, so both halves are asserted at once.
    private func assertDelay(
        _ delay: TimeInterval,
        within maxWait: TimeInterval,
        line: UInt = #line
    ) {
        XCTAssertGreaterThanOrEqual(delay, maxWait / 2, line: line)
        XCTAssertLessThanOrEqual(delay, maxWait, line: line)
    }
}

// MARK: - Fixtures

private extension HTTPRequestResolverTests {

    func step(retry: CodableValue? = nil) -> CodableValue {
        var params: [String: CodableValue] = [
            "url": .string("https://example.com/pay"),
            "method": .string("POST")
        ]
        params["retry"] = retry
        return .object(params)
    }

    /// `baseDelayMs` is 1 throughout so the suite never really sleeps.
    func retry(maxAttempts: Int, retryOn: [Int]) -> CodableValue {
        .object([
            "maxAttempts": .int(maxAttempts),
            "baseDelayMs": .int(1),
            "retryOn": .array(retryOn.map(CodableValue.int))
        ])
    }
}

// MARK: - Mock

private final class ScriptedRequestDispatcher: RequestDispatcher, @unchecked Sendable {

    private(set) var dispatchCount = 0
    private(set) var lastRequest: URLRequest?
    private var statuses: [Int]

    init(statuses: [Int]) {
        self.statuses = statuses
    }

    func dispatch(request: URLRequest) async throws -> DispatcherResponse {
        dispatchCount += 1
        lastRequest = request
        guard !statuses.isEmpty else {
            XCTFail("Dispatched more times than the test scripted responses for")
            return response(status: 500)
        }
        return response(status: statuses.removeFirst())
    }

    private func response(status: Int) -> DispatcherResponse {
        DispatcherResponseModel(
            metadata: ResponseMetadataModel(responseUrl: nil, statusCode: status, headers: nil),
            requestDuration: 0,
            data: nil,
            error: nil
        )
    }

    // Unused by the resolver, which only ever takes the async path.

    func dispatch(request: URLRequest, completion: @escaping DispatcherCompletion) -> PrimerCancellable? {
        XCTFail("Unexpected completion-based dispatch")
        return nil
    }

    func dispatchWithRetry(
        request: URLRequest,
        retryConfig: RetryConfig,
        completion: @escaping DispatcherCompletion
    ) -> PrimerCancellable? {
        XCTFail("Unexpected dispatchWithRetry — the resolver runs its own loop")
        return nil
    }
}
