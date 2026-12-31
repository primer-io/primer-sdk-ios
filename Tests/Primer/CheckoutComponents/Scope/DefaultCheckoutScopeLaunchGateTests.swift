//
//  DefaultCheckoutScopeLaunchGateTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// PayPal, Apple Pay, web redirects, QR codes and a single-option Adyen Klarna pay on selection, so the merchant gate runs before the method opens.
@available(iOS 15.0, *)
@MainActor
final class DefaultCheckoutScopeLaunchGateTests: XCTestCase {

    private let ideal = InternalPaymentMethod(id: "ideal", type: PrimerPaymentMethodType.adyenIDeal.rawValue, name: "iDEAL")
    private let card = InternalPaymentMethod(id: "card", type: PrimerPaymentMethodType.paymentCard.rawValue, name: "Card")
    private let applePay = InternalPaymentMethod(id: "apple-pay", type: PrimerPaymentMethodType.applePay.rawValue, name: "Apple Pay")
    private let webRedirect = MockProcessWebRedirectPaymentInteractor()
    private let gate = MerchantGate()
    private var sut: DefaultCheckoutScope!

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        PrimerInternal.shared.currentIdempotencyKey = nil
        sut = try await ContainerTestHelpers.createSettledCheckoutScope()
        sut.updateNavigationState(.paymentMethodSelection)
        sut.availablePaymentMethods = [ideal, card]
        sut.paymentMethodScopeCache[ideal.type] = DefaultWebRedirectScope(
            paymentMethodType: ideal.type,
            checkoutScope: sut,
            processWebRedirectInteractor: webRedirect
        )
        sut.onBeforePaymentCreate = gate.handler
    }

    override func tearDown() async throws {
        webRedirect.release()
        sut = nil
        PrimerInternal.shared.currentIdempotencyKey = nil
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_selectingAWebRedirect_asksTheMerchantBeforeItOpens() async {
        sut.handlePaymentMethodSelection(ideal)
        await waitUntil { self.gate.decide != nil }

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        XCTAssertEqual(webRedirect.executeCallCount, 0)

        gate.decide?(.continuePaymentCreation())
        await waitUntil { self.webRedirect.executeCallCount == 1 }
        XCTAssertEqual(gate.askCount, 1)
    }

    func test_selectingPayPal_asksTheMerchantBeforeItOpens() async {
        let payPal = InternalPaymentMethod(id: "paypal", type: PrimerPaymentMethodType.payPal.rawValue, name: "PayPal")
        let interactor = PayPalInteractorStub()
        sut.paymentMethodScopeCache[payPal.type] = DefaultPayPalScope(checkoutScope: sut, processPayPalInteractor: interactor)

        sut.handlePaymentMethodSelection(payPal)
        await waitUntil { self.gate.decide != nil }

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        XCTAssertEqual(interactor.executeCallCount, 0)

        gate.decide?(.continuePaymentCreation())
        await waitUntil { interactor.executeCallCount == 1 }
        XCTAssertEqual(gate.askCount, 1)
    }

    // The sheet itself opens from the Apple Pay screen's `.task`, so the test submits as that screen does.
    func test_selectingApplePay_asksTheMerchantOnceBeforeItsScreenOpens() async {
        let clientSessionActions = MockClientSessionActionsModule()
        let scope = makeApplePayScope(clientSessionActions: clientSessionActions)

        sut.handlePaymentMethodSelection(applePay)
        await waitUntil { self.gate.decide != nil }

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)

        gate.decide?(.continuePaymentCreation())
        await waitUntil { self.sut.navigationState == .paymentMethod(self.applePay.type) }
        scope.submit()
        await waitUntil { clientSessionActions.selectPaymentMethodCalls.count == 1 }
        XCTAssertEqual(gate.askCount, 1)
    }

    func test_selectingApplePayThatCannotPay_opensItsScreenWithoutAsking() {
        let presentationManager = MockApplePayPresentationManager()
        presentationManager.isPresentable = false
        sut.paymentMethodScopeCache[applePay.type] = DefaultApplePayScope(checkoutScope: sut, applePayPresentationManager: presentationManager)

        sut.handlePaymentMethodSelection(applePay)

        XCTAssertEqual(sut.navigationState, .paymentMethod(applePay.type))
        XCTAssertEqual(gate.askCount, 0)
    }

    func test_selectingAQRCodeMethod_asksTheMerchantBeforeItOpens() async {
        let payNow = InternalPaymentMethod(id: "paynow", type: PrimerPaymentMethodType.xfersPayNow.rawValue, name: "PayNow")
        let interactor = MockProcessQRCodePaymentInteractor()
        sut.paymentMethodScopeCache[payNow.type] = DefaultQRCodeScope(checkoutScope: sut, interactor: interactor, paymentMethodType: payNow.type)

        sut.handlePaymentMethodSelection(payNow)
        await waitUntil { self.gate.decide != nil }

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        XCTAssertEqual(interactor.startPaymentCallCount, 0)

        gate.decide?(.continuePaymentCreation())
        await waitUntil { interactor.startPaymentCallCount == 1 }
        XCTAssertEqual(gate.askCount, 1)
    }

    func test_selectingAdyenKlarnaWithOneOption_asksTheMerchantBeforeItOpens() async {
        let interactor = MockProcessAdyenKlarnaPaymentInteractor()
        interactor.fetchPaymentOptionsResult = .success([AdyenKlarnaPaymentOption(id: "pay_now", name: "Pay Now")])
        let adyenKlarna = makeAdyenKlarna(interactor: interactor).method

        sut.handlePaymentMethodSelection(adyenKlarna)
        await waitUntil { self.gate.decide != nil }

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        XCTAssertEqual(interactor.executeCallCount, 0)

        gate.decide?(.continuePaymentCreation())
        await waitUntil { interactor.executeCallCount == 1 }
        XCTAssertEqual(gate.askCount, 1)
        XCTAssertEqual(interactor.fetchPaymentOptionsCallCount, 1)
    }

    // The shopper's option pick is the pay tap, so the merchant is asked after it, once.
    func test_selectingAdyenKlarnaWithSeveralOptions_opensItAndAsksOnceAfterThePick() async throws {
        let interactor = MockProcessAdyenKlarnaPaymentInteractor()
        let option = AdyenKlarnaPaymentOption(id: "pay_now", name: "Pay Now")
        interactor.fetchPaymentOptionsResult = .success([AdyenKlarnaPaymentOption(id: "pay_later", name: "Pay Later"), option])
        let (adyenKlarna, scope) = makeAdyenKlarna(interactor: interactor)
        gate.answer = .continuePaymentCreation()

        sut.handlePaymentMethodSelection(adyenKlarna)
        _ = try await awaitValue(scope.state, matching: { $0.status == .optionSelection })

        XCTAssertEqual(sut.navigationState, .paymentMethod(adyenKlarna.type))
        XCTAssertEqual(gate.askCount, 0)

        scope.selectOption(option)
        await waitUntil { interactor.executeCallCount == 1 }
        XCTAssertEqual(gate.askCount, 1)
        XCTAssertEqual(interactor.fetchPaymentOptionsCallCount, 1)
    }

    func test_selectingAWebRedirectWithoutAGate_opensItAtOnce() {
        sut.onBeforePaymentCreate = nil

        sut.handlePaymentMethodSelection(ideal)

        XCTAssertEqual(sut.navigationState, .paymentMethod(ideal.type))
    }

    // The method's own gate call is skipped, so it must not fall back to the provider's key.
    func test_continueAtSelection_paysWithTheMerchantKey() async {
        sut.idempotencyKeyProvider = { "provider-key" }
        gate.answer = .continuePaymentCreation(withIdempotencyKey: "merchant-key")
        webRedirect.shouldHold = true

        sut.handlePaymentMethodSelection(ideal)
        await waitUntil { self.webRedirect.executeCallCount == 1 }

        XCTAssertEqual(PrimerInternal.shared.currentIdempotencyKey, "merchant-key")
        XCTAssertEqual(gate.askCount, 1)
    }

    func test_abortAtSelection_showsTheMerchantMessageWithoutOpeningTheMethod() async {
        gate.answer = .abortPaymentCreation(withErrorMessage: "Terms not accepted")
        var states: [CheckoutNavigationState] = []
        let navigation = Task { for await state in sut.navigationStateStream { states.append(state) } }

        sut.handlePaymentMethodSelection(ideal)
        await waitForErrorScreen()
        navigation.cancel()

        XCTAssertFalse(states.contains { $0 == .paymentMethod(ideal.type) || $0 == .processing })
        guard case let .failure(error, _) = sut.navigationState else { return XCTFail("Expected the error screen") }
        XCTAssertEqual(sut.merchantAbortMessage(for: error), "Terms not accepted")
        XCTAssertEqual(webRedirect.executeCallCount, 0)
        XCTAssertTrue(sut.canRetryPayment)
    }

    func test_retryAfterAnAbortAtSelection_asksAgainAndKeepsTheListUnderTheMethod() async {
        gate.answer = .abortPaymentCreation()
        sut.handlePaymentMethodSelection(ideal)
        await waitForErrorScreen()
        gate.answer = .continuePaymentCreation()
        webRedirect.shouldHold = true

        sut.retryPayment()
        await waitUntil { self.webRedirect.executeCallCount == 1 }

        XCTAssertEqual(gate.askCount, 2)
        XCTAssertEqual(sut.checkoutNavigator.checkoutCoordinator.navigationStack, [.paymentMethodSelection, .processing])
    }

    // A retry re-submits the redirect, which is a new attempt.
    func test_retryAfterTheRedirectFails_asksTheMerchantAgain() async {
        gate.answer = .continuePaymentCreation()
        webRedirect.errorToThrow = TestError.unknown
        sut.handlePaymentMethodSelection(ideal)
        await waitForErrorScreen()
        webRedirect.shouldHold = true

        sut.retryPayment()
        await waitUntil { self.webRedirect.executeCallCount == 2 }

        XCTAssertEqual(gate.askCount, 2)
    }

    // A failed list endpoint is called once per pick, and its failure shows the error screen.
    func test_selectingAdyenKlarnaWhenItsOptionsFail_fetchesOnceAndShowsTheError() async {
        let interactor = MockProcessAdyenKlarnaPaymentInteractor()
        interactor.fetchPaymentOptionsResult = .failure(TestError.unknown)
        let adyenKlarna = makeAdyenKlarna(interactor: interactor).method

        sut.handlePaymentMethodSelection(adyenKlarna)
        await waitForErrorScreen()
        try? await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(interactor.fetchPaymentOptionsCallCount, 1)
        XCTAssertEqual(gate.askCount, 0)
    }

    // The session reports nothing after a success, so a pick then opens no method screen that could only spin.
    func test_pickingAMethodAfterASuccess_opensNothing() async {
        sut.onBeforePaymentCreate = nil
        sut.handlePaymentSuccess(PaymentResult(paymentId: "pay-1", status: .success))
        sut.updateNavigationState(.paymentMethodSelection)

        sut.handlePaymentMethodSelection(ideal)
        try? await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        XCTAssertEqual(webRedirect.executeCallCount, 0)
    }

    // As row picks, Show all waits for the merchant, so the decision on a saved card is kept.
    func test_showAllWhileTheMerchantDecides_keepsTheDecisionAndTheList() async {
        let decision = Task { try await sut.invokeBeforePaymentCreate(paymentMethodType: card.type) }
        await waitUntil { self.gate.decide != nil }

        sut.paymentMethodSelection.showAllVaultedPaymentMethods()
        gate.decide?(.continuePaymentCreation())
        let outcome = await decision.result

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        XCTAssertNoThrow(try outcome.get(), "The merchant's continue was dropped")
    }

    // As the Drop-in's loading screen: the list shows the wait and takes no taps until the merchant answers.
    func test_theListShowsLoadingUntilTheMerchantContinues() async {
        let selection = sut.paymentMethodSelectionInternal
        webRedirect.shouldHold = true
        sut.handlePaymentMethodSelection(ideal)
        await waitUntil { self.gate.decide != nil }
        XCTAssertTrue(selection.currentState.isLaunchingPaymentMethod)

        gate.decide?(.continuePaymentCreation())
        await waitUntil { self.webRedirect.executeCallCount == 1 }
        XCTAssertFalse(selection.currentState.isLaunchingPaymentMethod)
    }

    func test_theListShowsLoadingWhileAdyenKlarnaFetchesItsOptions() async {
        let selection = sut.paymentMethodSelectionInternal
        let interactor = MockProcessAdyenKlarnaPaymentInteractor()
        interactor.holdsFetch = true
        let adyenKlarna = makeAdyenKlarna(interactor: interactor).method

        sut.handlePaymentMethodSelection(adyenKlarna)
        await waitUntil { interactor.fetchPaymentOptionsCallCount == 1 }

        XCTAssertTrue(selection.currentState.isLaunchingPaymentMethod)
        XCTAssertTrue(sut.isLaunchingPaymentMethod)
        sut.onDismiss()
        interactor.release()
    }

    func test_leavingWhileAdyenKlarnaFetchesItsOptions_asksNothingAndTracksNoSelection() async throws {
        let analytics = MockTrackingAnalyticsInteractor()
        await DIContainer.setContainer(try await ContainerTestHelpers.createTestContainer(analyticsInteractor: analytics))
        sut = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator())
        )
        _ = try await awaitValue(sut.state, matching: { if case .initializing = $0 { false } else { true } })
        sut.updateNavigationState(.paymentMethodSelection)
        sut.onBeforePaymentCreate = gate.handler
        let interactor = MockProcessAdyenKlarnaPaymentInteractor()
        interactor.fetchPaymentOptionsResult = .success([AdyenKlarnaPaymentOption(id: "pay_now", name: "Pay Now")])
        interactor.holdsFetch = true
        let adyenKlarna = makeAdyenKlarna(interactor: interactor).method
        await analytics.reset()

        sut.handlePaymentMethodSelection(adyenKlarna)
        await waitUntil { interactor.fetchPaymentOptionsCallCount == 1 }
        sut.updateNavigationState(.vaultedPaymentMethods)
        interactor.release()
        try? await Task.sleep(nanoseconds: 100_000_000)

        let trackedSelection = await analytics.hasTracked(.paymentMethodSelection)
        XCTAssertFalse(trackedSelection)
        XCTAssertEqual(gate.askCount, 0)
        XCTAssertEqual(sut.navigationState, .vaultedPaymentMethods)
    }

    // The public `isLoading` is documented as reserved and never set, so only the SDK's own lists see the wait.
    func test_thePublicLoadingFlagStaysUnsetWhileTheMerchantDecides() async {
        let selection = sut.paymentMethodSelectionInternal
        sut.handlePaymentMethodSelection(ideal)
        await waitUntil { self.gate.decide != nil }

        XCTAssertFalse(selection.currentState.isLoading)
        XCTAssertTrue(selection.currentState.isLaunchingPaymentMethod)
        gate.decide?(.abortPaymentCreation())
    }

    func test_theListStopsLoadingWhenTheMerchantAborts() async {
        let selection = sut.paymentMethodSelectionInternal
        sut.handlePaymentMethodSelection(ideal)
        await waitUntil { self.gate.decide != nil }
        XCTAssertTrue(selection.currentState.isLaunchingPaymentMethod)

        gate.decide?(.abortPaymentCreation())
        await waitForErrorScreen()
        XCTAssertFalse(selection.currentState.isLaunchingPaymentMethod)
    }

    func test_theListStopsLoadingWhenTheShopperLeavesWhileTheMerchantDecides() async {
        let selection = sut.paymentMethodSelectionInternal
        sut.handlePaymentMethodSelection(ideal)
        await waitUntil { self.gate.decide != nil }
        XCTAssertTrue(selection.currentState.isLaunchingPaymentMethod)

        sut.updateNavigationState(.vaultedPaymentMethods)
        XCTAssertFalse(selection.currentState.isLaunchingPaymentMethod)
    }

    func test_theListStopsLoadingWhenTheCheckoutClosesWhileTheMerchantDecides() async {
        let selection = sut.paymentMethodSelectionInternal
        sut.handlePaymentMethodSelection(ideal)
        await waitUntil { self.gate.decide != nil }
        XCTAssertTrue(selection.currentState.isLaunchingPaymentMethod)

        sut.onDismiss()
        XCTAssertFalse(selection.currentState.isLaunchingPaymentMethod)
    }

    func test_theListStopsLoadingWhenTheMerchantDropsTheHandler() async {
        let selection = sut.paymentMethodSelectionInternal
        var asked = false
        sut.onBeforePaymentCreate = { _, _ in asked = true }

        sut.handlePaymentMethodSelection(ideal)
        await waitUntil { asked && !self.sut.isAwaitingPaymentDecision }
        await Task.yield()

        XCTAssertFalse(selection.currentState.isLaunchingPaymentMethod)
        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
    }

    func test_secondSelectionWhileTheMerchantDecides_isIgnored() async {
        sut.handlePaymentMethodSelection(ideal)
        await waitUntil { self.gate.decide != nil }

        sut.handlePaymentMethodSelection(card)

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        XCTAssertEqual(gate.askCount, 1)
        gate.decide?(.abortPaymentCreation())
    }

    func test_leavingTheListWhileTheMerchantDecides_opensNothingOnALateAnswer() async {
        sut.handlePaymentMethodSelection(ideal)
        await waitUntil { self.gate.decide != nil }

        sut.updateNavigationState(.vaultedPaymentMethods)
        gate.decide?(.continuePaymentCreation())
        try? await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(sut.navigationState, .vaultedPaymentMethods)
        XCTAssertEqual(webRedirect.executeCallCount, 0)
    }

    // "Choose other payment method" on the error screen while a retry waits for the merchant.
    func test_leavingTheErrorScreenWhileARetryWaits_leavesInOneTapAndALateAnswerOpensNothing() async {
        gate.answer = .abortPaymentCreation()
        sut.handlePaymentMethodSelection(ideal)
        await waitForErrorScreen()
        gate.answer = nil
        sut.retryPayment()
        await waitUntil { self.gate.askCount == 2 && self.gate.decide != nil }

        sut.cancelActivePaymentMethod(returnToSelection: true)
        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        gate.decide?(.continuePaymentCreation())
        try? await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        XCTAssertEqual(webRedirect.executeCallCount, 0)

        gate.answer = .continuePaymentCreation()
        webRedirect.shouldHold = true
        sut.handlePaymentMethodSelection(ideal)
        await waitUntil { self.webRedirect.executeCallCount == 1 }
        XCTAssertEqual(gate.askCount, 3)
    }

    func test_closingTheCheckoutWhileTheMerchantDecides_opensNothing() async throws {
        let decide = try await cancelWhileTheMerchantDecides(
            on: sut,
            start: { self.sut.handlePaymentMethodSelection(self.ideal) },
            cancel: sut.onDismiss
        )
        decide?(.continuePaymentCreation())
        await Task.yield()

        XCTAssertEqual(sut.navigationState, .dismissed)
        XCTAssertEqual(webRedirect.executeCallCount, 0)
    }

    func test_reselectingAfterTheShopperClosesTheRedirect_asksTheMerchantAgain() async {
        gate.answer = .continuePaymentCreation()
        webRedirect.errorToThrow = PrimerError.cancelled(paymentMethodType: ideal.type)
        sut.handlePaymentMethodSelection(ideal)
        await waitUntil { self.webRedirect.executeCallCount == 1 && self.sut.navigationState == .paymentMethodSelection }

        sut.handlePaymentMethodSelection(ideal)
        await waitUntil { self.webRedirect.executeCallCount == 2 }

        XCTAssertEqual(gate.askCount, 2)
    }

    // The merchant's yes covers only the screen it opened, not a later pay tap.
    func test_leavingApplePayBeforeItsSheetOpens_asksAgainOnTheNextSubmit() async {
        let clientSessionActions = MockClientSessionActionsModule()
        let scope = makeApplePayScope(clientSessionActions: clientSessionActions)
        gate.answer = .continuePaymentCreation()
        sut.handlePaymentMethodSelection(applePay)
        await waitUntil { self.sut.navigationState == .paymentMethod(self.applePay.type) }

        sut.cancelActivePaymentMethod(returnToSelection: true)
        scope.submit()
        await waitUntil { clientSessionActions.selectPaymentMethodCalls.count == 1 }

        XCTAssertEqual(gate.askCount, 2)
    }

    private func makeApplePayScope(clientSessionActions: MockClientSessionActionsModule) -> DefaultApplePayScope {
        let scope = DefaultApplePayScope(
            checkoutScope: sut,
            applePayPresentationManager: MockApplePayPresentationManager(),
            clientSessionActionsFactory: { clientSessionActions },
            applePayRequestFactory: { _ in throw TestError.unknown }
        )
        sut.paymentMethodScopeCache[applePay.type] = scope
        return scope
    }

    private func makeAdyenKlarna(interactor: MockProcessAdyenKlarnaPaymentInteractor) -> (method: InternalPaymentMethod, scope: DefaultAdyenKlarnaScope) {
        let method = InternalPaymentMethod(id: "adyen-klarna", type: PrimerPaymentMethodType.adyenKlarna.rawValue, name: "Klarna")
        let scope = DefaultAdyenKlarnaScope(checkoutScope: sut, interactor: interactor)
        sut.paymentMethodScopeCache[method.type] = scope
        return (method, scope)
    }

    private func waitForErrorScreen(file: StaticString = #filePath, line: UInt = #line) async {
        await waitUntil(file: file, line: line) { if case .failure = self.sut.navigationState { true } else { false } }
    }

    private func waitUntil(file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async {
        for _ in 0 ..< 200 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Timed out waiting for the condition", file: file, line: line)
    }
}

/// Counts the merchant's gate calls; answers with `answer`, or keeps the decision handler when it is `nil`.
private final class MerchantGate: @unchecked Sendable {
    var answer: PrimerPaymentCreationDecision?
    private(set) var askCount = 0
    private(set) var decide: ((PrimerPaymentCreationDecision) -> Void)?

    var handler: BeforePaymentCreateHandler {
        { [self] _, decisionHandler in
            askCount += 1
            if let answer { decisionHandler(answer) } else { decide = decisionHandler }
        }
    }
}

private final class PayPalInteractorStub: ProcessPayPalPaymentInteractor {
    private(set) var executeCallCount = 0

    func execute() async throws -> PaymentResult {
        executeCallCount += 1
        throw TestError.unknown
    }
}
