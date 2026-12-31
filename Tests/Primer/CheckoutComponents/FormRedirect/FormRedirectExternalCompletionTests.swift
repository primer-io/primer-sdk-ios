//
//  FormRedirectExternalCompletionTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// While BLIK, MB WAY or OVO waits for the shopper to approve in the method's app, the shopper can leave that wait.
@available(iOS 15.0, *)
@MainActor
final class FormRedirectExternalCompletionTests: XCTestCase {

    private typealias Constants = FormRedirectTestData.Constants

    private var interactor: MockProcessFormRedirectPaymentInteractor!
    private var checkoutScope: DefaultCheckoutScope!

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        interactor = MockProcessFormRedirectPaymentInteractor()
        interactor.shouldCallOnPollingStarted = true
        interactor.shouldHold = true
        checkoutScope = try await makeCheckoutScope()
    }

    override func tearDown() async throws {
        PrimerCheckoutPresenter.shared.activeNavigator = nil
        interactor.release()
        interactor = nil
        checkoutScope = nil
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_cancel_whilePolling_theStoppedPollDoesNotUndoTheNextPick() async throws {
        // Given
        let scope = try await startBlikWait(in: checkoutScope, interactor: interactor)
        scope.cancel()
        let nextPick = CheckoutNavigationState.paymentMethod(Constants.mbwayPaymentMethodType)
        checkoutScope.updateNavigationState(nextPick)

        // When - the stopped poll ends with a cancel, as the real polling module does
        try await endStoppedPoll(of: scope)

        // Then
        XCTAssertEqual(checkoutScope.navigationState, nextPick)
    }

    func test_presenter_whileTheShopperApprovesInTheirApp_allowsTheSwipe() async throws {
        // Given
        _ = try await startBlikWait(in: checkoutScope, interactor: interactor)

        // When
        PrimerCheckoutPresenter.shared.activeNavigator = checkoutScope.checkoutNavigator

        // Then
        XCTAssertTrue(PrimerCheckoutPresenter.shared.allowsInteractiveDismiss)
    }

    func test_presenter_whileTheShopperApproves_withoutGestures_refusesTheSwipe() async throws {
        for dismissalMechanism: [DismissalMechanism] in [[.closeButton], []] {
            // Given
            let checkoutScope = try await makeCheckoutScope(dismissalMechanism)
            _ = try await startBlikWait(in: checkoutScope, interactor: interactor)

            // When
            PrimerCheckoutPresenter.shared.activeNavigator = checkoutScope.checkoutNavigator

            // Then
            XCTAssertFalse(PrimerCheckoutPresenter.shared.allowsInteractiveDismiss, "\(dismissalMechanism)")
        }
    }

    func test_endExternalCompletionWait_withoutGestures_stillStopsTheWait() async throws {
        for dismissalMechanism: [DismissalMechanism] in [[.closeButton], []] {
            // Given - the close button and a closed container end the wait through the checkout scope
            let checkoutScope = try await makeCheckoutScope(dismissalMechanism)
            _ = try await startBlikWait(in: checkoutScope, interactor: interactor)

            // When
            let endedWait = checkoutScope.endExternalCompletionWait()

            // Then
            XCTAssertTrue(endedWait, "\(dismissalMechanism)")
        }
    }

    func test_presenter_beforeTheWait_refusesTheSwipe() async throws {
        // Given - the payment is created, and polling has not started
        interactor.shouldCallOnPollingStarted = false
        _ = try await startBlikWait(in: checkoutScope, interactor: interactor)

        // When
        PrimerCheckoutPresenter.shared.activeNavigator = checkoutScope.checkoutNavigator

        // Then
        XCTAssertEqual(checkoutScope.navigationState, .processing)
        XCTAssertFalse(PrimerCheckoutPresenter.shared.allowsInteractiveDismiss)
    }

    func test_presenter_afterTheWaitEnds_refusesTheSwipeOnTheNextPayment() async throws {
        // Given - the wait ends in a payment, then another payment starts
        _ = try await startBlikWait(in: checkoutScope, interactor: interactor)
        interactor.release()
        _ = try await awaitValue(checkoutScope.state, matching: { if case .success = $0 { true } else { false } })
        checkoutScope.updateNavigationState(.processing)

        // When
        PrimerCheckoutPresenter.shared.activeNavigator = checkoutScope.checkoutNavigator

        // Then
        XCTAssertFalse(PrimerCheckoutPresenter.shared.allowsInteractiveDismiss)
    }

    // A swipe of the inline sheet and a closed modal both end the wait through the checkout scope.

    func test_endExternalCompletionWait_whileWaiting_stopsPollingAndLeavesTheNavigationToTheHost() async throws {
        // Given
        let scope = try await startBlikWait(in: checkoutScope, interactor: interactor)

        // When
        let endedWait = checkoutScope.endExternalCompletionWait()
        try await endStoppedPoll(of: scope)

        // Then
        XCTAssertTrue(endedWait)
        XCTAssertEqual(interactor.cancelPollingCallCount, 1)
        XCTAssertEqual(checkoutScope.navigationState, .processing)
        let status = try await awaitFirst(scope.state).status
        XCTAssertEqual(status, .ready)
    }

    // The wait stays on the processing route, which alone would keep the method and its polling.
    func test_inlineSheetSwipe_whileWaiting_stopsPollingAndReturnsToTheList() async throws {
        // Given
        let scope = try await startBlikWait(in: checkoutScope, interactor: interactor)

        // When
        InlineFlowHost(scope: checkoutScope).handleSheetDismiss()
        try await endStoppedPoll(of: scope)

        // Then
        XCTAssertEqual(interactor.cancelPollingCallCount, 1)
        XCTAssertEqual(checkoutScope.navigationState, .paymentMethodSelection)
    }

    func test_endExternalCompletionWait_beforeTheWait_leavesThePaymentRunning() async throws {
        // Given
        interactor.shouldCallOnPollingStarted = false
        _ = try await startBlikWait(in: checkoutScope, interactor: interactor)

        // When
        let endedWait = checkoutScope.endExternalCompletionWait()

        // Then
        XCTAssertFalse(endedWait)
        XCTAssertEqual(interactor.cancelPollingCallCount, 0)
    }

    func test_endExternalCompletionWait_whileTheLastPollIsInFlight_doesNotResumeThePayment() async throws {
        // Given
        _ = try await startBlikWait(in: checkoutScope, interactor: interactor)
        _ = checkoutScope.endExternalCompletionWait()

        // When - a poll sent before the wait ended reports the approval, as the real polling module still does
        interactor.release()
        // why: asserting that no outcome lands, so give the run time to end
        try await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertEqual(checkoutScope.navigationState, .processing)
    }

    func test_resumeAfterThePollCompletes_cannotBeSwipedAwayOrStopped() async throws {
        // Given
        _ = try await startResume()

        // When
        PrimerCheckoutPresenter.shared.activeNavigator = checkoutScope.checkoutNavigator

        // Then
        XCTAssertFalse(PrimerCheckoutPresenter.shared.allowsInteractiveDismiss)
        XCTAssertFalse(checkoutScope.endExternalCompletionWait())
        try await releaseResume()
        _ = try await awaitValue(checkoutScope.state, matching: { if case .success = $0 { true } else { false } })
    }

    // A swipe that lands before the lock comes back must not let a second payment start while the resume runs.
    func test_resume_countsAsAPaymentInProgressUntilItsOutcome() async throws {
        // Given
        _ = try await startResume()

        // When - the inline sheet's swipe takes the checkout off the processing route
        checkoutScope.updateNavigationState(.paymentMethodSelection)

        // Then
        XCTAssertTrue(checkoutScope.isCompletingPayment)
        XCTAssertTrue(checkoutScope.isPaymentInProgress)
        try await releaseResume()
        _ = try await awaitValue(checkoutScope.state, matching: { if case .success = $0 { true } else { false } })
        XCTAssertFalse(checkoutScope.isCompletingPayment)
    }

    func test_cancel_whileTheResumeRuns_leavesThePaymentRunning() async throws {
        // Given - the pending screen's close button is tapped as that screen goes away
        let scope = try await startResume()

        // When
        scope.cancel()

        // Then
        XCTAssertEqual(checkoutScope.navigationState, .processing)
        try await releaseResume()
        _ = try await awaitValue(checkoutScope.state, matching: { if case .success = $0 { true } else { false } })
    }

    // A close starts with the swipe, while the hooks that end the wait run only once the close has finished.

    func test_aCloseThatStartsDuringTheWait_holdsAPollThatCompletes_andTheFinishedCloseResumesNothing() async throws {
        // Given
        let scope = try await startBlikWait(in: checkoutScope, interactor: interactor)
        checkoutScope.holdExternalCompletionWait(true)

        // When - the shopper approves in their app during the close animation, then the close finishes
        interactor.release()
        // why: asserting that the payment does not resume, so give the run time to reach the resume
        try await Task.sleep(nanoseconds: 100_000_000)
        let endedWait = checkoutScope.endExternalCompletionWait()
        try await Task.sleep(nanoseconds: 100_000_000)

        // Then
        XCTAssertTrue(endedWait, "The finished close found no wait, so the modal reports nothing")
        XCTAssertEqual(checkoutScope.navigationState, .processing, "The payment resumed although the checkout closed")
        let status = try await awaitFirst(scope.state).status
        XCTAssertEqual(status, .ready)
    }

    func test_aCloseTheShopperDragsBack_resumesTheHeldPayment() async throws {
        // Given
        let scope = try await startBlikWait(in: checkoutScope, interactor: interactor)
        checkoutScope.holdExternalCompletionWait(true)
        interactor.release()
        try await Task.sleep(nanoseconds: 100_000_000)
        let heldStatus = try await awaitFirst(scope.state).status
        XCTAssertEqual(heldStatus, .awaitingExternalCompletion, "The payment resumed while the close was under way")

        // When
        checkoutScope.holdExternalCompletionWait(false)

        // Then
        _ = try await awaitValue(checkoutScope.state, matching: { if case .success = $0 { true } else { false } })
    }

    func test_aHoldFromAWaitThatFailed_doesNotHoldTheRetry() async throws {
        // Given - a close starts during the wait, and the payment fails before the close ends
        let scope = try await startBlikWait(in: checkoutScope, interactor: interactor)
        checkoutScope.holdExternalCompletionWait(true)
        try await failThePayment()

        // When
        try await retryUntilThePollCompletes(scope)

        // Then
        _ = try await awaitValue(checkoutScope.state, matching: { if case .success = $0 { true } else { false } })
    }

    func test_aHoldFromTheErrorScreen_doesNotHoldTheRetry() async throws {
        // Given - the payment fails, and a close starts on the error screen
        let scope = try await startBlikWait(in: checkoutScope, interactor: interactor)
        try await failThePayment()
        checkoutScope.holdExternalCompletionWait(true)

        // When
        try await retryUntilThePollCompletes(scope)

        // Then
        _ = try await awaitValue(checkoutScope.state, matching: { if case .success = $0 { true } else { false } })
    }

    // MARK: - Helpers

    private func failThePayment() async throws {
        interactor.executeResult = .failure(PrimerError.unknown(message: "Payment failed"))
        interactor.release()
        _ = try await awaitValue(checkoutScope.state, matching: { if case .failure = $0 { true } else { false } })
        // why: the run clears its task just after it reports the failure
        try await Task.sleep(nanoseconds: 100_000_000)
    }

    /// Pays again from the error screen and lets the new wait's poll report the approval.
    private func retryUntilThePollCompletes(_ scope: DefaultFormRedirectScope) async throws {
        interactor.executeResult = .success(FormRedirectTestData.successPaymentResult)
        scope.submit()
        try await withTimeout(2.0) { [self] in
            while !interactor.isHolding { await Task.yield() }
        }
        interactor.release()
    }

    /// Pays with BLIK and lets the poll report the approval, so the payment resumes and holds until `releaseResume()`.
    private func startResume() async throws -> DefaultFormRedirectScope {
        interactor.shouldHoldResume = true
        let scope = try await startBlikWait(in: checkoutScope, interactor: interactor)
        interactor.release()
        _ = try await awaitValue(scope.state, matching: { $0.status == .submitting })
        return scope
    }

    /// The run reaches its hold for the resume a moment after the status changes.
    private func releaseResume() async throws {
        try await withTimeout(2.0) { [self] in
            while !interactor.isHolding { await Task.yield() }
        }
        interactor.release()
    }

    /// The scope's own setup ends in `.failure` without a container, so it settles before a test navigates.
    private func makeCheckoutScope(_ dismissalMechanism: [DismissalMechanism] = [.gestures]) async throws -> DefaultCheckoutScope {
        let settings = PrimerSettings(uiOptions: PrimerUIOptions(dismissalMechanism: dismissalMechanism))
        let scope = DefaultCheckoutScope(clientToken: TestData.Tokens.valid, settings: settings, navigator: CheckoutNavigator())
        let settled = Date().addingTimeInterval(10)
        while scope.navigationState == .loading, Date() < settled {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        return scope
    }

    private func endStoppedPoll(of scope: DefaultFormRedirectScope) async throws {
        interactor.executeResult = .failure(PrimerError.cancelled(paymentMethodType: scope.paymentMethodType))
        interactor.release()
        // why: asserting that nothing navigates, so give the ended run time to land
        try await Task.sleep(nanoseconds: 100_000_000)
    }
}

@available(iOS 15.0, *)
extension XCTestCase {
    /// Pays with BLIK in `checkoutScope` and returns once the interactor runs, or once polling starts when the
    /// interactor reports it.
    @MainActor
    func startBlikWait(
        in checkoutScope: DefaultCheckoutScope,
        interactor: MockProcessFormRedirectPaymentInteractor
    ) async throws -> DefaultFormRedirectScope {
        let scope = DefaultFormRedirectScope(
            paymentMethodType: FormRedirectTestData.Constants.blikPaymentMethodType,
            checkoutScope: checkoutScope,
            processPaymentInteractor: interactor
        )
        scope.start()
        scope.updateField(.otpCode, value: FormRedirectTestData.Constants.validBlikCode)
        _ = try await awaitValue(scope.state, matching: { $0.isSubmitEnabled })
        scope.submit()
        let status: PrimerFormRedirectState.Status = interactor.shouldCallOnPollingStarted ? .awaitingExternalCompletion : .submitting
        _ = try await awaitValue(scope.state, matching: { $0.status == status })
        try await withTimeout(2.0) {
            while interactor.executeCallCount == 0 { await Task.yield() }
        }
        return scope
    }
}
