//
//  HeadlessClientTokenLifetimeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
import PrimerFoundation
@testable import PrimerSDK
import XCTest

final class HeadlessClientTokenLifetimeTests: XCTestCase {

    private var delegate: TokenDelegate!
    private var previousIntegrationType: PrimerSDKIntegrationType?

    override func setUp() {
        super.setUp()
        previousIntegrationType = PrimerInternal.shared.sdkIntegrationType
        PrimerInternal.shared.sdkIntegrationType = .headless
        delegate = TokenDelegate()
        PrimerHeadlessUniversalCheckout.current.delegate = delegate
        AppState.current.clientToken = MockAppState.mockClientToken
    }

    override func tearDown() {
        PrimerHeadlessUniversalCheckout.current.delegate = nil
        PrimerInternal.shared.sdkIntegrationType = previousIntegrationType
        PrimerAPIConfigurationModule.resetSession()
        delegate = nil
        super.tearDown()
    }

    @MainActor
    func test_completedPayment_clearsTheClientToken() async {
        await PrimerDelegateProxy.primerDidCompleteCheckoutWithData(PrimerCheckoutData(payment: nil))

        await waitUntil { AppState.current.clientToken == nil }
        XCTAssertNil(AppState.current.clientToken)
    }

    @MainActor
    func test_failedPayment_keepsTheClientTokenForARetry() async throws {
        _ = await PrimerDelegateProxy.primerDidFailWithError(PrimerError.unknown(), data: nil)
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(AppState.current.clientToken, MockAppState.mockClientToken)
    }

    @MainActor
    func test_sessionStartedInTheCompletionCallback_keepsItsToken() async throws {
        let newToken = MockAppState.mockClientTokenWithRedirect
        delegate.onComplete = { AppState.current.clientToken = newToken }

        await PrimerDelegateProxy.primerDidCompleteCheckoutWithData(PrimerCheckoutData(payment: nil))
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(AppState.current.clientToken, newToken)
    }

    func test_cleanUp_clearsTheClientToken() {
        PrimerHeadlessUniversalCheckout.current.cleanUp()

        XCTAssertNil(AppState.current.clientToken)
    }

    private func waitUntil(_ condition: @escaping () -> Bool) async {
        for _ in 0..<50 where !condition() {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

private final class TokenDelegate: PrimerHeadlessUniversalCheckoutDelegate {
    var onComplete: (() -> Void)?

    func primerHeadlessUniversalCheckoutDidCompleteCheckoutWithData(_ data: PrimerCheckoutData) {
        onComplete?()
    }
}
