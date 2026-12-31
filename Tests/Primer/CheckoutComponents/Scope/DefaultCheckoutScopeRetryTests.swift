//
//  DefaultCheckoutScopeRetryTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@testable import PrimerSDK
import XCTest

/// What the error screen's retry re-runs.
@available(iOS 15.0, *)
@MainActor
final class DefaultCheckoutScopeRetryTests: XCTestCase {

    private var sut: DefaultCheckoutScope!
    private var navigator: CheckoutNavigator!
    private var cardScope: MockPaymentMethodScope!
    private var qrScope: MockPaymentMethodScope!
    private var selection: MockSelectionScopeInternal!
    private let card = InternalPaymentMethod(id: "card", type: TestData.PaymentMethodTypes.card, name: "Card")
    private let qrMethod = InternalPaymentMethod(id: "qr", type: PrimerPaymentMethodType.xenditOvo.rawValue, name: "OVO")

    // `DefaultCheckoutScope` writes into `DIContainer.shared`, so this class resets it on both sides.
    // Without that, its scopes' async init races whichever class clears the container next, and the
    // failure surfaces in an unrelated test.
    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        navigator = CheckoutNavigator(coordinator: CheckoutCoordinator())
        cardScope = MockPaymentMethodScope()
        qrScope = MockPaymentMethodScope()
        selection = MockSelectionScopeInternal()
        sut = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(),
            navigator: navigator
        )
        sut.cachedPaymentMethodSelection = selection
        sut.availablePaymentMethods = [qrMethod, card]
        sut.paymentMethodScopeCache = [qrMethod.type: qrScope, card.type: cardScope]
    }

    override func tearDown() async throws {
        sut = nil
        navigator = nil
        cardScope = nil
        qrScope = nil
        selection = nil
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_retryPayment_withNothingAttempted_doesNothing() {
        sut.retryPayment()

        XCTAssertEqual(cardScope.submitCallCount, 0)
        XCTAssertFalse(selection.paidWithVaulted)
    }

    func test_retryPayment_afterACardPayment_resubmitsThatScope() {
        sut.updateNavigationState(.paymentMethod(TestData.PaymentMethodTypes.card))
        sut.startProcessing(payingWith: cardScope)

        sut.retryPayment()

        XCTAssertEqual(cardScope.submitCallCount, 1)
        XCTAssertFalse(selection.paidWithVaulted)
    }

    // The inline flow never leaves `.paymentMethodSelection`, because the merchant renders the card
    // form on their own screen. Reading the attempt off the navigation state would call the vault.
    func test_retryPayment_afterAnInlineCardPayment_resubmitsThatScope() {
        sut.updateNavigationState(.paymentMethodSelection)
        sut.startProcessing(payingWith: cardScope)

        sut.retryPayment()

        XCTAssertEqual(cardScope.submitCallCount, 1)
        XCTAssertFalse(selection.paidWithVaulted)
    }

    func test_retryPayment_afterASavedCardPayment_returnsToThePaymentList() {
        sut.startProcessing(payingWith: nil)

        sut.retryPayment()

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
    }

    // Regression: the retry target used to be read from the scope of the last payment-method screen
    // opened, which is never cleared on the way back to selection. A saved-card payment that failed
    // then re-submitted the card form, and with a filled form charged a different card.
    func test_retryPayment_afterBrowsingTheCardFormThenPayingWithASavedCard_doesNotResubmitTheForm() {
        sut.updateNavigationState(.paymentMethod(TestData.PaymentMethodTypes.card))
        sut.updateNavigationState(.paymentMethodSelection)
        sut.startProcessing(payingWith: nil)

        sut.retryPayment()

        XCTAssertEqual(cardScope.submitCallCount, 0)
    }

    // The abort comes before the saved payment starts processing, so the card that failed before must not be charged instead.
    func test_retryPayment_afterTheMerchantAbortsASavedCardPayment_doesNotResubmitTheEarlierCard() async throws {
        try sut.setSelectedVaultedPaymentMethod(savedCard())
        let selection = DefaultPaymentMethodSelectionScope(checkoutScope: sut)
        selection.syncSelectedVaultedPaymentMethod()
        sut.startProcessing(payingWith: cardScope)
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))
        sut.onBeforePaymentCreate = { _, decide in decide(.abortPaymentCreation(withErrorMessage: "blocked")) }
        await selection.payWithVaultedPaymentMethod()

        sut.retryPayment()

        XCTAssertEqual(cardScope.submitCallCount, 0)
        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
    }

    func test_retryPayment_afterSuccess_doesNothing() {
        sut.startProcessing(payingWith: cardScope)
        sut.updateNavigationState(.success(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success)))

        sut.retryPayment()

        XCTAssertEqual(cardScope.submitCallCount, 0)
    }

    func test_retryPayment_afterFailure_stillTargetsTheFailedAttempt() {
        sut.startProcessing(payingWith: cardScope)
        sut.updateNavigationState(.failure(PrimerError.unknown(message: "declined")))

        sut.retryPayment()

        XCTAssertEqual(cardScope.submitCallCount, 1)
        XCTAssertEqual(cardScope.startCallCount, 0)
    }

    func test_retryPayment_afterChoosingAnotherMethod_doesNotResubmitTheEarlierOne() {
        sut.startProcessing(payingWith: cardScope)
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))
        sut.cancelActivePaymentMethod(returnToSelection: true)

        sut.retryPayment()

        XCTAssertEqual(cardScope.submitCallCount, 0)
    }

    // Every way back to the list goes through navigation, not only the error screen's button.
    func test_retryPayment_afterBackingOutToTheList_doesNotResubmitTheEarlierOne() {
        sut.startProcessing(payingWith: cardScope)
        sut.updateNavigationState(.paymentMethodSelection, syncToNavigator: false)

        sut.retryPayment()

        XCTAssertEqual(cardScope.submitCallCount, 0)
    }

    // QR, ACH and Apple Pay never reach `startProcessing`, so a retry has to open them again.
    func test_retryPayment_afterAMethodThatNeverStartsProcessingFails_restartsIt() {
        sut.updateNavigationState(.paymentMethodSelection)
        sut.handlePaymentMethodSelection(qrMethod)
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))

        sut.retryPayment()

        XCTAssertEqual(qrScope.prepareForReentryCallCount, 1)
        XCTAssertEqual(qrScope.startCallCount, 2)
        XCTAssertEqual(qrScope.submitCallCount, 0)
        XCTAssertEqual(sut.navigationState, .paymentMethod(qrMethod.type))
        // The failure screen is gone, so Back returns to the list rather than to the old error.
        let stack = navigator.checkoutCoordinator.navigationStack
        XCTAssertEqual(stack.count, 2)
        XCTAssertEqual(stack.first, .paymentMethodSelection)
    }

    func test_retryPayment_afterReturningToTheListAndFailingElsewhere_restartsTheNewMethod() {
        sut.handlePaymentMethodSelection(card)
        sut.startProcessing(payingWith: cardScope)
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))
        sut.cancelActivePaymentMethod(returnToSelection: true)
        sut.handlePaymentMethodSelection(qrMethod)
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))

        sut.retryPayment()

        XCTAssertEqual(cardScope.submitCallCount, 0)
        XCTAssertEqual(cardScope.startCallCount, 1)
        XCTAssertEqual(qrScope.startCallCount, 2)
    }

    // The merchant's onBeforePaymentCreate aborted, so there are no details to re-submit.
    func test_retryPayment_afterAFailureBeforeProcessing_reopensTheMethod() {
        sut.handlePaymentMethodSelection(card)
        sut.handlePaymentError(PrimerError.merchantError(message: "Payment creation aborted"))

        sut.retryPayment()

        XCTAssertEqual(sut.navigationState, .paymentMethod(card.type))
        XCTAssertEqual(cardScope.submitCallCount, 0)
    }

    func test_retryPayment_afterAnAbortedCardSubmit_paysByCardNotTheMethodThatFailedBefore() async throws {
        sut.handlePaymentMethodSelection(qrMethod)
        sut.startProcessing(payingWith: qrScope)
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))

        try await assertRetryAfterAnAbortedCardSubmit(asksTheMerchant: 2)

        XCTAssertEqual(qrScope.submitCallCount, 0)
    }

    func test_retryPayment_afterAnAbortedCardSubmit_paysByCardNotTheSavedCardThatFailedBefore() async throws {
        sut.startProcessing(payingWith: nil)
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))

        try await assertRetryAfterAnAbortedCardSubmit(asksTheMerchant: 2)

        XCTAssertNotEqual(sut.navigationState, .paymentMethodSelection)
    }

    func test_retryPayment_afterAnAbortedCardSubmit_paysByCardNotTheMethodThatCouldNotOpen() async throws {
        sut.handlePaymentMethodSelection(qrMethod)
        sut.handlePaymentError(PrimerError.unknown(message: "could not open"))

        try await assertRetryAfterAnAbortedCardSubmit(asksTheMerchant: 2)

        XCTAssertEqual(qrScope.startCallCount, 1)
    }

    func test_retryPayment_afterAnAbortedSubmitOnTheOpenedCardForm_reopensIt() async throws {
        sut.handlePaymentMethodSelection(card)

        try await assertRetryAfterAnAbortedCardSubmit(asksTheMerchant: 1)

        XCTAssertEqual(sut.navigationState, .paymentMethod(card.type))
    }

    func test_retryPayment_afterAnAbortedSubmitOnACardFormOfAnotherType_reopensIt() async throws {
        let bancontact = InternalPaymentMethod(
            id: "bancontact", type: PrimerPaymentMethodType.adyenBancontactCard.rawValue, name: "Bancontact"
        )
        sut.availablePaymentMethods.append(bancontact)
        sut.handlePaymentMethodSelection(bancontact)

        try await assertRetryAfterAnAbortedCardSubmit(asksTheMerchant: 1, cardFormType: bancontact.type)

        XCTAssertEqual(sut.navigationState, .paymentMethod(bancontact.type))
    }

    func test_retryPayment_afterAnAbortedSubmitWithNothingAttempted_isNotOffered() async throws {
        try await assertRetryAfterAnAbortedCardSubmit(asksTheMerchant: 1)

        XCTAssertFalse(sut.canRetryPayment)
    }

    private func assertRetryAfterAnAbortedCardSubmit(
        asksTheMerchant expected: Int,
        cardFormType: String = TestData.PaymentMethodTypes.card,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let cardForm = DefaultCardFormScope(
            checkoutScope: sut,
            processCardPaymentInteractor: MockProcessCardPaymentInteractor(),
            configurationService: MockConfigurationService.withDefaultConfiguration()
        )
        sut.paymentMethodScopeCache[cardFormType] = cardForm
        var asked = 0
        sut.onBeforePaymentCreate = { _, decide in
            asked += 1
            decide(.abortPaymentCreation(withErrorMessage: "No"))
        }
        await cardForm.performSubmit()

        sut.retryPayment()
        let deadline = Date().addingTimeInterval(10)
        while asked < expected, Date() < deadline { await Task.yield() }
        // A card submit the retry should not start gets the time to show up.
        for _ in 0 ..< 100 { await Task.yield() }

        XCTAssertEqual(asked, expected, file: file, line: line)
    }

    // The error screen stays tappable until the navigation change reaches the view.
    func test_retryPayment_tappedTwice_restartsOnce() {
        sut.handlePaymentMethodSelection(qrMethod)
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))

        sut.retryPayment()
        sut.retryPayment()

        XCTAssertEqual(qrScope.startCallCount, 2)
        XCTAssertEqual(qrScope.prepareForReentryCallCount, 1)
    }

    private func savedCard() throws -> PrimerHeadlessUniversalCheckout.VaultedPaymentMethod {
        try PrimerHeadlessUniversalCheckout.VaultedPaymentMethod(
            id: "vault_1",
            paymentMethodType: card.type,
            paymentInstrumentType: .paymentCard,
            paymentInstrumentData: JSONDecoder().decode(
                Response.Body.Tokenization.PaymentInstrumentData.self, from: Data(#"{"last4Digits":"4242"}"#.utf8)
            ),
            analyticsId: "analytics_vault_1"
        )
    }
}
