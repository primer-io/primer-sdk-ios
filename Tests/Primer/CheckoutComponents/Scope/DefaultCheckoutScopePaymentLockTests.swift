//
//  DefaultCheckoutScopePaymentLockTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import PassKit
@testable @_spi(PrimerInternal) import PrimerBDCCore
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// A running payment cannot be stopped, so nothing may start another one or navigate away from it.
@available(iOS 15.0, *)
@MainActor
final class DefaultCheckoutScopePaymentLockTests: XCTestCase {

    private var sut: DefaultCheckoutScope!
    private var cardScope: MockPaymentMethodScope!
    private var qrScope: MockPaymentMethodScope!
    private let card = InternalPaymentMethod(id: "card", type: TestData.PaymentMethodTypes.card, name: "Card")
    private let qrMethod = InternalPaymentMethod(id: "qr", type: PrimerPaymentMethodType.xenditOvo.rawValue, name: "OVO")
    private let applePayMethod = InternalPaymentMethod(id: "apple-pay", type: PrimerPaymentMethodType.applePay.rawValue, name: "Apple Pay")

    override func setUp() async throws {
        try await super.setUp()
        sut = try await ContainerTestHelpers.createReadyCheckoutScope()
        cardScope = MockPaymentMethodScope()
        qrScope = MockPaymentMethodScope()
        sut.availablePaymentMethods = [qrMethod, card]
        sut.paymentMethodScopeCache = [qrMethod.type: qrScope, card.type: cardScope]
        // Any payment that reaches the gate fails at once, so one that should not start shows up as a failure.
        sut.onBeforePaymentCreate = { _, decide in decide(.abortPaymentCreation()) }
        sut.updateNavigationState(.paymentMethodSelection)
    }

