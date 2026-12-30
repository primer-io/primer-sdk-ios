//
//  CardFormNetworkSelectionWhilePayingTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// Selecting the card changes the client session, so a late detection must not do it under another method's payment.
@available(iOS 15.0, *)
@MainActor
final class CardFormNetworkSelectionWhilePayingTests: XCTestCase {

    private let detection = MockCardNetworkDetectionInteractor()
    private let selectionGate = NetworkSelectionGate()

    func test_detection_whileTheApplePaySheetIsOpen_selectsNothingUntilItCloses() async throws {
        try await withCardForm { checkoutScope, scope in
            let applePay = DefaultApplePayScope(checkoutScope: checkoutScope, applePayPresentationManager: MockApplePayPresentationManager())
            checkoutScope.paymentMethodScopeCache[PrimerPaymentMethodType.applePay.rawValue] = applePay
            applePay.structuredState.isLoading = true

            try await detectVisa(on: scope)
            XCTAssertEqual(detection.selectNetworkCallCount, 0)

            applePay.structuredState.isLoading = false
            try await detectVisa(on: scope)
            XCTAssertEqual(detection.selectNetworkCallCount, 1)
        }
    }

    func test_detection_whileAnotherPaymentProcesses_selectsNothing() async throws {
        try await withCardForm { checkoutScope, scope in
            checkoutScope.updateNavigationState(.processing)

            try await detectVisa(on: scope)

            XCTAssertEqual(detection.selectNetworkCallCount, 0)
        }
    }

    func test_detection_whileAQRCodeIsOnScreen_selectsNothingUntilTheCardFormReturns() async throws {
        try await withCardForm { checkoutScope, scope in
            checkoutScope.updateNavigationState(.paymentMethod(PrimerPaymentMethodType.xfersPayNow.rawValue))

            try await detectVisa(on: scope)
            XCTAssertEqual(detection.selectNetworkCallCount, 0)

            checkoutScope.updateNavigationState(.paymentMethod(PrimerPaymentMethodType.paymentCard.rawValue))
            try await detectVisa(on: scope)
            XCTAssertEqual(detection.selectNetworkCallCount, 1)
        }
    }

    func test_detection_onAnInlineCardFormUnderTheMethodList_selectsTheNetwork() async throws {
        try await withCardForm { checkoutScope, scope in
            checkoutScope.updateNavigationState(.paymentMethodSelection)

            try await detectVisa(on: scope)

            XCTAssertEqual(detection.selectNetworkCallCount, 1)
        }
    }

    private func detectVisa(on scope: DefaultCardFormScope) async throws {
        scope.autoSelectDetectedNetwork(CardNetwork.visa.rawValue)
        try await waitForHeldSelections(1, on: selectionGate)
        selectionGate.release()
        for _ in 0 ..< 100 { await Task.yield() }
    }

    private func withCardForm(_ body: (DefaultCheckoutScope, DefaultCardFormScope) async throws -> Void) async throws {
        let container = try await ContainerTestHelpers.createTestContainer()
        try await DIContainer.withContainer(container) {
            let checkoutScope = try await makeSettledCheckoutScope()
            let scope = DefaultCardFormScope(
                checkoutScope: checkoutScope,
                presentationContext: .fromPaymentSelection,
                processCardPaymentInteractor: MockProcessCardPaymentInteractor(),
                validateInputInteractor: MockValidateInputInteractor(),
                cardNetworkDetectionInteractor: detection,
                analyticsInteractor: MockAnalyticsInteractor(),
                configurationService: MockConfigurationService.withDefaultConfiguration()
            )
            scope.waitForNetworkSelection = selectionGate.wait
            try await body(checkoutScope, scope)
        }
    }
}
