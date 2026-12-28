//
//  CheckoutCloseDuringDecisionTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// A swipe on the modal or presenter sheet while the merchant decides drops the decision when the swipe starts, so an
/// answer during the close animation starts nothing. A finished close still reports the dropped decision; a swipe the
/// shopper drags back reports nothing, and the next pay tap asks the merchant again.
@available(iOS 15.0, *)
@MainActor
final class CheckoutCloseDuringDecisionTests: XCTestCase {

    private let ideal = PrimerPaymentMethodType.adyenIDeal.rawValue
    private let webRedirect = MockProcessWebRedirectPaymentInteractor()
    private let gate = LateGate()

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
    }

    override func tearDown() async throws {
        webRedirect.release()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    // The answer resumed the wait, but the close ran before the answer's task did.
    func test_aCloseRightAfterTheAnswer_startsNoPayment() async throws {
        let (scope, _) = try await waitForTheMerchantOnAMethodScreen()

        gate.decide?(.continuePaymentCreation())
        XCTAssertTrue(scope.cancelPendingLaunch())
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(webRedirect.executeCallCount, 0, "The payment started after the checkout closed")
        XCTAssertNotEqual(scope.navigationState, .processing)
    }

    func test_aCloseThatStartsWhileTheMerchantDecides_startsNoPaymentOnAnAnswerDuringIt() async throws {
        let (scope, _) = try await waitForTheMerchantOnAMethodScreen()

        scope.checkoutWillClose()
        gate.decide?(.continuePaymentCreation())
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(webRedirect.executeCallCount, 0, "An answer during the close animation started the payment")
        XCTAssertNotEqual(scope.navigationState, .processing)
    }

    // The modal reports `.dismissed` from its close hook when it learns there that the merchant was deciding.
    func test_aFinishedClose_stillReportsTheDecisionItDropped() async throws {
        let (scope, _) = try await waitForTheMerchantOnAMethodScreen()

        scope.checkoutWillClose()
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertFalse(scope.isAwaitingPaymentDecision, "The decision was not dropped when the close started")
        XCTAssertTrue(scope.cancelPendingLaunch())
    }

    func test_aCloseTheShopperDragsBack_reportsNothingAndTheNextPayAsksAgain() async throws {
        let (scope, method) = try await waitForTheMerchantOnAMethodScreen()

        scope.checkoutWillClose()
        scope.checkoutDidStay()
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertFalse(scope.isAwaitingPaymentDecision, "The decision was not dropped when the close started")
        XCTAssertFalse(scope.cancelPendingLaunch(), "A close the shopper dragged back would report .dismissed")
        method.submit()
        try await waitUntil { self.gate.askCount == 2 }
        XCTAssertEqual(gate.askCount, 2)
    }

    // A pick waiting for the merchant is dropped too, so the list takes taps again after a dragged-back swipe.
    func test_aCloseThatStartsWhileAPickWaits_opensNothingAndFreesTheList() async throws {
        let scope = try await makeScope()
        scope.paymentMethodScopeCache[ideal] = DefaultWebRedirectScope(
            paymentMethodType: ideal, checkoutScope: scope, processWebRedirectInteractor: webRedirect
        )
        scope.updateNavigationState(.paymentMethodSelection)
        scope.handlePaymentMethodSelection(InternalPaymentMethod(id: "ideal", type: ideal, name: "iDEAL"))
        try await waitUntil { self.gate.decide != nil }

        scope.checkoutWillClose()
        scope.checkoutDidStay()
        gate.decide?(.continuePaymentCreation())
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertFalse(scope.isLaunchingPaymentMethod)
        XCTAssertEqual(scope.navigationState, .paymentMethodSelection)
        XCTAssertEqual(webRedirect.executeCallCount, 0)
    }

    // A lone method's launch splash has no row or pay button, so only a new launch lets the shopper pay.
    func test_aCloseTheShopperDragsBackOnALoneMethodsLaunch_asksTheMerchantAgain() async throws {
        let scope = try await makeScope()
        let method = InternalPaymentMethod(id: "ideal", type: ideal, name: "iDEAL")
        scope.availablePaymentMethods = [method]
        scope.paymentMethodScopeCache[ideal] = DefaultWebRedirectScope(
            paymentMethodType: ideal, checkoutScope: scope, processWebRedirectInteractor: webRedirect
        )
        scope.updateNavigationState(.loading)
        scope.handlePaymentMethodSelection(method)
        try await waitUntil { self.gate.decide != nil }

        scope.checkoutWillClose()
        scope.checkoutDidStay()
        try await waitUntil { self.gate.askCount == 2 }

        XCTAssertEqual(gate.askCount, 2, "The splash stayed with no way to pay")
        webRedirect.shouldHold = true
        gate.decide?(.continuePaymentCreation())
        try await waitUntil { self.webRedirect.executeCallCount == 1 }
        XCTAssertEqual(webRedirect.executeCallCount, 1)
    }

    // MARK: - Helpers

    /// Without a container the scope's own setup ends in `.failure`; waiting keeps it from overwriting the state a test sets.
    private func makeScope() async throws -> DefaultCheckoutScope {
        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator())
        )
        try await waitUntil { if case .failure = scope.navigationState { true } else { false } }
        scope.onBeforePaymentCreate = gate.handler
        return scope
    }

    private func waitForTheMerchantOnAMethodScreen() async throws -> (DefaultCheckoutScope, DefaultWebRedirectScope) {
        let scope = try await makeScope()
        let method = DefaultWebRedirectScope(paymentMethodType: ideal, checkoutScope: scope, processWebRedirectInteractor: webRedirect)
        scope.paymentMethodScopeCache[ideal] = method
        scope.updateNavigationState(.paymentMethod(ideal))
        method.submit()
        try await waitUntil { self.gate.decide != nil }
        return (scope, method)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

/// Counts the merchant's gate calls and keeps the latest decision handler, so the test answers late.
private final class LateGate: @unchecked Sendable {
    private(set) var askCount = 0
    private(set) var decide: ((PrimerPaymentCreationDecision) -> Void)?

    var handler: BeforePaymentCreateHandler {
        { [self] _, decisionHandler in
            askCount += 1
            decide = decisionHandler
        }
    }
}
