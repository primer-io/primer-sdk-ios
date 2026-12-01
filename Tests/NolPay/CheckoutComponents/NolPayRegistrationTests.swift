//
//  NolPayRegistrationTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

#if canImport(PrimerNolPaySDK)
    @testable import PrimerSDK
    import XCTest

    @available(iOS 15.0, *)
    @MainActor
    final class NolPayRegistrationTests: XCTestCase {

        override func tearDown() async throws {
            PaymentMethodRegistry.shared.reset()
            try await super.tearDown()
        }

        func test_checkoutScopeInit_withNolPaySDKLinked_registersNolPay() {
            _ = DefaultCheckoutScope(clientToken: "test-token", settings: PrimerSettings(), navigator: CheckoutNavigator())

            let types = PaymentMethodRegistry.shared.registeredTypes
            XCTAssertTrue(types.contains("PAYMENT_CARD"))
            XCTAssertTrue(types.contains("NOL_PAY"))
        }
    }
#endif
