//
//  CardFormFieldsViewTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

@available(iOS 15.0, *)
final class CardFormFieldsViewTests: XCTestCase {
    func test_billingRows_fullAddress_pairsTheNamesAndPostalCodeWithCity() {
        let rows = CardFormFieldsView.billingRows(
            [.countryCode, .firstName, .lastName, .addressLine1, .addressLine2, .postalCode, .city, .state]
        )

        XCTAssertEqual(
            rows,
            [[.countryCode], [.firstName, .lastName], [.addressLine1], [.addressLine2], [.postalCode, .city], [.state]]
        )
    }

    func test_billingRows_partnerMissingOrNotNext_keepsTheFieldAlone() {
        XCTAssertEqual(CardFormFieldsView.billingRows([.postalCode, .state]), [[.postalCode], [.state]])
        XCTAssertEqual(CardFormFieldsView.billingRows([.city, .postalCode]), [[.city], [.postalCode]])
        XCTAssertEqual(CardFormFieldsView.billingRows([.firstName, .addressLine1, .lastName]), [[.firstName], [.addressLine1], [.lastName]])
    }

    // A merchant decision that drops ends the loading, and the shopper must be able to pay again without retyping.
    @MainActor
    func test_formThatLeavesLoading_keepsTheNameTypedLastValid() async throws {
        try await assertStaysValidAfterLoading(typingLast: AccessibilityIdentifiers.CardForm.cardholderNameField, "Test Shopper")
    }

    @MainActor
    func test_formThatLeavesLoading_keepsTheSecurityCodeTypedLastValid() async throws {
        try await assertStaysValidAfterLoading(typingLast: AccessibilityIdentifiers.CardForm.cvcField, "737")
    }

    /// Hosts the form in a window, so the field typed last keeps the focus when the form starts loading.
    @MainActor
    private func assertStaysValidAfterLoading(typingLast fieldIdentifier: String, _ text: String) async throws {
        let container = try await ContainerTestHelpers.createTestContainer()
        _ = try await container.register(ValidationService.self).asSingleton().with { _ in DefaultValidationService() }

        try await DIContainer.withContainer(container) {
            let scope = DefaultCardFormScope(
                checkoutScope: await ContainerTestHelpers.createMockCheckoutScope(),
                presentationContext: .fromPaymentSelection,
                processCardPaymentInteractor: MockProcessCardPaymentInteractor(),
                validateInputInteractor: MockValidateInputInteractor(),
                cardNetworkDetectionInteractor: MockCardNetworkDetectionInteractor(),
                analyticsInteractor: MockAnalyticsInteractor(),
                configurationService: MockConfigurationService.withDefaultConfiguration()
            )
            let controller = UIHostingController(rootView: CardFormFieldsView(scope: scope, section: .card).environment(\.diContainer, container))
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
            window.rootViewController = controller
            window.isHidden = false
            defer {
                window.isHidden = true
                window.rootViewController = nil
            }
            func settle() async {
                controller.view.layoutIfNeeded()
                try? await Task.sleep(nanoseconds: 300_000_000)
                controller.view.layoutIfNeeded()
            }
            await settle()
            scope.updateCardNumber("4111111111111111")
            scope.updateExpiryDate("03/30")
            scope.updateCvv("737")
            scope.updateCardholderName("Test Shopper")
            await settle()

            let field = try XCTUnwrap(Self.textField(AccessibilityIdentifiers.inputField(within: fieldIdentifier), in: controller.view))
            XCTAssertTrue(field.becomeFirstResponder())
            _ = field.delegate?.textField?(field, shouldChangeCharactersIn: NSRange(location: 0, length: text.utf16.count), replacementString: "")
            for (offset, character) in text.enumerated() {
                _ = field.delegate?.textField?(field, shouldChangeCharactersIn: NSRange(location: offset, length: 0), replacementString: String(character))
            }
            await settle()
            XCTAssertTrue(field.isFirstResponder)
            XCTAssertTrue(scope.structuredState.isValid)

            scope.structuredState.isLoading = true
            await settle()
            scope.structuredState.isLoading = false
            await settle()

            XCTAssertTrue(scope.structuredState.isValid, "Pay stays disabled until the shopper retypes the field")
        }
    }

    private static func textField(_ identifier: String, in view: UIView) -> UITextField? {
        if let field = view as? UITextField, field.accessibilityIdentifier == identifier { return field }
        return view.subviews.lazy.compactMap { textField(identifier, in: $0) }.first
    }
}
