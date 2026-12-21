//
//  DefaultKlarnaScopeDroppedDecisionTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// A lone Klarna category asks the merchant as it opens and has no Continue button,
/// so a dropped decision must not leave a spinner behind.
@available(iOS 15.0, *)
final class DefaultKlarnaScopeDroppedDecisionTests: XCTestCase {

    private let klarna = PrimerPaymentMethodType.klarna.rawValue
    private var mockInteractor: MockProcessKlarnaPaymentInteractor!
    private var checkoutScope: DefaultCheckoutScope?
    private var askCount = 0
    // The merchant's handler, kept so the scope's wait is not ended by dropping it unanswered.
    private var pendingAnswer: ((PrimerPaymentCreationDecision) -> Void)?

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        mockInteractor = MockProcessKlarnaPaymentInteractor()
        mockInteractor.paymentViewToReturn = UIView()
        askCount = 0
        pendingAnswer = nil
    }

    override func tearDown() async throws {
        mockInteractor.release()
        mockInteractor = nil
        checkoutScope = nil
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    @MainActor
    func test_back_whileTheMerchantDecidesOnTheOnlyCategory_leavesNoSpinnerAndAsksAgainOnReturn() async throws {
        mockInteractor.sessionResultToReturn = KlarnaTestData.singleCategorySessionResult
        let (scope, checkout) = try await makeScopeAskingTheMerchant()
        scope.start()
        _ = try await awaitValue(checkout.isAwaitingPaymentDecisionStream, equalTo: true)

        scope.onBack()
        _ = try await awaitValue(checkout.isAwaitingPaymentDecisionStream, equalTo: false)
        // why: asserting that nothing starts, so give the dropped decision time to reach the scope
        try await Task.sleep(nanoseconds: 100_000_000)
        let state = try await awaitFirst(scope.state)
        XCTAssertNotEqual(state.step, .loading, "Back left a spinner with no Continue button")

        // Picking Klarna again, as the checkout opens a method
        scope.start()
        checkout.updateNavigationState(.paymentMethod(klarna))
        await waitUntil { self.askCount == 2 }
        XCTAssertEqual(askCount, 2, "Picking Klarna again did not ask the merchant")
    }

    @MainActor
    func test_swipeDraggedBack_whileTheMerchantDecidesOnTheOnlyCategory_asksAgainAtOnce() async throws {
        mockInteractor.sessionResultToReturn = KlarnaTestData.singleCategorySessionResult
        let (scope, checkout) = try await makeScopeAskingTheMerchant()
        scope.start()
        _ = try await awaitValue(checkout.isAwaitingPaymentDecisionStream, equalTo: true)

        checkout.checkoutWillClose()
        checkout.checkoutDidStay()

        await waitUntil { self.askCount == 2 }
        XCTAssertEqual(askCount, 2, "Klarna stayed on a spinner with no way to pay")
        XCTAssertEqual(checkout.navigationState, .paymentMethod(klarna))
    }

    // With several categories the screen has a Continue button, so a dropped decision returns to it.
    @MainActor
    func test_swipeDraggedBack_whileTheMerchantDecidesOnAPayTap_returnsToTheContinueButton() async throws {
        mockInteractor.sessionResultToReturn = KlarnaTestData.defaultSessionResult
        let (scope, checkout) = try await makeScopeAskingTheMerchant()
        scope.start()
        _ = try await awaitValue(scope.state) { $0.step == .categorySelection }
        scope.selectPaymentCategory(KlarnaTestData.Constants.categoryPayNow)
        _ = try await awaitValue(scope.state) { $0.step == .viewReady }
        mockInteractor.paymentViewHeightContinuation.yield(KlarnaTestData.Constants.paymentViewHeight)
        _ = try await awaitValue(scope.state) { $0.isSelectedOptionReady }
        scope.authorizePayment()
        _ = try await awaitValue(checkout.isAwaitingPaymentDecisionStream, equalTo: true)

        checkout.checkoutWillClose()
        checkout.checkoutDidStay()
        let state = try await awaitValue(scope.state) { $0.step == .viewReady }
        // why: asserting that nothing starts again, so give a wrong restart time to reach the interactor
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertTrue(state.isSelectedOptionReady)
        XCTAssertEqual(askCount, 1)
        XCTAssertEqual(mockInteractor.createSessionCallCount, 1)
    }

    /// A scope on a live checkout that shows the Klarna screen and counts the merchant's questions without answering.
    @MainActor
    private func makeScopeAskingTheMerchant() async throws -> (DefaultKlarnaScope, DefaultCheckoutScope) {
        let checkout = try await ContainerTestHelpers.createSettledCheckoutScope()
        checkoutScope = checkout
        checkout.onBeforePaymentCreate = { [weak self] _, answer in
            self?.askCount += 1
            self?.pendingAnswer = answer
        }
        checkout.updateNavigationState(.paymentMethodSelection)
        checkout.updateNavigationState(.paymentMethod(klarna))
        let scope = DefaultKlarnaScope(
            checkoutScope: checkout,
            processKlarnaInteractor: mockInteractor,
            waitForPaymentViewHeight: mockInteractor.waitForPaymentViewHeight
        )
        checkout.paymentMethodScopeCache[klarna] = scope
        return (scope, checkout)
    }

    @MainActor
    private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async {
        try? await withTimeout(2.0) {
            while !condition() { try await Task.sleep(nanoseconds: 10_000_000) }
        }
    }
}
