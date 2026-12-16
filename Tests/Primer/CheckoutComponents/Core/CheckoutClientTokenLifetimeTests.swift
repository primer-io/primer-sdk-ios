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
        AppState.current.clientToken = clientToken
    }

    override func tearDown() {
        PrimerAPIConfigurationModule.resetSession()
        super.tearDown()
    }

    func test_cleanup_clearsTheCheckoutsClientToken() async {
        makeInitializer().cleanup()

        await waitUntil { AppState.current.clientToken == nil }
        XCTAssertNil(AppState.current.clientToken)
    }

    func test_cleanup_duringAPayment_keepsTheClientToken() async throws {
        makeInitializer().cleanup(keepingClientToken: true)
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(AppState.current.clientToken, clientToken)
    }

    func test_cleanup_keepsAClientTokenAnotherCheckoutSet() async throws {
        let otherToken = MockAppState.mockClientTokenWithRedirect
        AppState.current.clientToken = otherToken

        makeInitializer().cleanup()
        try await Task.sleep(nanoseconds: 300_000_000)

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

    private func waitUntil(_ condition: @escaping () -> Bool) async {
        for _ in 0..<50 where !condition() {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}
