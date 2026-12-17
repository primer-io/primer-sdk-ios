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
    func test_completedPayment_clearsOnlyTheClientToken() async {
        AppState.current.apiConfiguration = Mocks.createMockAPIConfiguration(clientSession: nil, paymentMethods: [])

        await PrimerDelegateProxy.primerDidCompleteCheckoutWithData(PrimerCheckoutData(payment: nil))

        XCTAssertNil(AppState.current.clientToken)
        XCTAssertNotNil(AppState.current.apiConfiguration)
    }

    func test_completedPayment_onTheCallbackPath_clearsTheClientToken() {
        let completed = expectation(description: "Checkout completed")
        delegate.onComplete = { completed.fulfill() }

        PrimerDelegateProxy.primerDidCompleteCheckoutWithData(PrimerCheckoutData(payment: nil))

        wait(for: [completed], timeout: 2)
        XCTAssertNil(AppState.current.clientToken)
    }

    @MainActor
    func test_failedPayment_keepsTheClientTokenForARetry() async {
        _ = await PrimerDelegateProxy.primerDidFailWithError(PrimerError.unknown(), data: nil)

        XCTAssertEqual(AppState.current.clientToken, MockAppState.mockClientToken)
    }

    @MainActor
    func test_sessionStartedInTheCompletionCallback_keepsItsToken() async {
        let newToken = MockAppState.mockClientTokenWithRedirect
        delegate.onComplete = { AppState.current.clientToken = newToken }

        await PrimerDelegateProxy.primerDidCompleteCheckoutWithData(PrimerCheckoutData(payment: nil))

        XCTAssertEqual(AppState.current.clientToken, newToken)
    }

    func test_cleanUp_clearsTheClientToken() {
        PrimerHeadlessUniversalCheckout.current.cleanUp()

        XCTAssertNil(AppState.current.clientToken)
    }
}

private final class TokenDelegate: PrimerHeadlessUniversalCheckoutDelegate {
    var onComplete: (() -> Void)?

    func primerHeadlessUniversalCheckoutDidCompleteCheckoutWithData(_ data: PrimerCheckoutData) {
        onComplete?()
    }
}
