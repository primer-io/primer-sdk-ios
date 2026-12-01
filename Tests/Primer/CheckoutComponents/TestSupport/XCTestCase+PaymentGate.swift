//
//  XCTestCase+PaymentGate.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
extension XCTestCase {

    /// Runs `start`, waits until the merchant gate asks for a decision, runs `cancel`, then waits until the gate lets go.
    /// - Returns: The merchant's decision handler, for a test that answers after the cancellation.
    @MainActor
    func cancelWhileTheMerchantDecides(
        on checkoutScope: DefaultCheckoutScope,
        start: () -> Void,
        cancel: () -> Void
    ) async throws -> ((PrimerPaymentCreationDecision) -> Void)? {
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        checkoutScope.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
        start()
        _ = try await awaitValue(checkoutScope.isAwaitingPaymentDecisionStream, equalTo: true)
        cancel()
        _ = try await awaitValue(checkoutScope.isAwaitingPaymentDecisionStream, equalTo: false)
        return decide
    }

    /// A checkout scope whose own start-up has finished, so it no longer moves the navigation a test sets.
    @MainActor
    func makeSettledCheckoutScope() async throws -> DefaultCheckoutScope {
        let checkoutScope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator()
        )
        _ = try await awaitValue(checkoutScope.state, matching: {
            if case .initializing = $0 { false } else { true }
        })
        return checkoutScope
    }
}
