//
//  CheckoutNavigationStateTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
final class CheckoutNavigationStateTests: XCTestCase {

    // MARK: - Helpers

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

    private func makePaymentResult(paymentId: String) -> PaymentResult {
        PaymentResult(paymentId: paymentId, status: .success)
    }

    private func makeError(message: String, diagnosticsId: String = "test_diagnostics") -> PrimerError {
        PrimerError.unknown(message: message, diagnosticsId: diagnosticsId)
    }

    // MARK: - Simple State Equality

    func test_loading_equalsLoading() {
        XCTAssertEqual(CheckoutNavigationState.loading, .loading)
    }

    func test_paymentMethodSelection_equalsPaymentMethodSelection() {
        XCTAssertEqual(CheckoutNavigationState.paymentMethodSelection, .paymentMethodSelection)
    }

    func test_vaultedPaymentMethods_equalsVaultedPaymentMethods() {
        XCTAssertEqual(CheckoutNavigationState.vaultedPaymentMethods, .vaultedPaymentMethods)
    }

    func test_processing_equalsProcessing() {
        XCTAssertEqual(CheckoutNavigationState.processing, .processing)
    }

    func test_dismissed_equalsDismissed() {
        XCTAssertEqual(CheckoutNavigationState.dismissed, .dismissed)
    }

    // MARK: - Payment Method Equality

    func test_paymentMethod_sameType_areEqual() {
        XCTAssertEqual(
            CheckoutNavigationState.paymentMethod("PAYMENT_CARD"),
            .paymentMethod("PAYMENT_CARD")
        )
    }

    func test_paymentMethod_differentType_areNotEqual() {
        XCTAssertNotEqual(
            CheckoutNavigationState.paymentMethod("PAYMENT_CARD"),
            .paymentMethod("PAYPAL")
        )
    }

    // MARK: - Success Equality

    func test_success_samePaymentId_areEqual() {
        let state1 = CheckoutNavigationState.success(makePaymentResult(paymentId: "pay_123"))
        let state2 = CheckoutNavigationState.success(makePaymentResult(paymentId: "pay_123"))
        XCTAssertEqual(state1, state2)
    }

    func test_success_differentPaymentId_areNotEqual() {
        let state1 = CheckoutNavigationState.success(makePaymentResult(paymentId: "pay_123"))
        let state2 = CheckoutNavigationState.success(makePaymentResult(paymentId: "pay_456"))
        XCTAssertNotEqual(state1, state2)
    }

    // MARK: - Failure Equality

    func test_failure_sameDiagnosticsId_areEqual() {
        let state1 = CheckoutNavigationState.failure(makeError(message: "Payment failed", diagnosticsId: "diag_1"))
        let state2 = CheckoutNavigationState.failure(makeError(message: "Payment failed", diagnosticsId: "diag_1"))
        XCTAssertEqual(state1, state2)
    }

    func test_failure_differentDiagnosticsId_areNotEqual() {
        let state1 = CheckoutNavigationState.failure(makeError(message: "Payment failed", diagnosticsId: "diag_1"))
        let state2 = CheckoutNavigationState.failure(makeError(message: "Network error", diagnosticsId: "diag_2"))
        XCTAssertNotEqual(state1, state2)
    }

    func test_failure_sameMessageDifferentDiagnosticsId_areNotEqual() {
        let state1 = CheckoutNavigationState.failure(makeError(message: "Payment failed", diagnosticsId: "diag_1"))
        let state2 = CheckoutNavigationState.failure(makeError(message: "Payment failed", diagnosticsId: "diag_2"))
        XCTAssertNotEqual(state1, state2)
    }

    // MARK: - Delete Confirmation Equality

    func test_deleteConfirmation_sameMethod_areEqual() {
        let state1 = CheckoutNavigationState.deleteVaultedPaymentMethodConfirmation(makeVaultedPaymentMethod(id: "vault_123"))
        let state2 = CheckoutNavigationState.deleteVaultedPaymentMethodConfirmation(makeVaultedPaymentMethod(id: "vault_123"))
        XCTAssertEqual(state1, state2)
    }

    func test_deleteConfirmation_differentMethod_areNotEqual() {
        let state1 = CheckoutNavigationState.deleteVaultedPaymentMethodConfirmation(makeVaultedPaymentMethod(id: "vault_123"))
        let state2 = CheckoutNavigationState.deleteVaultedPaymentMethodConfirmation(makeVaultedPaymentMethod(id: "vault_456"))
        XCTAssertNotEqual(state1, state2)
    }

