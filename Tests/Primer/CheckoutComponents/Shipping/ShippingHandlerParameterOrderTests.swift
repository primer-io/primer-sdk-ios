//
//  ShippingHandlerParameterOrderTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK
import XCTest

/// Compiles the pre-shipping trailing-closure call sites. A shipping handler placed before the
/// existing closure would capture the trailing closure and break these at build time.
@available(iOS 15.0, *)
@MainActor
final class ShippingHandlerParameterOrderTests: XCTestCase {

    func test_trailingClosure_stillBindsToTheExistingClosure() {
        let callSites: [() -> Void] = [
            { _ = PrimerCheckout(clientToken: "token") { _ in } },
            { _ = PrimerCheckoutSession(clientToken: "token") { "key" } },
            { PrimerCheckoutPresenter.presentCheckout(clientToken: "token", primerSettings: PrimerSettings()) {} },
            {
                PrimerCheckoutPresenter.presentCheckout(
                    clientToken: "token", from: UIViewController(), primerSettings: PrimerSettings()
                ) {}
            },
            {
                PrimerCheckoutPresenter.presentCheckout(
                    clientToken: "token",
                    from: UIViewController(),
                    primerSettings: PrimerSettings(),
                    primerTheme: PrimerCheckoutTheme()
                ) {}
            }
        ]

        XCTAssertEqual(callSites.count, 5)
    }

    /// The gate comes last, so a completion next to it is labelled or written as the first of two trailing closures.
    func test_gateCallSites_compile() {
        let gate: BeforePaymentCreateHandler = { _, decide in decide(.continuePaymentCreation(withIdempotencyKey: "key")) }
        let callSites: [() -> Void] = [
            { _ = PrimerCheckout(clientToken: "token", onCompletion: { _ in }, onBeforePaymentCreate: gate) },
            { _ = PrimerCheckout(clientToken: "token") { _ in } onBeforePaymentCreate: { _, decide in decide(.continuePaymentCreation()) } },
            {
                PrimerCheckoutPresenter.presentCheckout(
                    clientToken: "token", primerSettings: PrimerSettings(), completion: {}, onBeforePaymentCreate: gate
                )
            },
            {
                PrimerCheckoutPresenter.presentCheckout(
                    clientToken: "token", from: UIViewController(), primerSettings: PrimerSettings(), onBeforePaymentCreate: gate
                )
            },
            {
                PrimerCheckoutPresenter.presentCheckout(
                    clientToken: "token", from: UIViewController(), primerSettings: PrimerSettings()
                ) {} onBeforePaymentCreate: { _, decide in
                    decide(.abortPaymentCreation(withErrorMessage: "no"))
                }
            },
            {
                PrimerCheckoutPresenter.presentCheckout(
                    clientToken: "token",
                    from: UIViewController(),
                    primerSettings: PrimerSettings(),
                    primerTheme: PrimerCheckoutTheme(),
                    onBeforePaymentCreate: gate
                )
            }
        ]

        XCTAssertEqual(callSites.count, 6)
    }
}
