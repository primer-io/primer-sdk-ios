//
//  DefaultQRCodeScopeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
@MainActor
final class DefaultQRCodeScopeTests: XCTestCase {

    private var mockInteractor: MockProcessQRCodePaymentInteractor!
    private var checkoutScope: DefaultCheckoutScope?
    private let qrMethod = InternalPaymentMethod(id: "qr", type: "XENDIT_OVO", name: "OVO")

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        mockInteractor = MockProcessQRCodePaymentInteractor()
    }

    override func tearDown() async throws {
        mockInteractor = nil
        checkoutScope = nil
        SDKSessionHelper.tearDown()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    // MARK: - Full Success Flow

    func test_start_fullFlow_transitionsLoadingToDisplayingToSuccess() async throws {
        mockInteractor.startPaymentResult = .success(QRCodeTestData.defaultPaymentData)
        mockInteractor.pollAndCompleteResult = .success(QRCodeTestData.successPaymentResult)
        let sut = createScope()

        sut.start()

        let successState = try await awaitValue(sut.state, matching: { $0.status == .success })
        XCTAssertEqual(successState.status, .success)
        XCTAssertEqual(mockInteractor.startPaymentCallCount, 1)
        XCTAssertEqual(mockInteractor.pollAndCompleteCallCount, 1)
        XCTAssertEqual(mockInteractor.lastPollStatusUrl, QRCodeTestData.Constants.statusUrl)
        XCTAssertEqual(mockInteractor.lastPollPaymentId, QRCodeTestData.Constants.paymentId)
    }

    func test_start_paymentFinishedAtCreation_succeedsWithoutShowingTheQRCode() async throws {
        // Given - a decline at creation under "Checkout complete" carries no QR code
        let declined = PaymentResult(paymentId: QRCodeTestData.Constants.paymentId, status: .failed, paymentMethodType: "XENDIT_OVO")
        mockInteractor.completedAtCreation = declined
        let checkout = DefaultCheckoutScope(
            clientToken: QRCodeTestData.Constants.mockToken,
            settings: PrimerSettings(),
            navigator: CheckoutNavigator()
        )
        let sut = createScope(checkoutScope: checkout)

        // When
        sut.start()

        // Then
        let state = try await awaitValue(checkout.state, matching: {
            if case .success = $0 { true } else { false }
        })
        guard case let .success(result) = state else { return XCTFail("Expected success, got \(state)") }
        XCTAssertEqual(result, declined)
        let qrState = try await awaitValue(sut.state, matching: { $0.status == .success })
        XCTAssertNil(qrState.qrCodeImageData)
        XCTAssertEqual(mockInteractor.pollAndCompleteCallCount, 0)
    }

    // MARK: - Displaying State

    func test_start_afterStartPayment_transitionsToDisplayingWithQRImage() async throws {
        mockInteractor.startPaymentResult = .success(QRCodeTestData.defaultPaymentData)
        mockInteractor.onPollAndComplete = {
            // why: keep polling in-flight so the scope settles on .displaying; the test
            // awaits that state deterministically and never reaches this success result.
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return QRCodeTestData.successPaymentResult
        }
        let sut = createScope()

        sut.start()

        let displayingState = try await awaitValue(sut.state, matching: { $0.status == .displaying })
        XCTAssertEqual(displayingState.status, .displaying)
        XCTAssertNotNil(displayingState.qrCodeImageData)
    }

    // MARK: - Error Handling

    func test_start_startPaymentError_transitionsToFailure() async throws {
        mockInteractor.startPaymentResult = .failure(
            PrimerError.invalidValue(key: "test", value: nil, reason: "Tokenization failed")
        )
        let sut = createScope()

        sut.start()

        let failureState = try await awaitValue(sut.state, matching: {
            if case .failure = $0.status { return true }
            return false
        })
        if case let .failure(message) = failureState.status {
            XCTAssertFalse(message.isEmpty)
        } else {
            XCTFail("Expected failure status")
        }
        XCTAssertEqual(mockInteractor.pollAndCompleteCallCount, 0)
    }

    func test_start_pollingError_transitionsToFailure() async throws {
        mockInteractor.startPaymentResult = .success(QRCodeTestData.defaultPaymentData)
        mockInteractor.pollAndCompleteResult = .failure(
            PrimerError.invalidValue(key: "test", value: nil, reason: "Polling failed")
        )
        let sut = createScope()

        sut.start()

        let failureState = try await awaitValue(sut.state, matching: {
            if case .failure = $0.status { return true }
            return false
        })
        if case .failure = failureState.status {
            XCTAssertEqual(mockInteractor.startPaymentCallCount, 1)
            XCTAssertEqual(mockInteractor.pollAndCompleteCallCount, 1)
        } else {
            XCTFail("Expected failure status")
        }
    }

    func test_start_pollingCancelled_doesNotTransitionToFailure() async throws {
        mockInteractor.startPaymentResult = .success(QRCodeTestData.defaultPaymentData)
        mockInteractor.pollAndCompleteResult = .failure(
            PrimerError.cancelled(paymentMethodType: QRCodeTestData.Constants.paymentMethodType)
        )
        let sut = createScope()

        sut.start()

        // Polling must run, but user cancellation must not surface as a payment failure.
        _ = try await awaitValue(sut.state, matching: { $0.status == .displaying })

        do {
            _ = try await awaitValue(sut.state, matching: {
                if case .failure = $0.status { return true }
                return false
            }, timeout: 0.5)
            XCTFail("Cancellation should not transition to failure")
        } catch {
            XCTAssertEqual(mockInteractor.pollAndCompleteCallCount, 1)
        }
    }

    func test_start_checkoutClosedWhileTheMerchantDecides_endsTheAttemptQuietly() async throws {
        let checkoutScope = DefaultCheckoutScope(
            clientToken: QRCodeTestData.Constants.mockToken,
            settings: PrimerSettings(),
            navigator: CheckoutNavigator()
        )
        let sut = DefaultQRCodeScope(checkoutScope: checkoutScope, interactor: mockInteractor, paymentMethodType: "XENDIT_OVO")

        let decide = try await cancelWhileTheMerchantDecides(on: checkoutScope, start: sut.start, cancel: checkoutScope.onDismiss)
        decide?(.continuePaymentCreation())
        await Task.yield()

        let state = try await awaitFirst(sut.state)
        XCTAssertEqual(state.status, .loading)
        XCTAssertEqual(mockInteractor.startPaymentCallCount, 0)
    }

    func test_start_pollingFailsAfterPaymentCreated_reportsCreatedPayment() async throws {
        let created = TestData.createdPayment()
        var paymentData = QRCodeTestData.defaultPaymentData
        paymentData.checkoutData = created
        mockInteractor.startPaymentResult = .success(paymentData)
        mockInteractor.pollAndCompleteResult = .failure(
            PrimerError.failedToResumePayment(paymentMethodType: QRCodeTestData.Constants.paymentMethodType, description: "timeout")
        )
        let checkoutScope = makeCheckoutScope()
        let sut = createScope(checkoutScope: checkoutScope)

        sut.start()

        let received = try await checkoutDataOfFailure("failed-to-resume-payment", on: checkoutScope)
        XCTAssertTrue(received === created)
    }

    func test_start_pollingCancelledAfterPaymentCreated_doesNotTransitionToFailure() async throws {
        var paymentData = QRCodeTestData.defaultPaymentData
        paymentData.checkoutData = TestData.createdPayment()
        mockInteractor.startPaymentResult = .success(paymentData)
        mockInteractor.pollAndCompleteResult = .failure(
            PrimerError.cancelled(paymentMethodType: QRCodeTestData.Constants.paymentMethodType)
        )
        let sut = createScope()

        sut.start()
        _ = try await awaitValue(sut.state, matching: { $0.status == .displaying })

        do {
            _ = try await awaitValue(sut.state, matching: {
                if case .failure = $0.status { return true }
                return false
            }, timeout: 0.5)
            XCTFail("Cancellation should not transition to failure")
        } catch {
            XCTAssertEqual(mockInteractor.pollAndCompleteCallCount, 1)
        }
    }

    // MARK: - Cancellation

    func test_cancel_cancelsPollingOnInteractor() {
        let sut = createScope()

        sut.cancel()

        XCTAssertEqual(mockInteractor.cancelPollingCallCount, 1)
    }

    func test_onBack_cancelsPolling() {
        let sut = createScope(presentationContext: .fromPaymentSelection)

        sut.onBack()

        XCTAssertEqual(mockInteractor.cancelPollingCallCount, 1)
    }

    // MARK: - Re-entry after return-to-selection

    func test_prepareForReentry_restartsFlowAfterReturnToSelection() async throws {
        // Regression: the one-shot `start()` guard was never reset, so re-selecting a cancelled
        // payment method showed a stale screen and never restarted polling.
        // The first run fails, because after a success the checkout starts no further payment.
        mockInteractor.startPaymentResult = .success(QRCodeTestData.defaultPaymentData)
        mockInteractor.pollAndCompleteResult = .failure(TestError.unknown)
        let interactor = mockInteractor!
        let sut = createScope()

        sut.start()
        _ = try await awaitValue(sut.state, matching: { if case .failure = $0.status { true } else { false } })
        XCTAssertEqual(interactor.startPaymentCallCount, 1)

        // The guard blocks a redundant restart while still active.
        sut.start()
        XCTAssertEqual(interactor.startPaymentCallCount, 1)

        // Returning to selection resets the guard, so re-selecting restarts the payment.
        sut.prepareForReentry()
        sut.start()
        try await withTimeout(2.0) {
            while interactor.startPaymentCallCount < 2 { await Task.yield() }
        }
        XCTAssertEqual(interactor.startPaymentCallCount, 2)
    }

    // Leaving the code stops its payment, so picking the method again starts a fresh one, and only one runs.
    func test_start_afterReentryWhilePolling_stopsThatPaymentAndStartsAFreshOne() async throws {
        let polls = [HeldStep(), HeldStep()]
        var pollCount = 0
        mockInteractor.startPaymentResult = .success(QRCodeTestData.defaultPaymentData)
        mockInteractor.onPollAndComplete = {
            pollCount += 1
            await polls[pollCount - 1].hold()
            return QRCodeTestData.successPaymentResult
        }
        let sut = createScope()
        sut.start()
        await polls[0].waitUntilReached()

        // The shopper returns to the list and picks the method again while the QR code is still showing.
        sut.prepareForReentry()
        sut.start()
        try await withTimeout(2.0) { await polls[1].waitUntilReached() }
        XCTAssertEqual(mockInteractor.startPaymentCallCount, 2)

        // The stopped run ends now and must not let go of the new one, so leaving again still stops it.
        try await Task.sleep(nanoseconds: 100_000_000)
        sut.prepareForReentry()
        polls[1].release()

        try await assertNothingIsReported(by: sut)
        XCTAssertEqual(mockInteractor.cancelPollingCallCount, 2)
    }

    func test_start_afterAPaymentRefusedForARunningOne_startsAgain() async throws {
        mockInteractor.startPaymentResult = .success(QRCodeTestData.defaultPaymentData)
        mockInteractor.pollAndCompleteResult = .success(QRCodeTestData.successPaymentResult)
        let interactor = mockInteractor!
        let checkout = try await ContainerTestHelpers.createSettledCheckoutScope()
        let sut = createScope(checkoutScope: checkout)
        checkout.updateNavigationState(.processing)
        sut.start()
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(interactor.startPaymentCallCount, 0)

        checkout.updateNavigationState(.paymentMethodSelection)
        sut.start()

        try await withTimeout(2.0) {
            while interactor.startPaymentCallCount < 1 { await Task.yield() }
        }
    }

    // MARK: - Leaving stops the payment, as the Drop-in does when its QR screen goes away

    func test_close_whileThePaymentIsCreated_showsNoCodeAndDoesNotPoll() async throws {
        let (sut, creating) = try await openQRCodeWhileThePaymentIsCreated()

        sut.cancel()
        creating.release()

        try await assertNoCodeShowsAndNothingPolls(sut)
        XCTAssertEqual(checkoutScope?.navigationState, .paymentMethodSelection)
    }

    func test_back_whileThePaymentIsCreated_showsNoCodeAndDoesNotPoll() async throws {
        let (sut, creating) = try await openQRCodeWhileThePaymentIsCreated()

        sut.onBack()
        creating.release()

        try await assertNoCodeShowsAndNothingPolls(sut)
    }

    func test_closeWithoutAList_whileThePaymentIsCreated_endsTheCheckoutAndDoesNotPoll() async throws {
        let (sut, creating) = try await openQRCodeWhileThePaymentIsCreated(presentationContext: .direct)

        sut.cancel()
        creating.release()

        try await assertNoCodeShowsAndNothingPolls(sut)
        XCTAssertEqual(checkoutScope?.currentState, .dismissed)
    }

    func test_inlineSheetSwipe_whileTheCodeShows_stopsPollingAndDropsItsOutcome() async throws {
        let (sut, poll) = try await openQRCodeWhileItPolls()
        let checkout = try XCTUnwrap(checkoutScope)

        InlineFlowHost(scope: checkout).handleSheetDismiss()
        poll.release()

        try await assertNothingIsReported(by: sut)
        XCTAssertEqual(mockInteractor.cancelPollingCallCount, 1)
        XCTAssertEqual(checkout.navigationState, .paymentMethodSelection)
    }

    func test_checkoutClose_whileTheCodeShows_stopsPolling() async throws {
        let (sut, poll) = try await openQRCodeWhileItPolls()

        checkoutScope?.onDismiss()
        poll.release()

        try await assertNothingIsReported(by: sut)
        XCTAssertEqual(mockInteractor.cancelPollingCallCount, 1)
    }

    // MARK: - The resume cannot be stopped, so leaving waits for its outcome

    func test_back_whileTheLastPollAnswers_doesNotResume() async throws {
        let (sut, poll) = try await openQRCodeWhileItPolls()

        sut.onBack()
        poll.release()

        try await assertNothingIsReported(by: sut)
        XCTAssertEqual(mockInteractor.resumeCallCount, 0)
    }

    func test_back_whileThePaymentResumes_staysOnTheCodeAndReportsTheSuccess() async throws {
        let (sut, resume) = try await openQRCodeWhileThePaymentResumes()
        let state = try await awaitFirst(sut.state)
        XCTAssertTrue(state.isCompletingPayment, "Back and Close stay on screen")

        sut.onBack()

        XCTAssertEqual(
            checkoutScope?.checkoutNavigator.checkoutCoordinator.currentRoute,
            .paymentMethod(qrMethod.type, .fromPaymentSelection)
        )
        try await assertTheResumedPaymentSucceeds(releasing: resume)
    }

    func test_closeWithoutAList_whileThePaymentResumes_reportsTheSuccess() async throws {
        let (sut, resume) = try await openQRCodeWhileThePaymentResumes(presentationContext: .direct)

        sut.cancel()

        XCTAssertNotEqual(checkoutScope?.currentState, .dismissed)
        try await assertTheResumedPaymentSucceeds(releasing: resume)
    }

    func test_inlineSheetSwipe_whileThePaymentResumes_reportsTheSuccess() async throws {
        let (_, resume) = try await openQRCodeWhileThePaymentResumes()

        InlineFlowHost(scope: try XCTUnwrap(checkoutScope)).handleSheetDismiss()

        try await assertTheResumedPaymentSucceeds(releasing: resume)
    }

    func test_checkoutDidClose_whileThePaymentResumes_keepsItRunning() async throws {
        let (_, resume) = try await openQRCodeWhileThePaymentResumes()

        checkoutScope?.checkoutDidClose()

        try await assertTheResumedPaymentSucceeds(releasing: resume)
    }

    func test_outlivesClose_whileThePaymentResumes_isTrue() async throws {
        let (_, resume) = try await openQRCodeWhileThePaymentResumes()

        XCTAssertEqual(checkoutScope?.outlivesClose, true, "A close would report `.dismissed` over the paid code")

        try await assertTheResumedPaymentSucceeds(releasing: resume)
    }

    func test_resumeFails_reportsTheFailureAndEndsTheCompletingStage() async throws {
        mockInteractor.startPaymentResult = .success(QRCodeTestData.defaultPaymentData)
        mockInteractor.pollAndCompleteResult = .success(QRCodeTestData.successPaymentResult)
        mockInteractor.onResume = {
            throw PrimerError.failedToResumePayment(paymentMethodType: QRCodeTestData.Constants.paymentMethodType, description: "declined")
        }

        let sut = try await openQRCode(presentationContext: .fromPaymentSelection)

        let checkout = try XCTUnwrap(checkoutScope)
        _ = try await awaitValue(checkout.state, matching: { if case .failure = $0 { true } else { false } })
        XCTAssertFalse(checkout.isCompletingPayment)
        let state = try await awaitFirst(sut.state)
        XCTAssertFalse(state.isCompletingPayment)
    }

    // MARK: - Helpers

    /// Opens the QR code in a checkout that stays alive, pays it, and holds the resume, which then succeeds.
    private func openQRCodeWhileThePaymentResumes(
        presentationContext: PresentationContext = .fromPaymentSelection
    ) async throws -> (DefaultQRCodeScope, HeldStep) {
        let resume = HeldStep()
        mockInteractor.startPaymentResult = .success(QRCodeTestData.defaultPaymentData)
        mockInteractor.pollAndCompleteResult = .success(QRCodeTestData.successPaymentResult)
        mockInteractor.onResume = { await resume.hold() }
        let sut = try await openQRCode(presentationContext: presentationContext)
        await resume.waitUntilReached()
        return (sut, resume)
    }

    private func assertTheResumedPaymentSucceeds(releasing resume: HeldStep, line: UInt = #line) async throws {
        resume.release()
        let checkout = try XCTUnwrap(checkoutScope, line: line)
        _ = try await awaitValue(checkout.state, matching: { if case .success = $0 { true } else { false } })
        XCTAssertFalse(checkout.isCompletingPayment, line: line)
        XCTAssertEqual(mockInteractor.cancelPollingCallCount, 0, line: line)
    }

    /// Opens the QR code in a checkout that stays alive, and holds the payment while it is created.
    private func openQRCodeWhileThePaymentIsCreated(
        presentationContext: PresentationContext = .fromPaymentSelection
    ) async throws -> (DefaultQRCodeScope, HeldStep) {
        let creating = HeldStep()
        mockInteractor.onStartPayment = { await creating.hold() }
        mockInteractor.startPaymentResult = .success(QRCodeTestData.defaultPaymentData)
        mockInteractor.pollAndCompleteResult = .success(QRCodeTestData.successPaymentResult)
        let sut = try await openQRCode(presentationContext: presentationContext)
        await creating.waitUntilReached()
        return (sut, creating)
    }

    /// Opens the QR code in a checkout that stays alive, and holds its poll, which then succeeds.
    private func openQRCodeWhileItPolls() async throws -> (DefaultQRCodeScope, HeldStep) {
        let poll = HeldStep()
        mockInteractor.startPaymentResult = .success(QRCodeTestData.defaultPaymentData)
        mockInteractor.onPollAndComplete = {
            await poll.hold()
            return QRCodeTestData.successPaymentResult
        }
        let sut = try await openQRCode(presentationContext: .fromPaymentSelection)
        await poll.waitUntilReached()
        return (sut, poll)
    }

    private func openQRCode(presentationContext: PresentationContext) async throws -> DefaultQRCodeScope {
        let checkout = try await ContainerTestHelpers.createReadyCheckoutScope()
        checkoutScope = checkout
        let sut = DefaultQRCodeScope(
            checkoutScope: checkout,
            presentationContext: presentationContext,
            interactor: mockInteractor,
            paymentMethodType: qrMethod.type
        )
        checkout.availablePaymentMethods = [qrMethod]
        checkout.paymentMethodScopeCache[qrMethod.type] = sut
        checkout.updateNavigationState(.paymentMethodSelection)
        checkout.handlePaymentMethodSelection(qrMethod)
        return sut
    }

    /// A stopped run must neither show the code nor poll, so give it the time to do either.
    private func assertNoCodeShowsAndNothingPolls(_ sut: DefaultQRCodeScope, line: UInt = #line) async throws {
        try await Task.sleep(nanoseconds: 200_000_000)
        let state = try await awaitFirst(sut.state)
        XCTAssertNotEqual(state.status, .displaying, "The stopped payment showed its code", line: line)
        XCTAssertEqual(mockInteractor.pollAndCompleteCallCount, 0, "The stopped payment polled", line: line)
    }

    /// A stopped run must report no outcome, so give it the time to report one.
    private func assertNothingIsReported(by sut: DefaultQRCodeScope, line: UInt = #line) async throws {
        try await Task.sleep(nanoseconds: 200_000_000)
        let state = try await awaitFirst(sut.state)
        XCTAssertNotEqual(state.status, .success, "The stopped payment reported its outcome", line: line)
    }

    /// The QR scope holds its checkout scope weakly; a test that reads it keeps its own reference.
    private func createScope(
        presentationContext: PresentationContext = .fromPaymentSelection,
        checkoutScope: DefaultCheckoutScope? = nil
    ) -> DefaultQRCodeScope {
        DefaultQRCodeScope(
            checkoutScope: checkoutScope ?? makeCheckoutScope(),
            presentationContext: presentationContext,
            interactor: mockInteractor,
            paymentMethodType: "XENDIT_OVO"
        )
    }

    private func makeCheckoutScope() -> DefaultCheckoutScope {
        DefaultCheckoutScope(
            clientToken: QRCodeTestData.Constants.mockToken,
            settings: PrimerSettings(),
            navigator: CheckoutNavigator()
        )
    }
}

/// Holds an interactor step until the test releases it, or until the payment task is cancelled.
@available(iOS 15.0, *)
private final class HeldStep: Sendable {
    private let reached = AsyncStream<Void>.makeStream()
    private let released = AsyncStream<Void>.makeStream()

    func hold() async {
        reached.continuation.yield()
        for await _ in released.stream {}
    }

    func waitUntilReached() async {
        for await _ in reached.stream { return }
    }

    func release() { released.continuation.finish() }
}
