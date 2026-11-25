//
//  EntryPointPaymentGateTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// The modal and the UIKit presenter hand the merchant gate to the scope through `CheckoutHandlers`.
@available(iOS 15.0, *)
@MainActor
final class EntryPointPaymentGateTests: XCTestCase {

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        PrimerInternal.shared.currentIdempotencyKey = nil
    }

    override func tearDown() async throws {
        PrimerInternal.shared.currentIdempotencyKey = nil
        SDKSessionHelper.tearDown()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_primerCheckout_gateContinue_storesKeyForCreatePayment() async throws {
        let sut = PrimerCheckout(clientToken: TestData.Tokens.valid, onBeforePaymentCreate: { _, decide in
            decide(.continuePaymentCreation(withIdempotencyKey: "orc-key"))
        })
        let scope = try await ContainerTestHelpers.createReadyCheckoutScope()

        sut.handlers.apply(to: scope)
        try await scope.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.card)

        XCTAssertEqual(PrimerInternal.shared.currentIdempotencyKey, "orc-key")
    }

    func test_primerCheckout_gateAbort_throwsMerchantError() async throws {
        let sut = PrimerCheckout(clientToken: TestData.Tokens.valid, onBeforePaymentCreate: { _, decide in
            decide(.abortPaymentCreation(withErrorMessage: "no"))
        })
        let scope = try await ContainerTestHelpers.createReadyCheckoutScope()
        sut.handlers.apply(to: scope)

        do {
            try await scope.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.card)
            XCTFail("Expected the merchant abort")
        } catch let PrimerError.merchantError(message, _) {
            XCTAssertEqual(message, "no")
        }
    }

    func test_primerCheckout_withoutGate_appliesOnlyTheShippingHandlers() async throws {
        let sut = PrimerCheckout(
            clientToken: TestData.Tokens.valid,
            onShippingAddressChange: { _ in [] },
            onShippingOptionChange: { _ in }
        )
        let scope = try await ContainerTestHelpers.createReadyCheckoutScope()

        sut.handlers.apply(to: scope)
        try await scope.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.card)

        XCTAssertNil(scope.onBeforePaymentCreate)
        XCTAssertNotNil(scope.onShippingAddressChange)
        XCTAssertNotNil(scope.onShippingOptionChange)
        XCTAssertNil(PrimerInternal.shared.currentIdempotencyKey)
    }

    func test_invokeBeforePaymentCreate_whilePending_flagsNavigator() async throws {
        let scope = try await ContainerTestHelpers.createReadyCheckoutScope()
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        scope.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }

        let gate = Task { try await scope.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.card) }
        try await waitUntil { decide != nil }
        XCTAssertTrue(scope.checkoutNavigator.isAwaitingPaymentDecision)

        decide?(.continuePaymentCreation())
        try await gate.value
        XCTAssertFalse(scope.checkoutNavigator.isAwaitingPaymentDecision)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(1)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}