    // MARK: - Cross-Type Inequality

    func test_differentSimpleTypes_areNotEqual() {
        let states: [CheckoutNavigationState] = [
            .loading, .paymentMethodSelection, .vaultedPaymentMethods, .processing, .dismissed
        ]

        for lhsIndex in 0..<states.count {
            for rhsIndex in (lhsIndex + 1)..<states.count {
                XCTAssertNotEqual(states[lhsIndex], states[rhsIndex])
            }
        }
    }

    func test_paymentMethod_notEqual_toOtherTypes() {
        XCTAssertNotEqual(CheckoutNavigationState.paymentMethod("PAYMENT_CARD"), .loading)
    }

    func test_success_notEqual_toOtherTypes() {
        XCTAssertNotEqual(
            CheckoutNavigationState.success(makePaymentResult(paymentId: "pay_123")),
            .processing
        )
    }

    func test_failure_notEqual_toOtherTypes() {
        XCTAssertNotEqual(
            CheckoutNavigationState.failure(makeError(message: "Error")),
            .loading
        )
    }

    // MARK: - presentsInlineFlowSheet (drives InlineFlowHost .sheet(item:))

    private func presents(
        _ state: CheckoutNavigationState,
        isSheetOpen: Bool = false,
        showsPaymentStatusSheet: Bool = true
    ) -> Bool {
        state.presentsInlineFlowSheet(isSheetOpen: isSheetOpen, showsPaymentStatusSheet: showsPaymentStatusSheet)
    }

    func test_presentsInlineFlowSheet_flowStates_areTrue() {
        XCTAssertTrue(presents(.paymentMethod("PAYMENT_CARD")))
        XCTAssertTrue(presents(.processing))
        XCTAssertTrue(presents(.success(makePaymentResult(paymentId: "pay_1"))))
        XCTAssertTrue(presents(.failure(makeError(message: "Error"))))
    }

    // Without the status sheet the merchant shows the payment, but an open sheet stays: closing it
    // mid-payment would send the scope back to the merchant's list.
    func test_presentsInlineFlowSheet_withoutPaymentStatusSheet_onlyKeepsAnOpenSheet() {
        let statusStates: [CheckoutNavigationState] = [
            .processing, .success(makePaymentResult(paymentId: "pay_1")), .failure(makeError(message: "Error"))
        ]
        for state in statusStates {
            XCTAssertFalse(presents(state, showsPaymentStatusSheet: false), "\(state)")
            XCTAssertTrue(presents(state, isSheetOpen: true, showsPaymentStatusSheet: false), "\(state)")
        }
        XCTAssertTrue(presents(.paymentMethod("PAYPAL"), showsPaymentStatusSheet: false))
        XCTAssertTrue(presents(.cvvRecapture, showsPaymentStatusSheet: false))
        XCTAssertTrue(presents(.vaultedPaymentMethods, showsPaymentStatusSheet: false))
        XCTAssertFalse(presents(.paymentMethodSelection, isSheetOpen: true, showsPaymentStatusSheet: false))
    }

    // Regression: both vault states used to be excluded from the inline sheet, so `showAll()` and the
    // delete confirmation it leads to were silently inert for every inline merchant.
    func test_presentsInlineFlowSheet_vaultManagementStates_areTrue() {
        XCTAssertTrue(presents(.vaultedPaymentMethods))
        XCTAssertTrue(presents(.deleteVaultedPaymentMethodConfirmation(makeVaultedPaymentMethod(id: "v1"))))
    }

    // A merchant-owned pay button has nowhere to put the CVV field, so the SDK has to raise it.
    func test_presentsInlineFlowSheet_cvvRecapture_isTrue() {
        XCTAssertTrue(presents(.cvvRecapture))
    }

    // The hand-written `==` ends in `default: false`, so a case without its own arm would be unequal
    // to itself and re-fire every animation and inequality guard that reads this state.
    func test_equality_cvvRecapture_equalsItself() {
        XCTAssertEqual(CheckoutNavigationState.cvvRecapture, .cvvRecapture)
        XCTAssertNotEqual(CheckoutNavigationState.cvvRecapture, .processing)
    }

    // States the merchant's own embedded content renders; presenting them would double up.
    func test_presentsInlineFlowSheet_merchantOwnedStates_areFalse() {
        XCTAssertFalse(presents(.loading))
        XCTAssertFalse(presents(.paymentMethodSelection))
        XCTAssertFalse(presents(.dismissed))
    }
}
