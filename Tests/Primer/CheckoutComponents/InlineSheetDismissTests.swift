//
//  InlineSheetDismissTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK
import XCTest

/// The inline sheet's `onDismiss` runs after the sheet has animated away. A sheet that closed itself on an outcome
/// must not drop a payment the merchant started from `onCompletion` meanwhile, while a swipe still drops a decision
/// the sheet showed.
@available(iOS 15.0, *)
@MainActor
final class InlineSheetDismissTests: XCTestCase {

    private let card = PrimerPaymentMethodType.paymentCard.rawValue
    private let ideal = InternalPaymentMethod(id: "ideal", type: PrimerPaymentMethodType.adyenIDeal.rawValue, name: "iDEAL")
    private let webRedirect = MockProcessWebRedirectPaymentInteractor()
    private let gate = HeldGate()

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
    }

    override func tearDown() async throws {
        webRedirect.release()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_lateDismissOfAFailureWithoutTheErrorScreen_keepsThePaymentTheMerchantStartedMeanwhile() async throws {
        let scope = try await makeScope(isErrorScreenEnabled: false)
        scope.updateNavigationState(.failure(PrimerError.unknown()))
        let payment = try await startCardGate(on: scope)

        InlineFlowHost(scope: scope).handleSheetDismiss()
        gate.decide?(.continuePaymentCreation())
        let outcome = await payment.result

        XCTAssertNoThrow(try outcome.get())
        guard case .failure = scope.navigationState else { return XCTFail("Moved to \(scope.navigationState)") }
    }

    func test_lateDismissOfTheSuccessScreen_keepsAMethodTheMerchantPickedMeanwhile() async throws {
        let scope = try await makeScope(isErrorScreenEnabled: true)
        scope.paymentMethodScopeCache[ideal.type] = DefaultWebRedirectScope(
            paymentMethodType: ideal.type, checkoutScope: scope, processWebRedirectInteractor: webRedirect
        )
        scope.updateNavigationState(.success(PaymentResult(paymentId: "pay-1", status: .success)))
        scope.handlePaymentMethodSelection(ideal)
        _ = try await awaitValue(scope.isAwaitingPaymentDecisionStream, equalTo: true)

        InlineFlowHost(scope: scope).handleSheetDismiss()
        gate.decide?(.continuePaymentCreation())
        try await waitUntil { self.webRedirect.executeCallCount == 1 }

        XCTAssertEqual(webRedirect.executeCallCount, 1)
    }

    // The answer can come while the failure sheet still animates away, and then the new payment owns the screen.
    func test_lateDismissOfAFailureWithoutTheErrorScreen_keepsAPaymentTheMerchantApprovedDuringTheClose() async throws {
        let scope = try await makeScope(isErrorScreenEnabled: false)
        webRedirect.shouldHold = true
        scope.paymentMethodScopeCache[ideal.type] = DefaultWebRedirectScope(
            paymentMethodType: ideal.type, checkoutScope: scope, processWebRedirectInteractor: webRedirect
        )
        scope.updateNavigationState(.failure(PrimerError.unknown()))
        scope.handlePaymentMethodSelection(ideal)
        try await waitUntil { self.gate.decide != nil }
        let host = InlineFlowHost(scope: scope)

        host.handleSheetWillClose()
        gate.decide?(.continuePaymentCreation())
        try await waitUntil { self.webRedirect.executeCallCount == 1 }
        host.handleSheetDismiss()

        XCTAssertEqual(webRedirect.executeCallCount, 1)
        XCTAssertEqual(scope.navigationState, .processing)
    }

    func test_swipeOfAMethodScreenAfterAnOutcomeSheetClosed_returnsToTheList() async throws {
        let scope = try await makeScope(isErrorScreenEnabled: false)
        let host = InlineFlowHost(scope: scope)
        scope.updateNavigationState(.failure(PrimerError.unknown()))
        host.handleSheetWillClose()
        scope.updateNavigationState(.paymentMethod(card))
        host.handleSheetDismiss()
        XCTAssertEqual(scope.navigationState, .paymentMethod(card))

        host.handleSheetWillClose()
        host.handleSheetDismiss()

        XCTAssertEqual(scope.navigationState, .paymentMethodSelection)
    }

    // The SDK error screen stays up, so a decision waiting there is the shopper's Retry, and the swipe leaves it.
    func test_swipeOfTheErrorScreenWhileItsRetryWaits_dropsTheDecision() async throws {
        let scope = try await makeScope(isErrorScreenEnabled: true)
        scope.updateNavigationState(.failure(PrimerError.unknown()))
        let payment = try await startCardGate(on: scope)

        InlineFlowHost(scope: scope).handleSheetDismiss()
        let outcome = await payment.result

        XCTAssertThrowsError(try outcome.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(scope.navigationState, .paymentMethodSelection)
    }

    func test_swipeOfAMethodScreenWhileTheMerchantDecides_dropsTheDecision() async throws {
        let scope = try await makeScope(isErrorScreenEnabled: false)
        scope.updateNavigationState(.paymentMethod(card))
        let payment = try await startCardGate(on: scope)

        InlineFlowHost(scope: scope).handleSheetDismiss()
        let outcome = await payment.result

        XCTAssertThrowsError(try outcome.get()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(scope.navigationState, .paymentMethodSelection)
    }

    // `onDismiss` runs only after the close animation, so the decision has to drop when the swipe starts.
    func test_swipeThatStartsWhileTheMerchantDecides_startsNoPaymentOnAnAnswerDuringIt() async throws {
        let scope = try await makeScope(isErrorScreenEnabled: false)
        scope.updateNavigationState(.paymentMethod(card))
        let payment = try await startCardGate(on: scope)

        InlineFlowHost(scope: scope).handleSheetWillClose()
        gate.decide?(.continuePaymentCreation())
        let outcome = await payment.result

        XCTAssertThrowsError(try outcome.get(), "An answer during the close animation started the payment") {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    // The SDK closes an outcome sheet itself, while the merchant may already pay again from `onCompletion`.
    func test_closeOfTheSuccessSheet_keepsAMethodTheMerchantPickedMeanwhile() async throws {
        let scope = try await makeScope(isErrorScreenEnabled: true)
        scope.paymentMethodScopeCache[ideal.type] = DefaultWebRedirectScope(
            paymentMethodType: ideal.type, checkoutScope: scope, processWebRedirectInteractor: webRedirect
        )
        scope.updateNavigationState(.success(PaymentResult(paymentId: "pay-1", status: .success)))
        scope.handlePaymentMethodSelection(ideal)
        _ = try await awaitValue(scope.isAwaitingPaymentDecisionStream, equalTo: true)

        InlineFlowHost(scope: scope).handleSheetWillClose()
        gate.decide?(.continuePaymentCreation())
        try await waitUntil { self.webRedirect.executeCallCount == 1 }

        XCTAssertEqual(webRedirect.executeCallCount, 1)
    }

    // Without the status sheet the outcome itself returns to the list, which must not drop the merchant's next payment.
    func test_failureWithoutTheStatusSheet_keepsAMethodTheMerchantPickedMeanwhile() async throws {
        let scope = try await makeScope(isErrorScreenEnabled: true)
        scope.paymentMethodScopeCache[ideal.type] = DefaultWebRedirectScope(
            paymentMethodType: ideal.type, checkoutScope: scope, processWebRedirectInteractor: webRedirect
        )
        scope.updateNavigationState(.failure(PrimerError.unknown()))
        scope.handlePaymentMethodSelection(ideal)

        InlineFlowHost(scope: scope, showsPaymentStatusSheet: false).handle(scope.navigationState)
        try await waitUntil { self.gate.decide != nil }
        gate.decide?(.continuePaymentCreation())
        try await waitUntil { self.webRedirect.executeCallCount == 1 }

        XCTAssertEqual(webRedirect.executeCallCount, 1)
    }

    func test_failureWithoutTheStatusSheet_keepsThePaymentTheMerchantStartedMeanwhile() async throws {
        let scope = try await makeScope(isErrorScreenEnabled: true)
        scope.updateNavigationState(.failure(PrimerError.unknown()))
        let payment = try await startCardGate(on: scope)

        InlineFlowHost(scope: scope, showsPaymentStatusSheet: false).handle(scope.navigationState)
        gate.decide?(.continuePaymentCreation())
        let outcome = await payment.result

        XCTAssertNoThrow(try outcome.get())
    }

    // MARK: - Helpers

    /// Without a container the scope's own setup ends in `.failure`; waiting keeps it from overwriting the state a test sets.
    private func makeScope(isErrorScreenEnabled: Bool) async throws -> DefaultCheckoutScope {
        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false, isErrorScreenEnabled: isErrorScreenEnabled)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator()),
            isInlineFlow: true
        )
        try await waitUntil { if case .failure = scope.navigationState { true } else { false } }
        scope.onBeforePaymentCreate = gate.handler
        return scope
    }

    /// The gate a card payment waits at, as `PrimerCardFormSession.submit()` starts it.
    private func startCardGate(on scope: DefaultCheckoutScope) async throws -> Task<Void, Error> {
        let payment = Task { try await scope.invokeBeforePaymentCreate(paymentMethodType: card) }
        _ = try await awaitValue(scope.isAwaitingPaymentDecisionStream, equalTo: true)
        return payment
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

/// Keeps the merchant's decision handler, so the test answers when it chooses.
private final class HeldGate: @unchecked Sendable {
    private(set) var decide: ((PrimerPaymentCreationDecision) -> Void)?

    var handler: BeforePaymentCreateHandler {
        { [self] _, decisionHandler in decide = decisionHandler }
    }
}
