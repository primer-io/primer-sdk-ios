//
//  BackendDrivenCloseOutcomeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable @_spi(PrimerInternal) import PrimerBDCCore
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerSDK
@_spi(PrimerInternal) import PrimerStepResolver
import SwiftUI
import UIKit
import XCTest

/// From its pay request on, a backend-driven flow holds the shopper and a close does not stop it, so the payment's
/// outcome still reaches the app. The test host never shows a presented controller, so the checkout sits in a window.
@available(iOS 16.0, *)
@MainActor
final class BackendDrivenCloseOutcomeTests: XCTestCase {
    private let config = PrimerPaymentMethod(
        id: "mock_bdc_id", implementationType: .nativeSdk,
        type: "MOCK_BDC", name: "Mock BDC",
        processorConfigId: "pid", surcharge: nil, options: nil, displayMetadata: nil
    )
    private let paid = ClientInstruction.end(outcome: .complete, payment: PaymentInfo(id: "pay_1", orderId: "ord_1", status: "SUCCESS"))
    private let declined = ClientInstruction.end(outcome: .failure, payment: PaymentInfo(id: "pay_1", orderId: "ord_1", status: "DECLINED"))
    private let screen = ClientInstruction.execute(
        delayMilliseconds: 0, schema: .object([:]), parameters: .object([:]), currentAttempt: nil
    )
    private let provider = HeldPayInstructionProvider()
    private let engine = EngineGate()
    private var actionCount = 0
    private var presenter: PrimerCheckoutPresenter!
    private var delegate: MockPrimerCheckoutPresenterDelegate!
    private var sheet: PresenterSheet?
    private var window: UIWindow?
    private var outcomes: [PrimerCheckoutState] = []
    private var callbacks: [String] = []
    private var observation: Task<Void, Never>?

    override func setUp() async throws {
        try await super.setUp()
        PrimerInternal.shared.checkoutSessionId = nil
        await ContainerTestHelpers.resetSharedContainer()
        SDKSessionHelper.setUp(withPaymentMethods: [config])
        presenter = PrimerCheckoutPresenter.shared
        presenter.hasDeliveredResult = false
        delegate = MockPrimerCheckoutPresenterDelegate()
        delegate.onDidDismiss = { [unowned self] in callbacks.append("dismiss") }
        delegate.onDidSucceed = { [unowned self] in callbacks.append("success") }
        delegate.onDidFail = { [unowned self] in callbacks.append("failure") }
        presenter.delegate = delegate
    }

