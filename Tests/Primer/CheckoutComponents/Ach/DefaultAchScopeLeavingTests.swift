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

    override func tearDown() async throws {
        mockInteractor = nil
        retainedCheckoutScope = nil
        PrimerInternal.shared.currentIdempotencyKey = nil
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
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

    // MARK: - After the gate

    // With no merchant handler the gate only waits for the analytics events, so a Back there must still stop the run.
    @MainActor
    func test_onBack_whileTheSelectionIsTracked_withoutAHandler_createsNoPayment() async throws {
        // Given
        let tracking = NetworkSelectionGate()
        let failureShown = invertedExpectation("failure shown")
        let (scope, checkoutScope) = try await submitDetailsHoldingTheSelectionEvent(on: tracking)
        let observation = observeStoppedRunFailure(of: checkoutScope, fulfilling: failureShown)
        defer { observation.cancel() }

        // When
        scope.onBack()
        tracking.release()
        await fulfillment(of: [failureShown], timeout: 0.5)

        // Then
        XCTAssertEqual(mockInteractor.startPaymentAndGetStripeDataCallCount, 0)
    }

    @MainActor
    func test_theSelectionIsTracked_withoutAHandler_createsThePayment() async throws {
        // Given
        let tracking = NetworkSelectionGate()
        _ = try await submitDetailsHoldingTheSelectionEvent(on: tracking)

        // When
        tracking.release()
        try await waitUntilPaymentIsStarted()

        // Then
        XCTAssertEqual(mockInteractor.startPaymentAndGetStripeDataCallCount, 1)
    }

    // The payment request cannot be cancelled, so a run that Back stopped ends cancelled when the request returns.
    @MainActor
    func test_onBack_whileThePaymentIsCreated_thatEndsCancelled_showsNoFailure() async throws {
        // Given
        let tracking = NetworkSelectionGate()
        let created = NetworkSelectionGate()
        mockInteractor.onStartPaymentAndGetStripeData = {
            await created.wait()
            throw PrimerError.cancelled(paymentMethodType: PrimerPaymentMethodType.stripeAch.rawValue)
        }
        let failureShown = invertedExpectation("failure shown")
        let (scope, checkoutScope) = try await submitDetailsHoldingTheSelectionEvent(on: tracking)
        let observation = observeStoppedRunFailure(of: checkoutScope, fulfilling: failureShown)
        defer { observation.cancel() }
        tracking.release()
        try await waitForHeldSelections(1, on: created)

        // When
        scope.onBack()
        created.release()
        await fulfillment(of: [failureShown], timeout: 0.5)

        // Then
        XCTAssertEqual(mockInteractor.createBankCollectorCallCount, 0)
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

    /// Submits valid details with no merchant handler, and returns while the selection event of the gate waits for `tracking`.
    @MainActor
    private func submitDetailsHoldingTheSelectionEvent(on tracking: NetworkSelectionGate) async throws -> (DefaultAchScope, DefaultCheckoutScope) {
        await DIContainer.setContainer(try await ContainerTestHelpers.createTestContainer(analyticsInteractor: HoldingAnalyticsInteractor(gate: tracking)))
        mockInteractor.userDetailsResultToReturn = AchTestData.defaultUserDetails
        mockInteractor.stripeDataToReturn = AchTestData.defaultStripeData
        mockInteractor.bankCollectorViewControllerToReturn = UIViewController()
        let checkoutScope = DefaultCheckoutScope(
            clientToken: AchTestData.Constants.mockToken,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator()
        )
        retainedCheckoutScope = checkoutScope
        _ = try await awaitValue(checkoutScope.state, matching: { if case .initializing = $0 { false } else { true } })
        let scope = DefaultAchScope(
            checkoutScope: checkoutScope,
            presentationContext: .fromPaymentSelection,
            processAchInteractor: mockInteractor
        )
        scope.start()
        _ = try await awaitValue(scope.state, matching: { $0.step == .userDetailsCollection })
        XCTAssertEqual(tracking.heldCount, 0, "Only the payment's own selection event may wait")
        scope.submitUserDetails()
        try await waitForHeldSelections(1, on: tracking)
        return (scope, checkoutScope)
    }

    /// The checkout's own setup fails in these tests, so only the failures a stopped run could raise count.
    @MainActor
    private func observeStoppedRunFailure(of checkoutScope: DefaultCheckoutScope, fulfilling failureShown: XCTestExpectation) -> Task<Void, Never> {
        Task {
            for await state in checkoutScope.navigationStateStream {
                switch state {
                case .failure(.cancelled, _), .failure(.unknown, _): failureShown.fulfill()
                default: break
                }
            }
        }
    }

    @MainActor
    private func waitUntilPaymentIsStarted() async throws {
        for _ in 0..<200 where mockInteractor.startPaymentAndGetStripeDataCallCount < 1 {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    private func invertedExpectation(_ description: String) -> XCTestExpectation {
        let inverted = expectation(description: description)
        inverted.isInverted = true
        return inverted
    }
}

/// Holds the event that selects the method until the test releases it, so the gate has no merchant handler to wait for.
@available(iOS 15.0, *)
private actor HoldingAnalyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol {
    private let gate: NetworkSelectionGate

    init(gate: NetworkSelectionGate) {
        self.gate = gate
    }

    func trackEvent(_ eventType: AnalyticsEventType, metadata _: AnalyticsEventMetadata?) async {
        if eventType == .paymentMethodSelection { await gate.wait() }
    }

    func recordThreeDSOutcome(_: AnalyticsFunnelState.ThreeDSOutcome) async {}
}
