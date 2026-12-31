//
//  ClientTokenCompletingPaymentTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK
import XCTest

/// Apple Pay after authorization and ACH after the mandate complete a payment on their method screen, not on `.processing`.
@available(iOS 15.0, *)
@MainActor
final class ClientTokenCompletingPaymentTests: XCTestCase {

    private let clientToken = MockAppState.mockClientToken

    override func setUp() async throws {
        try await super.setUp()
        PrimerInternal.shared.checkoutSessionId = nil
    }

    override func tearDown() async throws {
        PrimerAPIConfigurationModule.resetSession()
        SDKSessionHelper.tearDown()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_cancel_whileApplePayOrAchCompletes_keepsTheClientToken() async throws {
        let (sut, task) = try await makeSession(route: .paymentMethod(PrimerPaymentMethodType.applePay.rawValue), isCompleting: true)
        defer { task.cancel() }

        sut.cancel()

        XCTAssertEqual(AppState.current.clientToken, clientToken)
    }

    func test_cancel_onAMethodScreenBeforeTheyPay_clearsTheClientToken() async throws {
        let (sut, task) = try await makeSession(route: .paymentMethod(PrimerPaymentMethodType.applePay.rawValue), isCompleting: false)
        defer { task.cancel() }

        sut.cancel()

        XCTAssertNil(AppState.current.clientToken)
    }

    /// A session whose scope sits on `route`, with the token its initializer set still the current one.
    private func makeSession(
        route: CheckoutNavigationState,
        isCompleting: Bool
    ) async throws -> (PrimerCheckoutSession, Task<Void, Never>) {
        let scope = try await ContainerTestHelpers.createReadyCheckoutScope()
        let sut = PrimerCheckoutSession(clientToken: clientToken)
        let task = Task { await sut.observeCheckoutState(scope) }
        try await withTimeout(3.0) { [sut] in
            while sut.checkoutScope == nil { await Task.yield() }
        }
        sut.initializer = CheckoutSDKInitializer(
            clientToken: clientToken,
            primerSettings: PrimerSettings(),
            navigator: CheckoutNavigator(),
            presentationContext: .fromPaymentSelection
        )
        AppState.current.clientToken = clientToken
        scope.updateNavigationState(route)
        scope.isCompletingPayment = isCompleting
        return (sut, task)
    }
}