    override func tearDown() async throws {
        engine.open()
        provider.answer(with: .failure(CancellationError()))
        sheet?.close()
        sheet = nil
        closeWindow()
        presenter.delegate = nil
        presenter.activeNavigator = nil
        presenter.activeCheckoutController = nil
        // A closed checkout clears the container from a task of its own, so let it run before the next test.
        try await Task.sleep(nanoseconds: 100_000_000)
        SDKSessionHelper.tearDown()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_presenterDismiss_whileTheFlowHoldsTheShopper_reportsTheDismissThenTheSuccess() async throws {
        try await presentInPresenterSheet(startHeldFlow())

        PrimerCheckoutPresenter.dismiss()
        try await waitUntil { self.callbacks == ["dismiss"] }
        try await Task.sleep(nanoseconds: 200_000_000)
        provider.answer(with: .success(paid))

        try await waitUntil { self.callbacks.count == 2 }
        XCTAssertEqual(callbacks, ["dismiss", "success"])
    }

    // The relay waits only while the flow holds the shopper, so a flow the backend cancels reports the dismissal.
    func test_modalClose_whileTheFlowHoldsTheShopper_thenTheBackendCancels_reportsTheDismissal() async throws {
        let sheet = try await showInModalSheet(startHeldFlow())

        sheet.close()
        closeWindow()
        try await Task.sleep(nanoseconds: 200_000_000)
        provider.answer(with: .failure(BackendDrivenCheckoutCancellation()))

        try await waitUntil { !self.outcomes.isEmpty }
        XCTAssertEqual(outcomes.count, 1)
        guard case .dismissed = outcomes.first else { return XCTFail("Expected the dismissal, got \(outcomes)") }
    }

    func test_presenterSwipe_whileTheFlowHoldsTheShopper_reportsTheDismissThenTheSuccess() async throws {
        try await presentInPresenterSheet(startHeldFlow())

        // UIKit reports the swipe once the sheet is gone.
        sheet?.close()
        presenter.handleInteractiveDismiss()
        try await waitUntil { self.callbacks == ["dismiss"] }
        try await Task.sleep(nanoseconds: 200_000_000)
        provider.answer(with: .success(paid))

        try await waitUntil { self.callbacks.count == 2 }
        XCTAssertEqual(callbacks, ["dismiss", "success"])
    }

    func test_modalClose_whileTheFlowHoldsTheShopper_reportsTheSuccess() async throws {
        let sheet = try await showInModalSheet(startHeldFlow())

        sheet.close()
        closeWindow()
        try await Task.sleep(nanoseconds: 200_000_000)
        provider.answer(with: .success(paid))

        try await waitUntil { !self.outcomes.isEmpty }
        XCTAssertEqual(outcomes.count, 1)
        guard case .success = outcomes.first else { return XCTFail("Expected the success, got \(outcomes)") }
    }

    // The payment ends while the sheet still closes, before any relay starts, so dismiss() itself owes it.
    func test_presenterDismiss_whileTheFlowHoldsTheShopper_thenItsSuccessBeforeTheSheetIsGone_reportsBoth() async throws {
        let settings = PrimerSettings(uiOptions: PrimerUIOptions(isSuccessScreenEnabled: false))
        try await presentInPresenterSheet(startHeldFlow(), settings: settings)
        sheet?.closesWhenTold = true

        PrimerCheckoutPresenter.dismiss()
        provider.answer(with: .success(paid))
        try await Task.sleep(nanoseconds: 300_000_000)
        sheet?.finishClosing()

        try await waitUntil { self.callbacks.count == 2 }
        XCTAssertEqual(callbacks.filter { $0 == "success" }.count, 1)
        XCTAssertEqual(callbacks.filter { $0 == "dismiss" }.count, 1)
    }

    func test_presenterDismiss_whileTheFlowHoldsTheShopper_thenAFailure_reportsTheDismissThenTheFailure() async throws {
        try await presentInPresenterSheet(startHeldFlow())

        PrimerCheckoutPresenter.dismiss()
        try await waitUntil { self.callbacks == ["dismiss"] }
        provider.answer(with: .success(declined))

        try await waitUntil { self.callbacks.count == 2 }
        XCTAssertEqual(callbacks, ["dismiss", "failure"])
    }

    func test_modalClose_whileTheFlowHoldsTheShopper_thenAFailure_reportsTheFailureOnce() async throws {
        let sheet = try await showInModalSheet(startHeldFlow())

        sheet.close()
        closeWindow()
        try await Task.sleep(nanoseconds: 200_000_000)
        provider.answer(with: .success(declined))

        try await waitUntil { !self.outcomes.isEmpty }
        XCTAssertEqual(outcomes.count, 1)
        guard case .failure = outcomes.first else { return XCTFail("Expected the failure, got \(outcomes)") }
    }

    // A pay request sent after the close would charge a shopper who already left.
    func test_modalClose_beforeThePayRequest_sendsNone() async throws {
        let sheet = try await showInModalSheet(startFlowBeforeItsPayRequest())

        sheet.close()
        closeWindow()
        try await Task.sleep(nanoseconds: 200_000_000)
        engine.open()
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertFalse(provider.isWaiting, "The closed checkout sent its pay request")
    }

    func test_presenterDismiss_beforeThePayRequest_sendsNoneAndReportsTheDismissOnly() async throws {
        try await presentInPresenterSheet(startFlowBeforeItsPayRequest())

        PrimerCheckoutPresenter.dismiss()
        try await waitUntil { self.callbacks == ["dismiss"] }
        engine.open()
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertFalse(provider.isWaiting, "The closed checkout sent its pay request")
        XCTAssertEqual(callbacks, ["dismiss"])
    }

    func test_sessionCancel_whileTheFlowHoldsTheShopper_reportsTheSuccessOnceAndKeepsTheClientToken() async throws {
        let session = try await makeSession(for: startHeldFlow(on: makeReadyScope()))

        session.cancel()
        XCTAssertEqual(AppState.current.clientToken, TestData.Tokens.valid, "The payment lost its client token")
        provider.answer(with: .success(paid))

        try await waitUntil { !self.outcomes.isEmpty }
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(outcomes.count, 1)
        guard case .success = outcomes.first else { return XCTFail("Expected the success, got \(outcomes)") }
    }

    // The shopper swiped the inline sheet away and opened another method, which a backend-driven payment does not block.
    func test_sessionCancel_whileAnotherMethodIsOpen_stillReportsTheHeldPayment() async throws {
        let scope = try await startHeldFlow(on: makeReadyScope())
        let session = try await makeSession(for: scope)
        scope.updateNavigationState(.paymentMethod(PrimerPaymentMethodType.paymentCard.rawValue))

        session.cancel()
        provider.answer(with: .success(paid))

        try await waitUntil { !self.outcomes.isEmpty }
        XCTAssertEqual(outcomes.count, 1)
        guard case .success = outcomes.first else { return XCTFail("Expected the success, got \(outcomes)") }
    }

    // The close stops the BLIK wait, but not the backend-driven payment behind it.
    func test_sessionCancel_whileABlikWaitCoversTheHeldFlow_reportsTheHeldPayment() async throws {
        let formRedirect = MockProcessFormRedirectPaymentInteractor()
        formRedirect.shouldCallOnPollingStarted = true
        formRedirect.shouldHold = true
        defer { formRedirect.release() }
        let scope = try await startHeldFlow(on: makeReadyScope())
        let session = try await makeSession(for: scope)
        let blik = FormRedirectTestData.Constants.blikPaymentMethodType
        let method = DefaultFormRedirectScope(paymentMethodType: blik, checkoutScope: scope, processPaymentInteractor: formRedirect)
        scope.paymentMethodScopeCache[blik] = method
        scope.updateNavigationState(.paymentMethod(blik))
        method.updateField(.otpCode, value: FormRedirectTestData.Constants.validBlikCode)
        method.submit()
        try await waitUntil { scope.isPayingElsewhere }
        // A session setup that an earlier test left behind can clear the shared token during the wait.
        AppState.current.clientToken = TestData.Tokens.valid

        session.cancel()
        XCTAssertEqual(AppState.current.clientToken, TestData.Tokens.valid, "The payment lost its client token")
        provider.answer(with: .success(paid))

        try await waitUntil { !self.outcomes.isEmpty }
        XCTAssertEqual(outcomes.count, 1)
        guard case .success = outcomes.first else { return XCTFail("Expected the success, got \(outcomes)") }
    }

    // A late answer would pay by card too, after the shopper left.
    func test_sessionCancel_whileTheMerchantDecidesOnACard_dropsThatDecision() async throws {
        let scope = try await startHeldFlow(on: makeReadyScope())
        let session = try await makeSession(for: scope)
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        scope.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
        let card = Task { try await scope.invokeBeforePaymentCreate(paymentMethodType: PrimerPaymentMethodType.paymentCard.rawValue) }
        try await waitUntil { decide != nil }

        session.cancel()
        decide?(.continuePaymentCreation())

        let gate = await card.result
        XCTAssertThrowsError(try gate.get(), "The cancelled session let the card payment through") { XCTAssertTrue($0 is CancellationError) }
    }

    func test_sessionCancel_thenTheSessionIsReleased_stillReportsTheSuccess() async throws {
        var session: PrimerCheckoutSession? = try await makeSession(for: startHeldFlow(on: makeReadyScope()))
        weak var released = session

        // As when the view that owns the session goes.
        session?.cancel()
        observation?.cancel()
        session = nil
        try await waitUntil { released == nil }
        XCTAssertNil(released)
        provider.answer(with: .success(paid))

        try await waitUntil { !self.outcomes.isEmpty }
        guard case .success = outcomes.first else { return XCTFail("Expected the success, got \(outcomes)") }
    }

    func test_sessionCancel_afterACardFailedInFrontOfTheHeldFlow_reportsTheFailureOnceThenTheSuccess() async throws {
        let scope = try await startHeldFlow(on: makeReadyScope())
        let session = try await makeSession(for: scope)
        scope.handlePaymentError(.unknown(message: "The card was declined"))
        try await waitUntil { !self.outcomes.isEmpty }

        session.cancel()
        try await Task.sleep(nanoseconds: 200_000_000)
        provider.answer(with: .success(paid))

        try await waitUntil { self.outcomes.count == 2 }
        XCTAssertEqual(outcomes.count, 2)
        guard case .failure = outcomes.first, case .success = outcomes.last else {
            return XCTFail("Expected the failure, then the success, got \(outcomes)")
        }
    }

    func test_selectionCancel_whileTheFlowHoldsTheShopper_isIgnored() async throws {
        let scope = try await startHeldFlow(on: makeReadyScope())
        let session = try await makeSession(for: scope)

        session.selection?.cancel()
        XCTAssertNotEqual(scope.navigationState, .dismissed)
        provider.answer(with: .success(paid))

        try await waitUntil { !self.outcomes.isEmpty }
        XCTAssertEqual(outcomes.count, 1)
        guard case .success = outcomes.first else { return XCTFail("Expected the success, got \(outcomes)") }
    }

    func test_sessionCancel_beforeThePayRequest_sendsNoneAndClearsTheClientToken() async throws {
        let scope = try await startFlowBeforeItsPayRequest(on: makeReadyScope())
        let session = try await makeSession(for: scope)

        session.cancel()
        XCTAssertNil(AppState.current.clientToken)
        XCTAssertEqual(scope.navigationState, .dismissed)
        engine.open()
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertFalse(provider.isWaiting, "The cancelled session sent its pay request")
        XCTAssertTrue(outcomes.isEmpty, "Reported \(outcomes)")
    }

    func test_sessionRefresh_whileTheFlowHoldsTheShopper_keepsItsScope() async throws {
        let scope = try await startHeldFlow(on: makeReadyScope())
        let session = try await makeSession(for: scope)

        await session.refresh()

        XCTAssertNotNil(scope.paymentMethodScopeCache[config.type])
        session.cancel()
    }

    // MARK: - The pay answer needs a screen that no view can show

    func test_modalClose_thenThePayAnswerNeedsAScreen_reportsTheDismissalAndRunsNoAction() async throws {
        let sheet = try await showInModalSheet(startHeldFlow())

        sheet.close()
        closeWindow()
        try await Task.sleep(nanoseconds: 200_000_000)
        provider.answer(with: .success(screen))

        try await waitUntil { !self.outcomes.isEmpty }
        XCTAssertEqual(outcomes, [.dismissed])
        XCTAssertEqual(actionCount, 0, "The closed checkout went on to the step's action")
    }

    func test_sessionCancel_thenThePayAnswerNeedsAScreen_reportsTheDismissal() async throws {
        let session = try await makeSession(for: startHeldFlow(on: makeReadyScope()))

        session.cancel()
        provider.answer(with: .success(screen))

        try await waitUntil { !self.outcomes.isEmpty }
        XCTAssertEqual(outcomes, [.dismissed])
        XCTAssertEqual(actionCount, 0)
    }

    func test_sessionCancel_whileTheScreenWaitsForItsView_reportsTheDismissal() async throws {
        let scope = try await startHeldFlow(on: makeReadyScope())
        let session = try await makeSession(for: scope)
        try await waitForTheScreen(on: scope)

        session.cancel()

        try await waitUntil { !self.outcomes.isEmpty }
        XCTAssertEqual(outcomes, [.dismissed])
        XCTAssertEqual(actionCount, 0)
    }

    func test_inlineSwipe_thenThePayAnswerNeedsAScreen_endsTheRunAndSelectionCancelWorksAgain() async throws {
        let scope = try await startHeldFlow(on: makeReadyScope(), presentationContext: .fromPaymentSelection)
        let session = try await makeSession(for: scope)

        InlineFlowHost(scope: scope).handleSheetDismiss()
        XCTAssertTrue(scope.outlivesClose)
        provider.answer(with: .success(screen))

        try await waitUntil { !scope.outlivesClose }
        XCTAssertFalse(scope.outlivesClose, "The run still waits for a screen nobody can show")
        XCTAssertTrue(outcomes.isEmpty, "Reported \(outcomes) while the merchant's page is still open")
        XCTAssertEqual(actionCount, 0)

        session.selection?.cancel()
        try await waitUntil { !self.outcomes.isEmpty }
        XCTAssertEqual(outcomes, [.dismissed])
    }

    func test_inlineSwipe_whileTheScreenWaitsForItsView_endsTheRun() async throws {
        let scope = try await startHeldFlow(on: makeReadyScope(), presentationContext: .fromPaymentSelection)
        try await waitForTheScreen(on: scope)

        InlineFlowHost(scope: scope).handleSheetDismiss()

        try await waitUntil { !scope.outlivesClose }
        XCTAssertFalse(scope.outlivesClose)
        XCTAssertEqual(actionCount, 0)
    }

    // The shopper came back to the method, so its sheet shows the screen and the payment goes on.
    func test_inlineSwipe_thenTheMethodIsOpenedAgain_showsTheScreenThePayAnswerNeeds() async throws {
        let scope = try await startHeldFlow(on: makeReadyScope(), presentationContext: .fromPaymentSelection)
        InlineFlowHost(scope: scope).handleSheetDismiss()

        scope.handlePaymentMethodSelection(InternalPaymentMethod(id: "mock_bdc_id", type: config.type, name: "Mock BDC"))
        try await waitForTheScreen(on: scope)
        try backendDrivenScope(on: scope).schemaDidAppear()

        try await waitUntil { self.actionCount == 1 }
        XCTAssertEqual(actionCount, 1)
        XCTAssertTrue(scope.outlivesClose)
    }

    // MARK: - The run ends while another payment or method has the screen

    func test_swipedRunIsCancelled_whileACardPays_keepsThePaymentLocked() async throws {
        let scope = try await startSwipedFlowBehindACardPayment()

        try await endTheRun(on: scope, with: .failure(BackendDrivenCheckoutCancellation()))

        XCTAssertEqual(scope.navigationState, .processing)
        XCTAssertTrue(scope.isPaymentInProgress, "Another payment could start while the card still pays")
    }

    func test_swipedRunIsDeclined_whileACardPays_reportsTheFailureOnceAndKeepsThePaymentLocked() async throws {
        let scope = try await startSwipedFlowBehindACardPayment()
        _ = try await makeSession(for: scope)

        try await endTheRun(on: scope, with: .success(declined))
        try await waitUntil { !self.outcomes.isEmpty }

        XCTAssertEqual(outcomes.count, 1)
        guard case .failure = outcomes.first else { return XCTFail("Expected the failure, got \(outcomes)") }
        XCTAssertEqual(scope.navigationState, .processing)
        XCTAssertTrue(scope.isPaymentInProgress)
    }

    // The embedded card form has no screen of its own, so navigation stays on the list while the merchant decides.
    func test_swipedRunIsDeclined_whileTheMerchantDecidesOnACard_reportsTheFailureOnceAndKeepsThatDecision() async throws {
        let scope = try await startHeldFlow(on: makeReadyScope(), presentationContext: .fromPaymentSelection)
        InlineFlowHost(scope: scope).handleSheetDismiss()
        _ = try await makeSession(for: scope)
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        scope.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
        let card = Task { try await scope.invokeBeforePaymentCreate(paymentMethodType: PrimerPaymentMethodType.paymentCard.rawValue) }
        try await waitUntil { decide != nil }

        try await endTheRun(on: scope, with: .success(declined))
        try await waitUntil { !self.outcomes.isEmpty }
        decide?(.continuePaymentCreation())

        let gate = await card.result
        XCTAssertNoThrow(try gate.get(), "The declined run dropped the merchant's decision")
        XCTAssertEqual(scope.navigationState, .paymentMethodSelection)
        XCTAssertEqual(outcomes.count, 1)
        guard case .failure = outcomes.first else { return XCTFail("Expected the failure, got \(outcomes)") }
    }

    func test_swipedRunIsDeclined_afterACardPaid_keepsTheSuccessScreen() async throws {
        let scope = try await startSwipedFlowBehindACardPayment()
        let result = PaymentResult(paymentId: "card", status: .success)
        scope.handlePaymentSuccess(result)

        try await endTheRun(on: scope, with: .success(declined))

        XCTAssertEqual(scope.navigationState, .success(result))
    }

    // The refusal of the left run came back as a shopper's cancel, which closed the sheet of the method the merchant decides on.
    func test_swipedRunReachesItsGate_whileTheMerchantDecidesOnAnotherMethod_keepsThatDecision() async throws {
        let blik = PrimerPaymentMethodType.adyenBlik.rawValue
        let scope = try await startFlowBeforeItsPayRequest(on: makeReadyScope(), presentationContext: .fromPaymentSelection)
        InlineFlowHost(scope: scope).handleSheetDismiss()
        scope.updateNavigationState(.paymentMethod(blik))
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        scope.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
        let payment = Task { try await scope.invokeBeforePaymentCreate(paymentMethodType: blik) }
        try await waitUntil { decide != nil }

        engine.open()
        try await waitForTheRunToEnd(on: scope)
        decide?(.continuePaymentCreation())

        let gate = await payment.result
        XCTAssertNoThrow(try gate.get(), "The left run dropped the merchant's decision")
        XCTAssertEqual(scope.navigationState, .paymentMethod(blik))
        XCTAssertFalse(provider.isWaiting, "The refused run sent its pay request")
    }

    // With one method the run's cancel closes the checkout, but the shopper only swiped its sheet away.
    func test_swipedRunOfALoneMethodIsCancelled_keepsTheCheckoutOpen() async throws {
        let scope = try await startHeldFlow(on: makeReadyScope())
        InlineFlowHost(scope: scope).handleSheetDismiss()

        try await endTheRun(on: scope, with: .failure(BackendDrivenCheckoutCancellation()))

        XCTAssertEqual(scope.navigationState, .paymentMethodSelection)
        XCTAssertNotEqual(scope.currentState, .dismissed)
    }

    func test_sessionCancel_whileAnotherMethodIsOpen_thenTheRunIsCancelled_reportsTheDismissal() async throws {
        let scope = try await startHeldFlow(on: makeReadyScope(), presentationContext: .fromPaymentSelection)
        let session = try await makeSession(for: scope)
        scope.updateNavigationState(.paymentMethod(PrimerPaymentMethodType.paymentCard.rawValue))

        session.cancel()
        provider.answer(with: .failure(BackendDrivenCheckoutCancellation()))

        try await waitUntil { !self.outcomes.isEmpty }
        XCTAssertEqual(outcomes, [.dismissed])
    }

    func test_sessionCancel_whileACardPays_thenTheRunIsCancelled_reportsOnlyTheCardsSuccess() async throws {
        let scope = try await startSwipedFlowBehindACardPayment()
        let session = try await makeSession(for: scope)

        session.cancel()
        try await endTheRun(on: scope, with: .failure(BackendDrivenCheckoutCancellation()))
        scope.handlePaymentSuccess(PaymentResult(paymentId: "card", status: .success))

        try await waitUntil { !self.outcomes.isEmpty }
        XCTAssertEqual(outcomes.count, 1)
        guard case .success = outcomes.first else { return XCTFail("Expected the success, got \(outcomes)") }
    }

    func test_sessionCancel_whileACardPays_thenTheRunIsDeclined_reportsTheFailureThenTheCardsSuccess() async throws {
        let scope = try await startSwipedFlowBehindACardPayment()
        let session = try await makeSession(for: scope)

        session.cancel()
        try await endTheRun(on: scope, with: .success(declined))
        try await waitUntil { self.outcomes.count == 1 }
        scope.handlePaymentSuccess(PaymentResult(paymentId: "card", status: .success))

        try await waitUntil { self.outcomes.count == 2 }
        XCTAssertEqual(outcomes.count, 2)
        guard case .failure = outcomes.first, case .success = outcomes.last else {
            return XCTFail("Expected the failure, then the success, got \(outcomes)")
        }
    }

    func test_sessionCancel_whileABlikWaitCoversTheHeldFlow_thenTheRunIsCancelled_reportsTheDismissal() async throws {
        try await cancelTheSessionDuringABlikWait(thenAnswerTheHeldFlowWith: .failure(BackendDrivenCheckoutCancellation()))

        XCTAssertEqual(outcomes, [.dismissed])
    }

    func test_sessionCancel_whileABlikWaitCoversTheHeldFlow_thenThePayAnswerNeedsAScreen_reportsTheDismissal() async throws {
        try await cancelTheSessionDuringABlikWait(thenAnswerTheHeldFlowWith: .success(screen))

        XCTAssertEqual(outcomes, [.dismissed])
        XCTAssertEqual(actionCount, 0)
    }

    // MARK: - Helpers

    /// The close stops the BLIK wait, so only the backend-driven payment behind it still owes the app an outcome.
    private func cancelTheSessionDuringABlikWait(thenAnswerTheHeldFlowWith answer: Result<ClientInstruction, Error>) async throws {
        let blik = FormRedirectTestData.Constants.blikPaymentMethodType
        let formRedirect = MockProcessFormRedirectPaymentInteractor()
        formRedirect.shouldCallOnPollingStarted = true
        formRedirect.shouldHold = true
        formRedirect.executeResult = .failure(PrimerError.cancelled(paymentMethodType: blik))
        defer { formRedirect.release() }
        let scope = try await startHeldFlow(on: makeReadyScope(), presentationContext: .fromPaymentSelection)
        InlineFlowHost(scope: scope).handleSheetDismiss()
        let session = try await makeSession(for: scope)
        let method = DefaultFormRedirectScope(paymentMethodType: blik, checkoutScope: scope, processPaymentInteractor: formRedirect)
        scope.paymentMethodScopeCache[blik] = method
        scope.updateNavigationState(.paymentMethod(blik))
        method.updateField(.otpCode, value: FormRedirectTestData.Constants.validBlikCode)
        method.submit()
        _ = try await awaitValue(method.state, matching: { $0.status == .awaitingExternalCompletion })

        session.cancel()
        formRedirect.release()
        try await waitUntil { !scope.isPaymentInProgress }
        XCTAssertFalse(scope.isPaymentInProgress, "The stopped wait still counts as a payment")
        XCTAssertTrue(outcomes.isEmpty, "Reported \(outcomes) while the held payment runs")
        try await endTheRun(on: scope, with: answer)

        try await waitUntil { !self.outcomes.isEmpty }
    }

    /// The shopper swiped the inline sheet of a held flow away and then paid by card.
    private func startSwipedFlowBehindACardPayment() async throws -> DefaultCheckoutScope {
        let scope = try await startHeldFlow(on: makeReadyScope(), presentationContext: .fromPaymentSelection)
        InlineFlowHost(scope: scope).handleSheetDismiss()
        scope.startProcessing(payingWith: nil)
        return scope
    }

    private func endTheRun(on scope: DefaultCheckoutScope, with answer: Result<ClientInstruction, Error>) async throws {
        provider.answer(with: answer)
        try await waitForTheRunToEnd(on: scope)
    }

    private func waitForTheRunToEnd(on scope: DefaultCheckoutScope) async throws {
        let backendDriven = try backendDrivenScope(on: scope)
        try await waitUntil { backendDriven.activeRun == nil }
        XCTAssertNil(backendDriven.activeRun, "The run did not end")
    }

    private func backendDrivenScope(on scope: DefaultCheckoutScope) throws -> DefaultBackendDrivenScope {
        try XCTUnwrap(scope.paymentMethodScopeCache[config.type] as? DefaultBackendDrivenScope)
    }

    /// Answers the pay request with a screen. No view shows it here, so the run waits for one.
    private func waitForTheScreen(on scope: DefaultCheckoutScope) async throws {
        let backendDriven = try backendDrivenScope(on: scope)
        provider.answer(with: .success(screen))
        try await waitUntil { backendDriven.internalState == .showingSchema }
        XCTAssertEqual(backendDriven.internalState, .showingSchema)
    }

    /// Draws a screen and then runs an action, in the order of the step orchestrator.
    private func makeStepOrchestrator() -> MockBDCStepOrchestrator {
        let steps = MockBDCStepOrchestrator()
        steps.onStart = { [weak self] in
            try await PrimerStepResolverRegistry.shared.resolve(SDUIPresentingResolver.stepType, data: .object([:]))
            self?.actionCount += 1
        }
        return steps
    }

    /// A session that observes `scope` as `start()` does.
    private func makeSession(for scope: DefaultCheckoutScope) async throws -> PrimerCheckoutSession {
        let session = PrimerCheckoutSession(clientToken: TestData.Tokens.valid)
        session.initializer = CheckoutSDKInitializer(
            clientToken: TestData.Tokens.valid,
            primerSettings: PrimerSettings(),
            navigator: scope.checkoutNavigator,
            presentationContext: .fromPaymentSelection
        )
        session.setCompletionHandler { [weak self] in self?.outcomes.append($0) }
        AppState.current.clientToken = TestData.Tokens.valid
        observation = Task { await session.observeCheckoutState(scope) }
        try await waitUntil { session.phase == .ready }
        return session
    }

    /// A checkout whose backend-driven flow still loads its engine, so the pay request comes after `engine` opens.
    private func startFlowBeforeItsPayRequest(
        on readyScope: DefaultCheckoutScope? = nil,
        presentationContext: PresentationContext = .direct
    ) async throws -> DefaultCheckoutScope {
        engine.close()
        let scope = try await startFlow(on: readyScope, presentationContext: presentationContext)
        try await waitUntil { self.engine.isWaiting }
        return scope
    }

    /// A checkout whose backend-driven flow sent its pay request and waits for the answer, holding the shopper.
    private func startHeldFlow(
        on readyScope: DefaultCheckoutScope? = nil,
        presentationContext: PresentationContext = .direct
    ) async throws -> DefaultCheckoutScope {
        let scope = try await startFlow(on: readyScope, presentationContext: presentationContext)
        try await waitUntil { self.provider.isWaiting }
        return scope
    }

    /// A scope in `.ready`, as a session needs it; without a container a scope reports a failure at once.
    private func makeReadyScope() async throws -> DefaultCheckoutScope {
        let scope = try await ContainerTestHelpers.createReadyCheckoutScope()
        SDKSessionHelper.setUp(withPaymentMethods: [config])
        return scope
    }

    private func startFlow(
        on readyScope: DefaultCheckoutScope?,
        presentationContext: PresentationContext = .direct
    ) async throws -> DefaultCheckoutScope {
        let scope = readyScope ?? DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator())
        )
        try await withTimeout(3.0) {
            while scope.navigationState == .loading { await Task.yield() }
        }
        let steps = makeStepOrchestrator()
        let backendDriven = DefaultBackendDrivenScope(
            paymentMethodType: config.type,
            checkoutScope: scope,
            presentationContext: presentationContext,
            makeFlow: { [provider, engine] config in
                BackendDrivenCheckoutFlow(
                    config: config,
                    makeOrchestrator: { _ in
                        await engine.load()
                        return await BackendDrivenCheckoutOrchestrator(stepOrchestrator: steps)
                    },
                    makeInstructionProvider: { _ in provider }
                )
            }
        )
        scope.availablePaymentMethods = [InternalPaymentMethod(id: "mock_bdc_id", type: config.type, name: "Mock BDC")]
        scope.paymentMethodScopeCache[config.type] = backendDriven
        scope.updateNavigationState(.paymentMethod(config.type))
        backendDriven.start()
        return scope
    }

    /// Presents the checkout as `presentCheckout` does.
    private func presentInPresenterSheet(_ scope: DefaultCheckoutScope, settings: PrimerSettings = PrimerSettings()) async throws {
        let navigator = scope.checkoutNavigator
        let checkout = makeCheckout(scope, settings: settings, onCompletion: presenter.onCompletion(for: navigator, settings: settings))
        let sheet = PresenterSheet(content: PrimerSwiftUIBridgeViewController(swiftUIView: checkout))
        self.sheet = sheet
        presenter.hasDeliveredResult = false
        presenter.activeNavigator = navigator
        presenter.activeCheckoutController = sheet
        try await Task.sleep(nanoseconds: 300_000_000)
        callbacks = []
    }

    /// Shows the checkout in a sheet the app keeps, as SwiftUI's `.sheet` does.
    private func showInModalSheet(_ scope: DefaultCheckoutScope) async throws -> ClosingSheet {
        let checkout = makeCheckout(scope) { [weak self] in self?.outcomes.append($0) }
        let sheet = ClosingSheet(content: UIHostingController(rootView: checkout))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = sheet
        window.isHidden = false
        self.window = window
        try await Task.sleep(nanoseconds: 300_000_000)
        outcomes = []
        return sheet
    }

    private func closeWindow() {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
    }

    private func makeCheckout(
        _ scope: DefaultCheckoutScope,
        settings: PrimerSettings = PrimerSettings(),
        onCompletion: @escaping (PrimerCheckoutState) -> Void
    ) -> InternalCheckout {
        InternalCheckout(
            clientToken: TestData.Tokens.valid,
            settings: settings,
            theme: PrimerCheckoutTheme(),
            navigator: scope.checkoutNavigator,
            presentationContext: .direct,
            integrationType: .uiKit,
            handlers: CheckoutHandlers(onBeforePaymentCreate: nil, onShippingAddressChange: nil, onShippingOptionChange: nil),
            onCompletion: onCompletion,
            checkoutScope: scope
        )
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(2)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

/// Holds the pay request until the test answers it, as the backend does while a payment is created.
private final class HeldPayInstructionProvider: ClientInstructionProvider {
    private var pending: CheckedContinuation<ClientInstruction, Error>?
    var isWaiting: Bool { pending != nil }

    func fetchPayInstruction() async throws -> ClientInstruction {
        try await withCheckedThrowingContinuation { pending = $0 }
    }

    func fetchPayInstruction(paymentInstrumentTokenId: String) async throws -> ClientInstruction {
        try await fetchPayInstruction()
    }

    func fetchSetupFlow() async throws -> SetupFlow { throw CancellationError() }

    func fetchSetupState(setupId: String, fingerprint: String?) async throws -> SetupState { throw CancellationError() }

    func fetchNextInstruction() async throws -> ClientInstruction { try await fetchPayInstruction() }

    func answer(with result: Result<ClientInstruction, Error>) {
        pending?.resume(with: result)
        pending = nil
    }
}

/// Holds a flow while it loads its engine, before it may send anything.
@MainActor
private final class EngineGate {
    private var isOpen = true
    private var pending: CheckedContinuation<Void, Never>?
    var isWaiting: Bool { pending != nil }

    func close() { isOpen = false }

    func open() {
        isOpen = true
        pending?.resume()
        pending = nil
    }

    func load() async {
        guard !isOpen else { return }
        await withCheckedContinuation { pending = $0 }
    }
}

/// The presenter's sheet, shown as a window's root. Dismissing it takes it off screen, as UIKit does when a sheet closes.
private final class PresenterSheet: UIViewController {
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    private var isClosed = false

    init(content: UIViewController) {
        super.init(nibName: nil, bundle: nil)
        addChild(content)
        view.addSubview(content.view)
        content.view.frame = view.bounds
        content.didMove(toParent: self)
        window.rootViewController = self
        window.isHidden = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// When set, a dismissal waits for `finishClosing()`, as the close animation does.
    var closesWhenTold = false
    private var closeCompletion: (() -> Void)?

    override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        // The window dismisses its old root's presentations too, when it lets it go.
        guard !isClosed else { return super.dismiss(animated: flag, completion: completion) }
        guard !closesWhenTold else { return closeCompletion = closeCompletion ?? completion }
        close()
        completion?()
    }

    func finishClosing() {
        close()
        closeCompletion?()
        closeCompletion = nil
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        window.isHidden = true
        window.rootViewController = nil
        for child in children {
            child.willMove(toParent: nil)
            child.view.removeFromSuperview()
            child.removeFromParent()
        }
    }
}
