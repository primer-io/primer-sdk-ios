//
//  InvokeBeforePaymentCreateTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
@MainActor
final class InvokeBeforePaymentCreateTests: XCTestCase {

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        SDKSessionHelper.setUp()
        PrimerInternal.shared.currentIdempotencyKey = nil
    }

    override func tearDown() async throws {
        PrimerInternal.shared.currentIdempotencyKey = nil
        SDKSessionHelper.tearDown()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    // MARK: - onBeforePaymentCreate Property Tests

    func test_onBeforePaymentCreate_isNilByDefault() {
        // Given
        let scope = createScope()

        // Then
        XCTAssertNil(scope.onBeforePaymentCreate)
    }

    func test_onBeforePaymentCreate_canBeSet() {
        // Given
        let scope = createScope()

        // When
        scope.onBeforePaymentCreate = { _, decisionHandler in
            decisionHandler(.continuePaymentCreation())
        }

        // Then
        XCTAssertNotNil(scope.onBeforePaymentCreate)
    }

    func test_onBeforePaymentCreate_canBeSetToNil() {
        // Given
        let scope = createScope()
        scope.onBeforePaymentCreate = { _, decisionHandler in
            decisionHandler(.continuePaymentCreation())
        }

        // When
        scope.onBeforePaymentCreate = nil

        // Then
        XCTAssertNil(scope.onBeforePaymentCreate)
    }

    // MARK: - invokeBeforePaymentCreate Tests

    func test_invokeBeforePaymentCreate_whenCallbackIsNil_shouldNotThrow() async throws {
        // Given
        let scope = createScope()
        scope.onBeforePaymentCreate = nil

        // When / Then — should not throw
        try await scope.invokeBeforePaymentCreate(paymentMethodType: "PAYMENT_CARD")
    }

    func test_invokeBeforePaymentCreate_whenCallbackIsNil_shouldNotSetIdempotencyKey() async throws {
        // Given
        let scope = createScope()
        scope.onBeforePaymentCreate = nil

        // When
        try await scope.invokeBeforePaymentCreate(paymentMethodType: "PAYMENT_CARD")

        // Then
        XCTAssertNil(PrimerInternal.shared.currentIdempotencyKey)
    }

    func test_invokeBeforePaymentCreate_withContinueAndKey_shouldStoreIdempotencyKey() async throws {
        // Given
        let expectedKey = "cc-test-key-123"
        let scope = createScope()
        scope.onBeforePaymentCreate = { _, decisionHandler in
            decisionHandler(.continuePaymentCreation(withIdempotencyKey: expectedKey))
        }

        // When
        try await scope.invokeBeforePaymentCreate(paymentMethodType: "PAYMENT_CARD")

        // Then
        XCTAssertEqual(PrimerInternal.shared.currentIdempotencyKey, expectedKey)
    }

    func test_invokeBeforePaymentCreate_withContinueWithoutKey_shouldStoreNilIdempotencyKey() async throws {
        // Given
        let scope = createScope()
        scope.onBeforePaymentCreate = { _, decisionHandler in
            decisionHandler(.continuePaymentCreation())
        }

        // When
        try await scope.invokeBeforePaymentCreate(paymentMethodType: "PAYMENT_CARD")

        // Then
        XCTAssertNil(PrimerInternal.shared.currentIdempotencyKey)
    }

    func test_invokeBeforePaymentCreate_withAbort_shouldThrowMerchantError() async {
        // Given
        let scope = createScope()
        scope.onBeforePaymentCreate = { _, decisionHandler in
            decisionHandler(.abortPaymentCreation(withErrorMessage: "User cancelled"))
        }

        // When / Then
        do {
            try await scope.invokeBeforePaymentCreate(paymentMethodType: "PAYMENT_CARD")
            XCTFail("Expected error but got success")
        } catch {
            guard let primerError = error as? PrimerError else {
                XCTFail("Expected PrimerError but got \(type(of: error))")
                return
            }
            if case let .merchantError(message, _) = primerError {
                XCTAssertEqual(message, "User cancelled")
            } else {
                XCTFail("Expected merchantError but got \(primerError)")
            }
        }
    }

    func test_invokeBeforePaymentCreate_withAbortNilMessage_shouldThrowDefaultMessage() async {
        // Given
        let scope = createScope()
        scope.onBeforePaymentCreate = { _, decisionHandler in
            decisionHandler(.abortPaymentCreation(withErrorMessage: nil))
        }

        // When / Then
        do {
            try await scope.invokeBeforePaymentCreate(paymentMethodType: "PAYMENT_CARD")
            XCTFail("Expected error but got success")
        } catch {
            guard let primerError = error as? PrimerError else {
                XCTFail("Expected PrimerError but got \(type(of: error))")
                return
            }
            if case let .merchantError(message, _) = primerError {
                XCTAssertEqual(message, "Payment creation aborted")
            } else {
                XCTFail("Expected merchantError but got \(primerError)")
            }
        }
    }

    func test_invokeBeforePaymentCreate_shouldPassCorrectPaymentMethodType() async throws {
        // Given
        var receivedType: String?
        let scope = createScope()
        scope.onBeforePaymentCreate = { data, decisionHandler in
            receivedType = data.paymentMethodType.type
            decisionHandler(.continuePaymentCreation())
        }

        // When
        try await scope.invokeBeforePaymentCreate(paymentMethodType: "APPLE_PAY")

        // Then
        XCTAssertEqual(receivedType, "APPLE_PAY")
    }

    func test_invokeBeforePaymentCreate_shouldPassCorrectPaymentMethodType_forKlarna() async throws {
        // Given
        var receivedType: String?
        let scope = createScope()
        scope.onBeforePaymentCreate = { data, decisionHandler in
            receivedType = data.paymentMethodType.type
            decisionHandler(.continuePaymentCreation())
        }

        // When
        try await scope.invokeBeforePaymentCreate(paymentMethodType: "KLARNA")

        // Then
        XCTAssertEqual(receivedType, "KLARNA")
    }

    func test_invokeBeforePaymentCreate_withAbort_shouldNotStoreIdempotencyKey() async {
        // Given
        let scope = createScope()
        scope.onBeforePaymentCreate = { _, decisionHandler in
            decisionHandler(.abortPaymentCreation(withErrorMessage: "cancelled"))
        }

        // When
        do {
            try await scope.invokeBeforePaymentCreate(paymentMethodType: "PAYMENT_CARD")
        } catch {
            // Expected error
        }

        // Then
        XCTAssertNil(PrimerInternal.shared.currentIdempotencyKey)
    }

    func test_invokeBeforePaymentCreate_calledTwice_shouldOverwriteKey() async throws {
        // Given
        let scope = createScope()
        scope.onBeforePaymentCreate = { _, decisionHandler in
            decisionHandler(.continuePaymentCreation(withIdempotencyKey: "first-key"))
        }
        try await scope.invokeBeforePaymentCreate(paymentMethodType: "PAYMENT_CARD")
        XCTAssertEqual(PrimerInternal.shared.currentIdempotencyKey, "first-key")

        // When — change callback and invoke again
        scope.onBeforePaymentCreate = { _, decisionHandler in
            decisionHandler(.continuePaymentCreation(withIdempotencyKey: "second-key"))
        }
        try await scope.invokeBeforePaymentCreate(paymentMethodType: "PAYMENT_CARD")

        // Then
        XCTAssertEqual(PrimerInternal.shared.currentIdempotencyKey, "second-key")
    }

    func test_invokeBeforePaymentCreate_continueWithKey_thenContinueWithoutKey_shouldClearKey() async throws {
        // Given
        let scope = createScope()
        scope.onBeforePaymentCreate = { _, decisionHandler in
            decisionHandler(.continuePaymentCreation(withIdempotencyKey: "some-key"))
        }
        try await scope.invokeBeforePaymentCreate(paymentMethodType: "PAYMENT_CARD")
        XCTAssertEqual(PrimerInternal.shared.currentIdempotencyKey, "some-key")

        // When — change to no key
        scope.onBeforePaymentCreate = { _, decisionHandler in
            decisionHandler(.continuePaymentCreation())
        }
        try await scope.invokeBeforePaymentCreate(paymentMethodType: "PAYMENT_CARD")

        // Then
        XCTAssertNil(PrimerInternal.shared.currentIdempotencyKey)
    }

    // MARK: - Cancellation

    func test_invokeBeforePaymentCreate_cancelledWhileTheMerchantDecides_throwsCancellationError() async throws {
        // Given
        let scope = createScope()
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        scope.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
        let gate = Task { try await scope.invokeBeforePaymentCreate(paymentMethodType: "PAYMENT_CARD") }
        try await waitUntil { decide != nil }

        // When
        gate.cancel()

        // Then
        let outcome = try await outcome(of: gate)
        XCTAssertThrowsError(try outcome?.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertFalse(scope.isAwaitingPaymentDecision)
        decide?(.abortPaymentCreation())
    }

    func test_invokeBeforePaymentCreate_decisionAfterCancel_isIgnored() async throws {
        // Given
        let scope = createScope()
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        scope.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
        let gate = Task { try await scope.invokeBeforePaymentCreate(paymentMethodType: "PAYMENT_CARD") }
        try await waitUntil { decide != nil }
        gate.cancel()
        _ = try await outcome(of: gate)

        // When
        decide?(.continuePaymentCreation(withIdempotencyKey: "late-key"))

        // Then
        let outcome = try await outcome(of: gate)
        XCTAssertThrowsError(try outcome?.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertNil(PrimerInternal.shared.currentIdempotencyKey)
    }

    func test_invokeBeforePaymentCreate_alreadyCancelled_doesNotAskTheMerchant() async throws {
        // Given
        let scope = createScope()
        var askCount = 0
        scope.onBeforePaymentCreate = { _, decisionHandler in
            askCount += 1
            decisionHandler(.continuePaymentCreation())
        }

        // When
        let gate = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await scope.invokeBeforePaymentCreate(paymentMethodType: "PAYMENT_CARD")
        }

        // Then
        let outcome = try await outcome(of: gate)
        XCTAssertThrowsError(try outcome?.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(askCount, 0)
    }

    func test_invokeBeforePaymentCreate_leftDuringTheAnalyticsWithoutAHandler_takesNoIdempotencyKey() async throws {
        // Given
        let selection = NetworkSelectionGate()
        let scope = try await ContainerTestHelpers.createReadyCheckoutScope(
            analyticsInteractor: HeldSelectionAnalyticsInteractor(selection: selection)
        )
        scope.idempotencyKeyProvider = {
            XCTFail("A run the shopper left asked for an idempotency key")
            return "left-key"
        }
        let gate = Task { try await scope.invokeBeforePaymentCreate(paymentMethodType: "PAYMENT_CARD") }
        try await waitForHeldSelections(1, on: selection)

        // When
        gate.cancel()
        selection.release()

        // Then
        let outcome = try await outcome(of: gate)
        XCTAssertThrowsError(try outcome?.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertNil(PrimerInternal.shared.currentIdempotencyKey)
    }

    func test_invokeBeforePaymentCreate_merchantDropsTheHandler_throwsCancellationError() async throws {
        // Given
        let scope = createScope()
        scope.onBeforePaymentCreate = { _, _ in }

        // When
        let gate = Task { try await scope.invokeBeforePaymentCreate(paymentMethodType: "PAYMENT_CARD") }

        // Then
        let outcome = try await outcome(of: gate)
        XCTAssertThrowsError(try outcome?.get()) { XCTAssertTrue($0 is CancellationError) }
    }

    // MARK: - Another payment in progress

    func test_invokeBeforePaymentCreate_whileAPaymentProcesses_throwsCancellationError() async throws {
        // Given
        let scope = try await ContainerTestHelpers.createSettledCheckoutScope()
        scope.updateNavigationState(.processing)

        // When
        let gate = Task { try await scope.invokeBeforePaymentCreate(paymentMethodType: "PAYPAL") }

        // Then
        let outcome = try await outcome(of: gate)
        XCTAssertThrowsError(try outcome?.get()) { XCTAssertTrue($0 is CancellationError) }
    }

    func test_invokeBeforePaymentCreate_paymentStartsWhileTheMerchantDecides_throwsCancellationError() async throws {
        // Given
        let scope = try await ContainerTestHelpers.createSettledCheckoutScope()
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        scope.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
        let gate = Task { try await scope.invokeBeforePaymentCreate(paymentMethodType: "PAYPAL") }
        try await waitUntil { decide != nil }

        // When
        scope.isCompletingPayment = true
        decide?(.continuePaymentCreation(withIdempotencyKey: "late-key"))

        // Then
        let outcome = try await outcome(of: gate)
        XCTAssertThrowsError(try outcome?.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertNil(PrimerInternal.shared.currentIdempotencyKey)
    }

    // ACH marks its own payment as completing on the mandate tap, before it asks.
    func test_invokeBeforePaymentCreate_forAchMarkedAsCompleting_continues() async throws {
        // Given
        let scope = try await ContainerTestHelpers.createSettledCheckoutScope()
        scope.isCompletingPayment = true

        // When / Then — should not throw
        try await scope.invokeBeforePaymentCreate(paymentMethodType: PrimerPaymentMethodType.stripeAch.rawValue)
    }

    // MARK: - Another checkout replaced this one's setup

    func test_invokeBeforePaymentCreate_checkoutReplacedWhileTheMerchantDecides_failsWithInvalidClientToken() async throws {
        // Given
        var isReplaced = false
        let scope = DefaultCheckoutScope(
            clientToken: "mock_token",
            settings: PrimerSettings(),
            navigator: CheckoutNavigator(),
            isReplaced: { isReplaced }
        )
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        scope.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
        let gate = Task { try await scope.invokeBeforePaymentCreate(paymentMethodType: "PAYMENT_CARD") }
        try await waitUntil { decide != nil }

        // When
        isReplaced = true
        decide?(.continuePaymentCreation(withIdempotencyKey: "late-key"))

        // Then
        let outcome = try await outcome(of: gate)
        XCTAssertThrowsError(try outcome?.get()) {
            guard case .invalidClientToken = $0 as? PrimerError else { return XCTFail("Got \($0)") }
        }
        XCTAssertNil(PrimerInternal.shared.currentIdempotencyKey)
    }

    // MARK: - Helper

    private func createScope(navigator: CheckoutNavigator? = nil) -> DefaultCheckoutScope {
        DefaultCheckoutScope(
            clientToken: "mock_token",
            settings: PrimerSettings(),
            navigator: navigator ?? CheckoutNavigator()
        )
    }

    /// How the gate ended, or `nil` while it still waits a second later.
    private func outcome(of gate: Task<Void, Error>) async throws -> Result<Void, Error>? {
        var outcome: Result<Void, Error>?
        Task { outcome = await gate.result }
        try await waitUntil { outcome != nil }
        return outcome
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(1)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}

/// Holds the event the gate waits for before it asks the merchant.
@available(iOS 15.0, *)
private actor HeldSelectionAnalyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol {
    private let selection: NetworkSelectionGate

    init(selection: NetworkSelectionGate) { self.selection = selection }

    func trackEvent(_ eventType: AnalyticsEventType, metadata: AnalyticsEventMetadata?) async {
        guard eventType == .paymentMethodSelection else { return }
        await selection.wait()
    }

    func recordThreeDSOutcome(_ outcome: AnalyticsFunnelState.ThreeDSOutcome) async {}
}
