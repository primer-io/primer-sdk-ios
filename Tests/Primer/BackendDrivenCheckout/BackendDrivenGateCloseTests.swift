//
//  BackendDrivenGateCloseTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable @_spi(PrimerInternal) import PrimerBDCCore
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// A backend-driven method asks the merchant from its own screen. A swipe that starts there drops the decision,
/// but only a finished swipe ends the checkout; a swipe the shopper drags back asks the merchant again.
@available(iOS 16.0, *)
@MainActor
final class BackendDrivenGateCloseTests: XCTestCase {
    private let config = PrimerPaymentMethod(
        id: "mock_bdc_id", implementationType: .nativeSdk,
        type: "MOCK_BDC", name: "Mock BDC",
        processorConfigId: "pid", surcharge: nil, options: nil, displayMetadata: nil
    )
    private let gate = BDCGate()
    private var checkoutScope: DefaultCheckoutScope!
    private var window: UIWindow?

    override func setUp() async throws {
        try await super.setUp()
        SDKSessionHelper.setUp(withPaymentMethods: [config])
        checkoutScope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator())
        )
        let checkoutScope = checkoutScope!
        try await withTimeout(3.0) {
            while checkoutScope.navigationState == .loading { await Task.yield() }
        }
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        checkoutScope = nil
        SDKSessionHelper.tearDown()
        try await super.tearDown()
    }

    func test_aSwipeThatStartsWhileTheMerchantDecides_keepsTheLoneMethodOpen() async throws {
        let sut = try await waitForTheMerchant()

        checkoutScope.checkoutWillClose()
        try await waitUntil { sut.internalState == .idle }

        if case .dismissed = checkoutScope.currentState { XCTFail("The checkout ended while the sheet was still open") }
        XCTAssertEqual(checkoutScope.navigationState, .paymentMethod(config.type))
        sut.start()
        try await waitUntil { self.gate.askCount == 2 }
        XCTAssertEqual(gate.askCount, 2, "The next start did not ask the merchant again")
    }

    func test_aSwipeDraggedBackWhileTheMerchantDecides_asksAgainAtOnce() async throws {
        _ = try await waitForTheMerchant()

        checkoutScope.checkoutWillClose()
        checkoutScope.checkoutDidStay()
        try await waitUntil { self.gate.askCount == 2 }

        XCTAssertEqual(gate.askCount, 2, "The method stayed on a spinner with no way to pay")
        XCTAssertEqual(checkoutScope.navigationState, .paymentMethod(config.type))
        if case .dismissed = checkoutScope.currentState { XCTFail("The checkout ended after a dragged-back swipe") }
    }

    // The method's screen has no pay button, so with other methods it asks again too instead of showing a spinner.
    func test_aSwipeDraggedBackWithOtherMethods_staysOnTheMethodAndAsksAgain() async throws {
        _ = try await waitForTheMerchant(presentationContext: .fromPaymentSelection)
        let stack = checkoutScope.checkoutNavigator.checkoutCoordinator.navigationStack

        checkoutScope.checkoutWillClose()
        checkoutScope.checkoutDidStay()
        try await waitUntil { self.gate.askCount == 2 }

        XCTAssertEqual(gate.askCount, 2)
        XCTAssertEqual(checkoutScope.navigationState, .paymentMethod(config.type))
        XCTAssertEqual(checkoutScope.checkoutNavigator.checkoutCoordinator.navigationStack, stack)
    }

    func test_aSwipeDraggedBackDuringASavedMethodsDecision_paysWithTheSavedMethodAfterTheNewAnswer() async throws {
        let provider = MockBDCInstructionProvider([.end(outcome: .complete, payment: nil)])
        _ = try await waitForTheMerchant(paymentInstrumentTokenId: "tok_1", provider: provider)

        checkoutScope.checkoutWillClose()
        checkoutScope.checkoutDidStay()
        try await waitUntil { self.gate.askCount == 2 }
        gate.decide?(.continuePaymentCreation())
        try await waitUntil { provider.fetchCount == 1 }

        XCTAssertEqual(provider.paidWithTokenIds, ["tok_once"], "The restarted run did not pay with the saved method")
    }

    // A close that ended without a stay leaves nothing behind, so a later drag-back with no decision pending starts nothing.
    func test_aSwipeDraggedBackWithNoDecisionPending_startsNothing() async throws {
        let sut = try await waitForTheMerchant(presentationContext: .fromPaymentSelection)
        checkoutScope.checkoutWillClose()
        // The inline sheet finished closing, which returns to the merchant's list.
        checkoutScope.cancelActivePaymentMethod(returnToSelection: true)
        try await waitUntil { sut.internalState == .idle && sut.activeRun == nil }
        checkoutScope.updateNavigationState(.paymentMethod(config.type))

        checkoutScope.checkoutWillClose()
        checkoutScope.checkoutDidStay()
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(gate.askCount, 1)
        XCTAssertFalse(checkoutScope.isLaunchingPaymentMethod)
    }

    func test_aModalSwipeDraggedBackWhileTheMerchantDecides_reportsNothingAndAFinishedOneEndsTheCheckoutOnce() async throws {
        var dismissedCount = 0
        show { if case .dismissed = $0 { dismissedCount += 1 } }
        _ = try await waitForTheMerchant()

        checkoutScope.checkoutWillClose()
        checkoutScope.checkoutDidStay()
        try await waitUntil { self.gate.askCount == 2 }
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(dismissedCount, 0, "A swipe the shopper dragged back ended the checkout")
        XCTAssertEqual(gate.askCount, 2)

        checkoutScope.checkoutWillClose()
        window?.isHidden = true
        window?.rootViewController = nil
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(dismissedCount, 1)
    }

    // MARK: - Helpers

    private func waitForTheMerchant(
        presentationContext: PresentationContext = .direct,
        paymentInstrumentTokenId: String? = nil,
        provider: MockBDCInstructionProvider = MockBDCInstructionProvider([.end(outcome: .complete, payment: nil)])
    ) async throws -> DefaultBackendDrivenScope {
        let sut = DefaultBackendDrivenScope(
            paymentMethodType: config.type,
            checkoutScope: checkoutScope,
            presentationContext: presentationContext,
            makeFlow: { config in
                BackendDrivenCheckoutFlow(
                    config: config,
                    makeOrchestrator: { _ in BackendDrivenCheckoutOrchestrator(stepOrchestrator: MockBDCStepOrchestrator()) },
                    makeInstructionProvider: { _ in provider },
                    tokenizationService: MockTokenizationService.exchanging(["tok_1": "tok_once"])
                )
            }
        )
        let method = InternalPaymentMethod(id: "mock_bdc_id", type: config.type, name: "Mock BDC")
        let card = InternalPaymentMethod(id: "card", type: PrimerPaymentMethodType.paymentCard.rawValue, name: "Card")
        checkoutScope.availablePaymentMethods = presentationContext == .direct ? [method] : [method, card]
        checkoutScope.paymentMethodScopeCache[config.type] = sut
        checkoutScope.onBeforePaymentCreate = gate.handler
        checkoutScope.updateNavigationState(.paymentMethod(config.type))
        sut.start(paymentInstrumentTokenId: paymentInstrumentTokenId)
        try await waitUntil { self.gate.askCount == 1 }
        return sut
    }

    private func show(onCompletion: @escaping (PrimerCheckoutState) -> Void) {
        let checkout = InternalCheckout(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(),
            theme: PrimerCheckoutTheme(),
            navigator: checkoutScope.checkoutNavigator,
            presentationContext: .direct,
            integrationType: .swiftUI,
            handlers: CheckoutHandlers(onBeforePaymentCreate: nil, onShippingAddressChange: nil, onShippingOptionChange: nil),
            onCompletion: onCompletion,
            checkoutScope: checkoutScope
        )
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UIHostingController(rootView: checkout)
        window.isHidden = false
        self.window = window
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(2)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

/// Counts the merchant's gate calls and keeps the latest decision handler unanswered, since a released one ends the wait.
private final class BDCGate: @unchecked Sendable {
    private(set) var askCount = 0
    private(set) var decide: ((PrimerPaymentCreationDecision) -> Void)?

    var handler: BeforePaymentCreateHandler {
        { [self] _, decisionHandler in
            askCount += 1
            decide = decisionHandler
        }
    }
}