    override func tearDown() async throws {
        sut.onDismiss()
        sut = nil
        SDKSessionHelper.tearDown()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    // MARK: - While processing

    func test_selectingAMethod_whileProcessing_isIgnored() {
        sut.startProcessing(payingWith: cardScope)

        sut.handlePaymentMethodSelection(qrMethod)

        XCTAssertEqual(sut.navigationState, .processing)
        XCTAssertEqual(qrScope.startCallCount, 0)
    }

    func test_selectingFromTheList_whileProcessing_keepsTheListAsItWas() async throws {
        let selection = DefaultPaymentMethodSelectionScope(checkoutScope: sut, analyticsInteractor: nil)
        sut.startProcessing(payingWith: cardScope)

        selection.onPaymentMethodSelected(paymentMethod: CheckoutPaymentMethod(id: "qr", type: qrMethod.type, name: "OVO"))

        let state = try await awaitFirst(selection.state)
        XCTAssertNil(state.selectedPaymentMethod)
        XCTAssertEqual(sut.navigationState, .processing)
        XCTAssertEqual(qrScope.startCallCount, 0)
    }

    // The lock runs before the start check, so a select the check would reject cannot fail the running payment.
    func test_selectingAMethodTheSessionDoesNotOffer_whileProcessing_keepsThePayment() {
        let selection = DefaultPaymentMethodSelectionScope(checkoutScope: sut, analyticsInteractor: nil)
        let payPal = CheckoutPaymentMethod(id: "paypal", type: PrimerPaymentMethodType.payPal.rawValue, name: "PayPal")
        sut.startProcessing(payingWith: cardScope)

        selection.onPaymentMethodSelected(paymentMethod: payPal)

        XCTAssertEqual(sut.navigationState, .processing)
        if case .failure = sut.currentState { XCTFail("A rejected select failed the running payment") }
    }

    func test_showAll_whileProcessing_isIgnored() {
        let selection = DefaultPaymentMethodSelectionScope(checkoutScope: sut, analyticsInteractor: nil)
        sut.startProcessing(payingWith: cardScope)

        selection.showAllVaultedPaymentMethods()

        XCTAssertEqual(sut.navigationState, .processing)
    }

    func test_selectVaulted_whileAnotherMethodPays_neitherSelectsNorPays() async {
        let selection = DefaultPaymentMethodSelectionScope(checkoutScope: sut, analyticsInteractor: nil)
        sut.cachedPaymentMethodSelection = selection
        let saved = makeVaultedPaymentMethod(id: "vault_1")
        let other = makeVaultedPaymentMethod(id: "vault_2")
        sut.setVaultedPaymentMethods([saved, other])
        sut.setSelectedVaultedPaymentMethod(saved)
        sut.startProcessing(payingWith: cardScope)

        PrimerSelectionSession(scope: selection).selectVaulted(other)
        await settle()

        XCTAssertEqual(sut.selectedVaultedPaymentMethod?.id, saved.id)
        XCTAssertEqual(sut.navigationState, .processing)
    }

    func test_cardSubmit_whileAnotherMethodPays_isIgnored() async {
        let interactor = MockProcessCardPaymentInteractor()
        let form = makeCardForm(paying: interactor)
        sut.startProcessing(payingWith: nil)

        await form.performSubmit()

        XCTAssertEqual(interactor.executeCallCount, 0)
        XCTAssertFalse(form.structuredState.isLoading)
        XCTAssertEqual(sut.navigationState, .processing)
    }

    // A saved card pays with `startProcessing(payingWith: nil)`, while the card form stays idle.
    func test_cardFormCancelWithoutAList_whileASavedCardPays_isIgnored() {
        sut.startProcessing(payingWith: nil)

        makeCardForm(presentationContext: .direct).cancel()

        XCTAssertNotEqual(sut.currentState, .dismissed, "The merchant would get .dismissed for a payment that runs on")
        XCTAssertEqual(sut.navigationState, .processing)
    }

    func test_cardFormCancelFromTheList_whileASavedCardPays_isIgnored() {
        sut.startProcessing(payingWith: nil)

        makeCardForm().cancel()

        XCTAssertEqual(sut.navigationState, .processing, "Leaving .processing lets a second payment start")
    }

    func test_refresh_whileProcessing_isIgnored() async throws {
        let session = PrimerCheckoutSession(clientToken: TestData.Tokens.valid)
        let loop = Task { await session.observeCheckoutState(sut) }
        try await waitUntil { session.phase == .ready }
        sut.startProcessing(payingWith: cardScope)

        await session.refresh()

        XCTAssertEqual(sut.navigationState, .processing)
        XCTAssertEqual(session.phase, .ready)
        // `cancel()` would leave the running payment to report its outcome, so the test stops observing instead.
        loop.cancel()
        await loop.value
    }

    // MARK: - Outside processing

    func test_retryFromTheFailureScreen_stillOpensTheMethod() {
        sut.handlePaymentMethodSelection(qrMethod)
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))

        sut.retryPayment()

