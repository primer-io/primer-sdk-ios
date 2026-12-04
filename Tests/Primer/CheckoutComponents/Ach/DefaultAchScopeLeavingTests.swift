//
//  DefaultAchScopeLeavingTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import UIKit
import XCTest

/// The shopper leaves ACH while its details save, so the save that lands later asks no merchant and creates no payment.
@available(iOS 15.0, *)
final class DefaultAchScopeLeavingTests: XCTestCase {

    private var mockInteractor: MockProcessAchPaymentInteractor!
    // DefaultAchScope holds checkoutScope weakly, so the test keeps it.
    private var retainedCheckoutScope: DefaultCheckoutScope?

    override func setUp() {
        super.setUp()
        mockInteractor = MockProcessAchPaymentInteractor()
    }

    override func tearDown() {
        mockInteractor = nil
        retainedCheckoutScope = nil
        PrimerInternal.shared.currentIdempotencyKey = nil
        super.tearDown()
    }

    @MainActor
    func test_onBack_whileTheDetailsSave_neitherAsksTheMerchantNorCreatesThePayment() async throws {
        // Given
        let save = NetworkSelectionGate()
        let merchantAsked = invertedExpectation("merchant asked")
        let (scope, _) = try await submitDetailsHoldingTheSave(on: save, merchantAsked: merchantAsked)

        // When
        scope.onBack()
        save.release()
        await fulfillment(of: [merchantAsked], timeout: 0.5)

        // Then
        XCTAssertEqual(mockInteractor.patchUserDetailsCallCount, 1)
        XCTAssertEqual(mockInteractor.startPaymentAndGetStripeDataCallCount, 0)
    }

    @MainActor
    func test_cancel_fromSelection_whileTheDetailsSave_neitherAsksTheMerchantNorCreatesThePayment() async throws {
        // Given
        let save = NetworkSelectionGate()
        let merchantAsked = invertedExpectation("merchant asked")
        let (scope, _) = try await submitDetailsHoldingTheSave(on: save, merchantAsked: merchantAsked)

        // When
        scope.cancel()
        save.release()
        await fulfillment(of: [merchantAsked], timeout: 0.5)

        // Then
        XCTAssertEqual(mockInteractor.startPaymentAndGetStripeDataCallCount, 0)
    }

    @MainActor
    func test_cancel_direct_whileTheDetailsSave_neitherAsksTheMerchantNorCreatesThePayment() async throws {
        // Given
        let save = NetworkSelectionGate()
        let merchantAsked = invertedExpectation("merchant asked")
        let (scope, _) = try await submitDetailsHoldingTheSave(
            on: save, merchantAsked: merchantAsked, presentationContext: .direct
        )

        // When
        scope.cancel()
        save.release()
        await fulfillment(of: [merchantAsked], timeout: 0.5)

        // Then
        XCTAssertEqual(mockInteractor.startPaymentAndGetStripeDataCallCount, 0)
    }

    @MainActor
    func test_sheetSwipe_whileTheDetailsSave_neitherAsksTheMerchantNorCreatesThePayment() async throws {
        // Given
        let save = NetworkSelectionGate()
        let merchantAsked = invertedExpectation("merchant asked")
        let (scope, checkoutScope) = try await submitDetailsHoldingTheSave(on: save, merchantAsked: merchantAsked)
        checkoutScope.paymentMethodScopeCache[PrimerPaymentMethodType.stripeAch.rawValue] = scope
        checkoutScope.updateNavigationState(.paymentMethod(PrimerPaymentMethodType.stripeAch.rawValue))

        // When: what the inline host does when the shopper swipes the sheet away
        checkoutScope.cancelActivePaymentMethod(returnToSelection: true)
        save.release()
        await fulfillment(of: [merchantAsked], timeout: 0.5)

        // Then
        XCTAssertEqual(mockInteractor.startPaymentAndGetStripeDataCallCount, 0)
    }

    @MainActor
    func test_checkoutDidClose_whileTheDetailsSave_neitherAsksTheMerchantNorCreatesThePayment() async throws {
        // Given
        let save = NetworkSelectionGate()
        let merchantAsked = invertedExpectation("merchant asked")
        let (scope, _) = try await submitDetailsHoldingTheSave(on: save, merchantAsked: merchantAsked)

        // When
        scope.checkoutDidClose()
        save.release()
        await fulfillment(of: [merchantAsked], timeout: 0.5)

        // Then
        XCTAssertEqual(mockInteractor.startPaymentAndGetStripeDataCallCount, 0)
    }

    @MainActor
    func test_onBack_whileTheDetailsSave_thatThenFails_showsNoFailure() async throws {
        // Given
        let save = NetworkSelectionGate()
        let merchantAsked = invertedExpectation("merchant asked")
        let failureShown = invertedExpectation("failure shown")
        let (scope, checkoutScope) = try await submitDetailsHoldingTheSave(
            on: save, merchantAsked: merchantAsked, saveError: PrimerError.unknown(message: "Details not saved")
        )
        let observation = Task {
            for await state in checkoutScope.navigationStateStream {
                if case .failure(.unknown, _) = state { failureShown.fulfill() }
            }
        }
        defer { observation.cancel() }

        // When
        scope.onBack()
        save.release()

        // Then
        await fulfillment(of: [merchantAsked, failureShown], timeout: 0.5)
    }

    // MARK: - Helpers

    /// Submits valid details on a retained checkout and returns while their save waits for `save` to release it.
    @MainActor
    private func submitDetailsHoldingTheSave(
        on save: NetworkSelectionGate,
        merchantAsked: XCTestExpectation,
        presentationContext: PresentationContext = .fromPaymentSelection,
        saveError: Error? = nil
    ) async throws -> (DefaultAchScope, DefaultCheckoutScope) {
        mockInteractor.userDetailsResultToReturn = AchTestData.defaultUserDetails
        mockInteractor.stripeDataToReturn = AchTestData.defaultStripeData
        mockInteractor.bankCollectorViewControllerToReturn = UIViewController()
        mockInteractor.onPatchUserDetails = { _, _, _ in
            await save.wait()
            if let saveError { throw saveError }
        }
        let checkoutScope = DefaultCheckoutScope(
            clientToken: AchTestData.Constants.mockToken,
            settings: PrimerSettings(),
            navigator: CheckoutNavigator()
        )
        retainedCheckoutScope = checkoutScope
        let scope = DefaultAchScope(
            checkoutScope: checkoutScope,
            presentationContext: presentationContext,
            processAchInteractor: mockInteractor
        )
        checkoutScope.onBeforePaymentCreate = { _, decide in
            merchantAsked.fulfill()
            decide(.continuePaymentCreation())
        }
        scope.start()
        _ = try await awaitValue(scope.state, matching: { $0.step == .userDetailsCollection })
        scope.submitUserDetails()
        try await waitForHeldSelections(1, on: save)
        return (scope, checkoutScope)
    }

    private func invertedExpectation(_ description: String) -> XCTestExpectation {
        let inverted = expectation(description: description)
        inverted.isInverted = true
        return inverted
    }
}
