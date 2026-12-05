//
//  IPay88LinkedModuleTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
@MainActor
final class IPay88LinkedModuleTests: XCTestCase {

    override func tearDown() async throws {
        PaymentMethodRegistry.shared.reset()
        try await super.tearDown()
    }

    func test_isSDKLinked_isTrue() {
        XCTAssertTrue(IPay88PaymentMethod.isSDKLinked)
    }

    func test_makePresenter_returnsTheVendorPresenter() {
        XCTAssertTrue(IPay88PaymentMethod.makePresenter() is IPay88SDKPresenter)
    }

    func test_missingWarnings_skipsIPay88() {
        XCTAssertEqual(OptionalSDKModule.missingWarnings(for: [PrimerPaymentMethodType.iPay88Card.rawValue]), [])
    }

    func test_checkoutScope_registersIPay88() {
        _ = DefaultCheckoutScope(clientToken: "test-token", settings: PrimerSettings(), navigator: CheckoutNavigator())

        XCTAssertTrue(PaymentMethodRegistry.shared.registeredTypes.contains(PrimerPaymentMethodType.iPay88Card.rawValue))
    }
}