        XCTAssertEqual(sut.navigationState, .paymentMethod(qrMethod.type))
        XCTAssertEqual(qrScope.startCallCount, 2)
    }

    func test_selectingAMethod_afterThePaymentFails_startsIt() {
        sut.startProcessing(payingWith: cardScope)
        sut.handlePaymentError(PrimerError.unknown(message: "declined"))

        sut.handlePaymentMethodSelection(qrMethod)

        XCTAssertEqual(sut.navigationState, .paymentMethod(qrMethod.type))
        XCTAssertEqual(qrScope.startCallCount, 1)
    }

    // MARK: - After a swipe, Apple Pay and ACH run on and block; a QR code and backend-driven methods do not

    func test_newPayment_afterASwipeDuringAnAuthorizedApplePayPayment_waitsForItsOutcome() async throws {
        let (_, held) = try await startAnAuthorizedApplePayPayment()

        try await assertSwipeBlocksANewPaymentUntil(held)
    }

    func test_newPayment_afterASwipeDuringAnAchPaymentAfterTheMandate_waitsForItsOutcome() async throws {
        let (_, held) = try await startAnAchPaymentAfterTheMandate()

        try await assertSwipeBlocksANewPaymentUntil(held)
    }

    // The shopper gave up on the code, and a QR wait can last minutes. The swipe stops it, so its outcome never lands.
    func test_newPayment_afterASwipeOnAWaitingQRCode_starts() async throws {
        sut.onBeforePaymentCreate = nil
        let held = HeldPayment()
        let interactor = MockProcessQRCodePaymentInteractor()
        interactor.startPaymentResult = .success(QRCodeTestData.defaultPaymentData)
        interactor.onPollAndComplete = { try await held.run() }
        sut.paymentMethodScopeCache[qrMethod.type] = DefaultQRCodeScope(checkoutScope: sut, interactor: interactor, paymentMethodType: qrMethod.type)
        sut.handlePaymentMethodSelection(qrMethod)
        await held.waitUntilStarted()

        swipeTheSheetAway()
        sut.handlePaymentMethodSelection(card)
        held.end()
        await settle()

        XCTAssertEqual(cardScope.startCallCount, 1)
        XCTAssertEqual(sut.navigationState, .paymentMethod(card.type), "The stopped QR code's outcome reached the checkout")
    }

    func test_newPayment_afterASwipeDuringABackendDrivenFlow_starts() async throws {
        guard #available(iOS 16.0, *) else { throw XCTSkip("Backend-driven methods need iOS 16") }
        sut.onBeforePaymentCreate = nil
        let provider = HeldPayInstructionProvider()
        let config = PrimerPaymentMethod(
            id: "mock_bdc_id", implementationType: .nativeSdk, type: "MOCK_BDC", name: "Mock BDC",
            processorConfigId: "pid", surcharge: nil, options: nil, displayMetadata: nil
        )
        SDKSessionHelper.setUp(withPaymentMethods: [config])
        sut.paymentMethodScopeCache[config.type] = DefaultBackendDrivenScope(paymentMethodType: config.type, checkoutScope: sut) {
            BackendDrivenCheckoutFlow(
                config: $0,
                makeOrchestrator: { _ in await BackendDrivenCheckoutOrchestrator(stepOrchestrator: MockBDCStepOrchestrator()) },
                makeInstructionProvider: { _ in provider }
            )
        }
        sut.handlePaymentMethodSelection(InternalPaymentMethod(id: "mock_bdc_id", type: config.type, name: "Mock BDC"))
        try await waitUntil { provider.isWaiting }

        try await assertSwipeLetsANewPaymentStart { provider.answer(with: .failure(TestError.unknown)) }
    }

    // MARK: - A close button that ends the checkout waits while Apple Pay or ACH completes

    func test_applePayClose_afterAuthorization_keepsThePaymentsOutcome() async throws {
        let (applePay, held) = try await startAnAuthorizedApplePayPayment()

        applePay.onDismiss()

        try await assertTheCheckoutEndsWithTheOutcome(of: held)
    }

    func test_applePayClose_withNoPaymentRunning_closesTheCheckout() {
        let applePay = DefaultApplePayScope(checkoutScope: sut, applePayPresentationManager: MockApplePayPresentationManager())

        applePay.onDismiss()

        XCTAssertEqual(sut.currentState, .dismissed)
    }

    func test_achCloseWithoutAList_afterTheMandate_keepsThePaymentsOutcome() async throws {
        let (ach, held) = try await startAnAchPaymentAfterTheMandate(presentationContext: .direct)

        ach.cancel()

        try await assertTheCheckoutEndsWithTheOutcome(of: held)
    }

    func test_achCloseWithoutAList_withNoPaymentRunning_closesTheCheckout() {
        let ach = DefaultAchScope(
            checkoutScope: sut,
            presentationContext: .direct,
            processAchInteractor: MockProcessAchPaymentInteractor.withFullSuccessFlow()
        )

        ach.cancel()

        XCTAssertEqual(sut.currentState, .dismissed)
    }

    // MARK: - The list's close and `PrimerSelectionSession.cancel()` wait while a payment runs

    func test_listClose_afterLeavingAnAchPaymentAfterTheMandate_keepsThePaymentsOutcome() async throws {
        let (ach, held) = try await startAnAchPaymentAfterTheMandate()
        ach.cancel()

        DefaultPaymentMethodSelectionScope(checkoutScope: sut, analyticsInteractor: nil).cancel()

        try await assertTheCheckoutEndsWithTheOutcome(of: held)
    }

    func test_selectionSessionCancel_whileApplePayCompletes_keepsThePaymentsOutcome() async throws {
        let (_, held) = try await startAnAuthorizedApplePayPayment()

        PrimerSelectionSession(scope: DefaultPaymentMethodSelectionScope(checkoutScope: sut, analyticsInteractor: nil)).cancel()

        try await assertTheCheckoutEndsWithTheOutcome(of: held)
    }

    func test_listClose_whileProcessing_isIgnored() {
        sut.startProcessing(payingWith: cardScope)

        DefaultPaymentMethodSelectionScope(checkoutScope: sut, analyticsInteractor: nil).cancel()

        XCTAssertEqual(sut.navigationState, .processing)
        XCTAssertNotEqual(sut.currentState, .dismissed)
    }

    func test_listClose_withNoPaymentRunning_closesTheCheckout() {
        DefaultPaymentMethodSelectionScope(checkoutScope: sut, analyticsInteractor: nil).cancel()

        XCTAssertEqual(sut.currentState, .dismissed)
    }

    // MARK: - No close lands between the mandate tap or the Apple Pay authorization and the payment

    func test_achCloseWithoutAList_rightAfterTheMandateTap_keepsThePaymentsOutcome() async throws {
        let held = HeldPayment()
        let ach = try await openAchAtTheMandate(presentationContext: .direct, paying: held)

        ach.acceptMandate()
        ach.cancel()

        await held.waitUntilStarted()
        try await assertTheCheckoutEndsWithTheOutcome(of: held)
    }

    func test_achGateAbort_afterTheMandateTap_releasesTheClose() async throws {
        let ach = try await openAchAtTheMandate(paying: HeldPayment())
        sut.onBeforePaymentCreate = { _, decide in decide(.abortPaymentCreation()) }

        ach.acceptMandate()
        try await waitForTheFailure()

        XCTAssertFalse(sut.isPaymentInProgress)
    }

    func test_applePayClose_whileTheAuthorizedSheetCloses_keepsThePaymentsOutcome() async throws {
        let sheet = SlowlyClosingSheet()
        let (applePay, held) = try await openApplePay(authorizingOn: sheet)
        applePay.submit()
        try await waitUntil { sheet.isClosing }

        applePay.onDismiss()

        sheet.finishClosing()
        await held.waitUntilStarted()
        try await assertTheCheckoutEndsWithTheOutcome(of: held)
    }

    func test_applePayClose_beforeTheSheetOpens_opensNoSheet() async throws {
        let presenter = MockApplePayPresentationManager()
        let (applePay, _) = try await openApplePay(presenter: presenter)
        var sheetsOpened = 0
        presenter.onPresent = { _, _ in
            sheetsOpened += 1
            return .failure(TestError.unknown)
        }

        applePay.submit()
        applePay.onDismiss()
        await applePay.paymentTask?.value

        XCTAssertEqual(sheetsOpened, 0, "The shopper could pay in a checkout the merchant was told is closed")
    }

    // MARK: - Closing or leaving Apple Pay before its sheet opens stops its payment

    // The presenter and the modal close without `.dismissed`, so only the close hook can stop the payment.
    func test_applePayCloseHook_whileItsPaymentGetsReady_opensNoSheet() async throws {
        let presenter = MockApplePayPresentationManager()
        let (applePay, update) = try await submitApplePayHeldBeforeItsSheet(presenter: presenter)

        sut.checkoutDidClose()
        await update.release()
        await applePay.paymentTask?.value

        XCTAssertEqual(presenter.presentCallCount, 0, "The sheet opened after the checkout closed")
        XCTAssertEqual(sut.navigationState, .paymentMethod(applePayMethod.type))
        XCTAssertFalse(applePay.structuredState.isLoading)
    }

    func test_applePaySwipe_whileItsPaymentGetsReady_opensNoSheetAndLeavesTheNextPayment() async throws {
        let presenter = MockApplePayPresentationManager()
        let (applePay, update) = try await submitApplePayHeldBeforeItsSheet(presenter: presenter)

        swipeTheSheetAway()
        sut.startProcessing(payingWith: cardScope)
        await update.release()
        await applePay.paymentTask?.value

        XCTAssertEqual(presenter.presentCallCount, 0, "The sheet opened after the shopper swiped it away")
        XCTAssertEqual(sut.navigationState, .processing, "The stopped payment navigated off the next one")
    }

    func test_applePayBack_whileItsPaymentGetsReady_opensNoSheet() async throws {
        let presenter = MockApplePayPresentationManager()
        let (applePay, update) = try await submitApplePayHeldBeforeItsSheet(presenter: presenter)

        applePay.onBack()
        await update.release()
        await applePay.paymentTask?.value

        XCTAssertEqual(presenter.presentCallCount, 0, "The sheet opened over the list")
    }

    func test_applePayPickedAgain_whileTheLeftPaymentGetsReady_opensOneSheet() async throws {
        let presenter = MockApplePayPresentationManager()
        let actions = MockClientSessionActionsModule()
        let (applePay, update) = try await submitApplePayHeldBeforeItsSheet(presenter: presenter, clientSessionActions: actions)
        let left = applePay.paymentTask
        swipeTheSheetAway()
        actions.onSelectPaymentMethod = nil

        sut.handlePaymentMethodSelection(applePayMethod)
        applePay.submit()
        await applePay.paymentTask?.value
        await update.release()
        await left?.value

        XCTAssertEqual(actions.selectPaymentMethodCalls.count, 2)
        XCTAssertEqual(presenter.presentCallCount, 1, "The left payment opened a second sheet")
    }

    func test_applePayCloseHook_afterAuthorization_keepsThePaymentRunning() async throws {
        let (applePay, held) = try await startAnAuthorizedApplePayPayment()

        sut.checkoutDidClose()

        XCTAssertEqual(applePay.paymentTask?.isCancelled, false)
        try await assertTheCheckoutEndsWithTheOutcome(of: held)
    }

    // MARK: - Helpers

    /// Pays with Apple Pay and holds the payment after the shopper authorizes it.
    private func startAnAuthorizedApplePayPayment() async throws -> (DefaultApplePayScope, HeldPayment) {
        let (applePay, held) = try await openApplePay()
        applePay.submit()
        await held.waitUntilStarted()
        return (applePay, held)
    }

    /// Submits Apple Pay and holds it in the client-session update, the network call that runs before its sheet opens.
    /// The sheet fails at once if it opens.
    private func submitApplePayHeldBeforeItsSheet(
        presenter: MockApplePayPresentationManager,
        clientSessionActions: MockClientSessionActionsModule = MockClientSessionActionsModule()
    ) async throws -> (DefaultApplePayScope, NetworkSelectionGate) {
        let update = NetworkSelectionGate()
        clientSessionActions.onSelectPaymentMethod = { await update.wait() }
        let (applePay, _) = try await openApplePay(presenter: presenter, clientSessionActions: clientSessionActions)
        presenter.onPresent = { _, _ in .failure(TestError.unknown) }
        applePay.submit()
        try await waitForHeldSelections(1, on: update)
        return (applePay, update)
    }

    /// Opens Apple Pay. Its sheet authorizes on `sheet` once it opens, and the payment then runs on the returned `HeldPayment`.
    private func openApplePay(
        authorizingOn sheet: PKPaymentAuthorizationController = ImmediatelyDismissedSheet(),
        presenter: MockApplePayPresentationManager = MockApplePayPresentationManager(),
        clientSessionActions: MockClientSessionActionsModule = MockClientSessionActionsModule()
    ) async throws -> (DefaultApplePayScope, HeldPayment) {
        sut.onBeforePaymentCreate = nil
        let held = HeldPayment()
        let container = try await ContainerTestHelpers.createTestContainer(apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration)
        _ = try await container.register(ProcessApplePayPaymentInteractor.self).asSingleton().with { _ in held }
        await DIContainer.setContainer(container)
        presenter.onPresent = { _, delegate in
            Task { @MainActor in
                delegate.paymentAuthorizationController?(sheet, didAuthorizePayment: SharedMockPKPayment(), handler: { _ in })
            }
            return .success(())
        }
        let applePay = DefaultApplePayScope(
            checkoutScope: sut,
            applePayPresentationManager: presenter,
            clientSessionActionsFactory: { clientSessionActions },
            applePayRequestFactory: { _ in
                ApplePayRequest(
                    currency: Currency(code: "GBP", decimalDigits: 2),
                    merchantIdentifier: ApplePayTestData.Constants.merchantIdentifier,
                    countryCode: .gb,
                    items: []
                )
            }
        )
        sut.paymentMethodScopeCache[applePayMethod.type] = applePay
        sut.handlePaymentMethodSelection(applePayMethod)
        return (applePay, held)
    }

    /// Pays with ACH and holds the payment after the shopper accepts the mandate.
    private func startAnAchPaymentAfterTheMandate(
        presentationContext: PresentationContext = .fromPaymentSelection
    ) async throws -> (DefaultAchScope, HeldPayment) {
        let held = HeldPayment()
        let ach = try await openAchAtTheMandate(presentationContext: presentationContext, paying: held)
        ach.acceptMandate()
        await held.waitUntilStarted()
        return (ach, held)
    }

    /// Opens ACH on its mandate screen. The payment after the mandate runs on `held`.
    private func openAchAtTheMandate(
        presentationContext: PresentationContext = .fromPaymentSelection,
        paying held: HeldPayment
    ) async throws -> DefaultAchScope {
        sut.onBeforePaymentCreate = nil
        let interactor = MockProcessAchPaymentInteractor.withFullSuccessFlow()
        interactor.onCompletePayment = { _ in try await held.run() }
        let ach = DefaultAchScope(checkoutScope: sut, presentationContext: presentationContext, processAchInteractor: interactor)
        let method = InternalPaymentMethod(id: "ach", type: PrimerPaymentMethodType.stripeAch.rawValue, name: "ACH")
        sut.paymentMethodScopeCache[method.type] = ach
        sut.handlePaymentMethodSelection(method)
        _ = try await awaitValue(ach.state) { $0.step == .userDetailsCollection }
        ach.submitUserDetails()
        _ = try await awaitValue(ach.state) { $0.step == .bankAccountCollection }
        ach.achBankCollectorDidSucceed(paymentId: AchTestData.Constants.paymentId)
        _ = try await awaitValue(ach.state) { $0.step == .mandateAcceptance }
        return ach
    }

    /// `HeldPayment` fails, so the merchant must get `.failure`, never `.dismissed` for a payment that ran on.
    private func assertTheCheckoutEndsWithTheOutcome(of held: HeldPayment, line: UInt = #line) async throws {
        XCTAssertNotEqual(sut.currentState, .dismissed, "The close button ended the checkout while the payment ran", line: line)
        held.end()
        try await waitUntil { if case .failure = self.sut.currentState { true } else { false } }
    }

    private func swipeTheSheetAway() {
        InlineFlowHost(scope: sut).handleSheetDismiss()
    }

    private func assertSwipeBlocksANewPaymentUntil(_ held: HeldPayment, line: UInt = #line) async throws {
        swipeTheSheetAway()
        sut.handlePaymentMethodSelection(card)
        XCTAssertEqual(cardScope.startCallCount, 0, "A new payment started while the first one ran", line: line)

        held.end()
        try await waitForTheFailure()
        sut.handlePaymentMethodSelection(card)
        XCTAssertEqual(cardScope.startCallCount, 1, "No new payment after the first one ended", line: line)
    }

    private func assertSwipeLetsANewPaymentStart(line: UInt = #line, beforeTheFirstFails fail: () -> Void) async throws {
        swipeTheSheetAway()
        sut.handlePaymentMethodSelection(card)
        XCTAssertEqual(cardScope.startCallCount, 1, line: line)
        XCTAssertEqual(sut.navigationState, .paymentMethod(card.type), line: line)

        fail()
        try await waitUntil { if case .failure = self.sut.currentState { true } else { false } }
        XCTAssertEqual(sut.navigationState, .paymentMethod(card.type), "The left method's failure replaced the new one's screen", line: line)
    }

    private func waitForTheFailure() async throws {
        try await waitUntil { if case .failure = self.sut.navigationState { true } else { false } }
    }

    private func makeCardForm(
        presentationContext: PresentationContext = .fromPaymentSelection,
        paying interactor: MockProcessCardPaymentInteractor = MockProcessCardPaymentInteractor()
    ) -> DefaultCardFormScope {
        DefaultCardFormScope(
            checkoutScope: sut,
            presentationContext: presentationContext,
            processCardPaymentInteractor: interactor,
            validateInputInteractor: MockValidateInputInteractor(),
            cardNetworkDetectionInteractor: MockCardNetworkDetectionInteractor(),
            analyticsInteractor: MockAnalyticsInteractor(),
            configurationService: MockConfigurationService.withDefaultConfiguration()
        )
    }

    private func makeVaultedPaymentMethod(id: String) -> PrimerHeadlessUniversalCheckout.VaultedPaymentMethod {
        // swiftlint:disable:next force_try
        let data = try! JSONDecoder().decode(Response.Body.Tokenization.PaymentInstrumentData.self, from: Data(#"{"last4Digits":"4242"}"#.utf8))
        return PrimerHeadlessUniversalCheckout.VaultedPaymentMethod(
            id: id,
            paymentMethodType: PrimerPaymentMethodType.paymentCard.rawValue,
            paymentInstrumentType: .paymentCard,
            paymentInstrumentData: data,
            analyticsId: "analytics_\(id)"
        )
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(condition(), "Timed out waiting")
    }

    private func settle() async {
        for _ in 0 ..< 5 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 100_000_000)
    }
}

