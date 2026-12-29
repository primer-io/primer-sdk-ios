//
//  CardFormRetryAfterFailureTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import XCTest

/// After a failed payment the shopper pays again from the same form, so a field that still had focus
/// when Pay was tapped must not leave the Pay button disabled.
@available(iOS 15.0, *)
@MainActor
final class CardFormRetryAfterFailureTests: XCTestCase {

    func test_gateAbort_withTheNameFieldFocused_keepsTheFormPayable() async throws {
        try await assertPayableAfterFailure(focusing: AccessibilityIdentifiers.CardForm.cardholderNameField) { checkoutScope, _ in
            checkoutScope.onBeforePaymentCreate = { _, decide in decide(.abortPaymentCreation(withErrorMessage: "No")) }
        }
    }

    func test_decline_withTheCvvFieldFocused_keepsTheFormPayable() async throws {
        try await assertPayableAfterFailure(focusing: AccessibilityIdentifiers.CardForm.cvcField) { _, payments in
            payments.errorToThrow = PrimerError.paymentFailed(
                paymentMethodType: "PAYMENT_CARD", paymentId: "pay-1", orderId: nil, status: "DECLINED"
            )
        }
    }

    private func assertPayableAfterFailure(
        focusing focusedField: String,
        failure: (DefaultCheckoutScope, MockProcessCardPaymentInteractor) -> Void
    ) async throws {
        let container = try await ContainerTestHelpers.createTestContainer()
        _ = try await container.register(ValidationService.self).asSingleton().with { _ in DefaultValidationService() }

        try await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let payments = MockProcessCardPaymentInteractor()
            failure(checkoutScope, payments)
            let scope = DefaultCardFormScope(
                checkoutScope: checkoutScope,
                processCardPaymentInteractor: payments,
                cardNetworkDetectionInteractor: MockCardNetworkDetectionInteractor(),
                analyticsInteractor: MockAnalyticsInteractor(),
                configurationService: MockConfigurationService.withDefaultConfiguration()
            )
            let session = PrimerCardFormSession(scope: scope)
            let host = FormHost(
                VStack {
                    CardFormDefaults.cardDetails(session)
                    CardFormDefaults.submitButton(session)
                }
                .environment(\.diContainer, container)
            )
            defer { host.dismantle() }
            await host.settle()

            // The focused field is typed last, the way a shopper fills the form and then taps Pay.
            let entries = [
                (AccessibilityIdentifiers.CardForm.cardNumberField, TestData.CardNumbers.validVisaAlternate),
                (AccessibilityIdentifiers.CardForm.expiryField, "03/30"),
                (AccessibilityIdentifiers.CardForm.cvcField, "737"),
                (AccessibilityIdentifiers.CardForm.cardholderNameField, "John Doe")
            ]
            for (field, value) in entries.filter({ $0.0 != focusedField }) + entries.filter({ $0.0 == focusedField }) {
                try await host.type(value, into: field, keepsFocus: field == focusedField)
            }
            XCTAssertTrue(try host.field(focusedField).isFirstResponder)
            try await withTimeout(10) {
                while !session.state.isValid { try await Task.sleep(nanoseconds: 20_000_000) }
            }

            await scope.performSubmit()
            await host.settle()

            guard case .failure = checkoutScope.navigationState else {
                return XCTFail("expected a failed attempt, got \(checkoutScope.navigationState)")
            }
            XCTAssertFalse(session.state.isLoading)
            XCTAssertTrue(
                session.state.isValid,
                "\(scope.fieldValidationStates), errors: \(scope.structuredState.fieldErrors.map(\.fieldType))"
            )
        }
    }
}

/// Hosts the form in a key window, because only a key window lets a field take focus.
@available(iOS 15.0, *)
@MainActor
private final class FormHost<Content: View> {
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    private let controller: UIHostingController<Content>
    private let previousKeyWindow = UIApplication.shared.connectedScenes
        .compactMap { ($0 as? UIWindowScene)?.keyWindow }
        .first

    init(_ view: Content) {
        controller = UIHostingController(rootView: view)
        window.rootViewController = controller
        window.makeKeyAndVisible()
    }

    func settle() async {
        controller.view.layoutIfNeeded()
        try? await Task.sleep(nanoseconds: 300_000_000)
        controller.view.layoutIfNeeded()
    }

    func field(_ container: String) throws -> UITextField {
        let id = AccessibilityIdentifiers.inputField(within: container)
        return try XCTUnwrap(Self.textFields(in: controller.view).first { $0.accessibilityIdentifier == id }, id)
    }

    /// Pastes the whole value, as AutoFill does.
    func type(_ value: String, into container: String, keepsFocus: Bool) async throws {
        let field = try field(container)
        XCTAssertTrue(field.becomeFirstResponder(), container)
        await settle()
        _ = field.delegate?.textField?(field, shouldChangeCharactersIn: NSRange(location: 0, length: 0), replacementString: value)
        if !keepsFocus { field.resignFirstResponder() }
        await settle()
    }

    func dismantle() {
        window.isHidden = true
        window.rootViewController = nil
        previousKeyWindow?.makeKey()
    }

    private static func textFields(in view: UIView) -> [UITextField] {
        (view as? UITextField).map { [$0] } ?? view.subviews.flatMap(textFields(in:))
    }
}
