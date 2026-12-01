//
//  ApplePayMerchantTokenAmountTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import PassKit
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// A shipping change re-prices the order, and Apple issues the merchant token for the amount the requests carry.
@available(iOS 16.4, *)
@MainActor
final class ApplePayMerchantTokenAmountTests: XCTestCase {

    /// What the merchant's backend prices the order at when the SDK next re-reads the session.
    private var repricedAmount = 1000

    override func setUp() {
        super.setUp()
        SDKSessionHelper.setUp(
            withPaymentMethods: [ApplePayTestData.applePayPaymentMethod(
                // Without billing amounts every request falls back to the order amount. PassKit takes one
                // request per payment; the three share a session here only to check each mapping.
                recurring: ApplePayRecurringPaymentRequest(description: "Plan", amount: nil),
                deferred: ApplePayDeferredPaymentRequest(description: "Pay later", amount: nil),
                automaticReload: ApplePayAutomaticReloadRequest(description: "Top up", amount: nil)
            )],
            order: Self.order(amount: 1000)
        )
        // The mock caches its amount, while the SDK's AppState reads the session on every call.
        let appState = AppState()
        appState.clientToken = MockAppState.mockClientToken
        appState.apiConfiguration = PrimerAPIConfigurationModule.apiConfiguration
        DependencyContainer.register(appState as AppStateProtocol)
    }

    override func tearDown() {
        SDKSessionHelper.tearDown()
        super.tearDown()
    }

    func test_addressChange_callbacksMode_carriesTheRepricedAmount() async {
        repricedAmount = 1500

        let update = await changeAddress(on: ApplePayAuthorizationCoordinator(shippingSession: session(.callbacks)))

        XCTAssertEqual(amounts(of: update), [15, 15, 15])
    }

    func test_addressChange_addressOnlyMode_carriesTheRepricedAmount() async {
        repricedAmount = 1500

        let update = await changeAddress(on: ApplePayAuthorizationCoordinator(shippingSession: session(.addressOnly)))

        XCTAssertEqual(amounts(of: update), [15, 15, 15])
    }

    func test_optionChange_carriesTheRepricedAmount() async {
        let coordinator = ApplePayAuthorizationCoordinator(shippingSession: session(.callbacks))
        repricedAmount = 1500
        let addressUpdate = await changeAddress(on: coordinator)
        repricedAmount = 2000

        let standard = PKShippingMethod(label: "Standard", amount: 5)
        standard.identifier = "standard"
        let update = await coordinator.paymentAuthorizationController(
            PKPaymentAuthorizationController(),
            didSelectShippingMethod: standard
        )

        XCTAssertEqual(amounts(of: addressUpdate), [15, 15, 15])
        XCTAssertEqual(amounts(of: update), [20, 20, 20])
    }

    // MARK: - Helpers

    private func session(_ mode: ApplePayShippingSession.Mode) -> ApplePayShippingSession {
        let standard = PrimerShippingOption(id: "standard", name: "Standard", description: "3-5 days", amount: 500)
        return ApplePayShippingSession(
            mode: mode,
            addressChangeProvider: { { _ in [standard] } },
            optionChangeProvider: { { _ in } },
            // Swaps only the client session, as refreshSession() does.
            refreshConfiguration: {
                PrimerAPIConfigurationModule.apiConfiguration?.clientSession = ClientSession.APIResponse(
                    clientSessionId: "client_session_id",
                    paymentMethod: nil,
                    order: Self.order(amount: self.repricedAmount),
                    customer: nil,
                    testId: nil
                )
            },
            currentShipping: { .init(amount: 500, methodId: "standard", methodName: "Standard", methodDescription: nil) },
            report: { _ in }
        )
    }

    private func changeAddress(on coordinator: ApplePayAuthorizationCoordinator) async -> PKPaymentRequestShippingContactUpdate {
        await coordinator.paymentAuthorizationController(PKPaymentAuthorizationController(), didSelectShippingContact: PKContact())
    }

    private func amounts(of update: PKPaymentRequestUpdate) -> [Decimal?] {
        [
            update.recurringPaymentRequest?.regularBilling.amount.decimalValue,
            update.deferredPaymentRequest?.deferredBilling.amount.decimalValue,
            update.automaticReloadPaymentRequest?.automaticReloadBilling.amount.decimalValue
        ]
    }

    private static func order(amount: Int) -> ClientSession.Order {
        ClientSession.Order(
            id: "order_id",
            merchantAmount: nil,
            totalOrderAmount: amount,
            totalTaxAmount: nil,
            countryCode: .gb,
            currencyCode: Currency(code: "GBP", decimalDigits: 2),
            fees: nil,
            lineItems: nil,
            shippingMethod: nil
        )
    }
}
