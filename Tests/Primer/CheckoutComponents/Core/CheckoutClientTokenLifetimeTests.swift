//
//  CheckoutClientTokenLifetimeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
@MainActor
final class CheckoutClientTokenLifetimeTests: XCTestCase {

    private let clientToken = MockAppState.mockClientToken

    override func setUp() {
        super.setUp()
        PrimerInternal.shared.checkoutSessionId = nil
        AppState.current.clientToken = clientToken
    }

    override func tearDown() {
        PrimerAPIConfigurationModule.resetSession()
        super.tearDown()
    }

    func test_cleanup_clearsTheCheckoutsClientToken() {
        makeInitializer().cleanup()

        XCTAssertNil(AppState.current.clientToken)
    }

    func test_cleanup_duringAPayment_keepsTheClientToken() {
        makeInitializer().cleanup(keepingClientToken: true)

        XCTAssertEqual(AppState.current.clientToken, clientToken)
    }

    func test_cleanup_keepsAClientTokenAnotherCheckoutSet() {
        let otherToken = MockAppState.mockClientTokenWithRedirect
        AppState.current.clientToken = otherToken

        makeInitializer().cleanup()

        XCTAssertEqual(AppState.current.clientToken, otherToken)
    }

    private func makeInitializer() -> CheckoutSDKInitializer {
        CheckoutSDKInitializer(
            clientToken: clientToken,
            primerSettings: PrimerSettings(),
            navigator: CheckoutNavigator(),
            presentationContext: .fromPaymentSelection
        )
    }
}