/// Keeps a payment step in flight until the test ends it, then fails it.
@available(iOS 15.0, *)
private final class HeldPayment: ProcessApplePayPaymentInteractor, Sendable {
    private let started = AsyncStream<Void>.makeStream()
    private let release = AsyncStream<Void>.makeStream()

    func run<T>() async throws -> T {
        started.continuation.yield()
        for await _ in release.stream {}
        throw TestError.unknown
    }

    func execute(payment _: PKPayment) async throws -> PaymentResult { try await run() }

    func waitUntilStarted() async {
        for await _ in started.stream { return }
    }

    func end() { release.continuation.finish() }
}

/// Calls back at once, because the coordinator resumes only inside the dismiss completion.
@available(iOS 15.0, *)
private final class ImmediatelyDismissedSheet: PKPaymentAuthorizationController {
    override func dismiss(completion: (() -> Void)? = nil) {
        completion?()
    }
}

/// Stays closing until the test lets it finish, as PassKit's sheet does while it animates away after authorization.
@available(iOS 15.0, *)
private final class SlowlyClosingSheet: PKPaymentAuthorizationController {
    private var completion: (() -> Void)?
    var isClosing: Bool { completion != nil }

    override func dismiss(completion: (() -> Void)? = nil) {
        self.completion = completion
    }

    func finishClosing() { completion?() }
}
