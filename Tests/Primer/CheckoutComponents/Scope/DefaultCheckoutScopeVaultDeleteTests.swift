//
//  DefaultCheckoutScopeVaultDeleteTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// Where the shopper lands after the confirmation screen deletes a saved method.
@available(iOS 15.0, *)
@MainActor
final class DefaultCheckoutScopeVaultDeleteTests: XCTestCase {

    private var sut: DefaultCheckoutScope!

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        // Settled first: the scope's own init navigates, and that would reset the stack behind the test's back.
        sut = try await ContainerTestHelpers.createSettledCheckoutScope()
        sut.updateNavigationState(.paymentMethodSelection)
        sut.paymentMethodSelectionInternal.collapsePaymentMethods()
        sut.updateNavigationState(.vaultedPaymentMethods)
        sut.setVaultEditing(true)
        sut.updateNavigationState(.deleteVaultedPaymentMethodConfirmation(makeVaultedPaymentMethod(id: "vault_1")))
    }

    override func tearDown() async throws {
        sut = nil
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_finishingADelete_withNoSavedMethodsLeft_returnsToSelection() {
        sut.setVaultedPaymentMethods([])

        sut.finishVaultedPaymentMethodDelete()

        XCTAssertEqual(sut.currentNavigationState, .paymentMethodSelection)
        XCTAssertEqual(sut.checkoutNavigator.checkoutCoordinator.navigationStack, [.paymentMethodSelection])
        XCTAssertFalse(sut.isVaultEditing)
        XCTAssertTrue(sut.paymentMethodSelectionInternal.currentState.isPaymentMethodsExpanded)
    }

    func test_finishingADelete_withSavedMethodsLeft_returnsToTheList() {
        sut.setVaultedPaymentMethods([makeVaultedPaymentMethod(id: "vault_2")])

        sut.finishVaultedPaymentMethodDelete()

        XCTAssertEqual(sut.checkoutNavigator.checkoutCoordinator.navigationStack, [.paymentMethodSelection, .vaultedPaymentMethods])
        XCTAssertTrue(sut.isVaultEditing)
        XCTAssertFalse(sut.paymentMethodSelectionInternal.currentState.isPaymentMethodsExpanded)
    }

    private func makeVaultedPaymentMethod(id: String) -> PrimerHeadlessUniversalCheckout.VaultedPaymentMethod {
        let data = try! JSONSerialization.data(withJSONObject: ["last4Digits": "4242"]) // swiftlint:disable:this force_try
        let instrumentData = try! JSONDecoder().decode( // swiftlint:disable:this force_try
            Response.Body.Tokenization.PaymentInstrumentData.self,
            from: data
        )
        return PrimerHeadlessUniversalCheckout.VaultedPaymentMethod(
            id: id,
            paymentMethodType: PrimerPaymentMethodType.paymentCard.rawValue,
            paymentInstrumentType: .paymentCard,
            paymentInstrumentData: instrumentData,
            analyticsId: "analytics_\(id)"
        )
    }
}
