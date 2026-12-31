//
//  PrimerCheckoutPresenterTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import UIKit
import XCTest

@available(iOS 15.0, *)
@MainActor
final class PrimerCheckoutPresenterTests: XCTestCase {

    private var sut: PrimerCheckoutPresenter!
    private var mockDelegate: MockPrimerCheckoutPresenterDelegate!

    override func setUp() {
        super.setUp()
        sut = PrimerCheckoutPresenter.shared
        sut.activeNavigator = nil
        sut.activeCheckoutController = nil
        sut.hasDeliveredResult = false
        mockDelegate = MockPrimerCheckoutPresenterDelegate()
        sut.delegate = mockDelegate
    }

    override func tearDown() {
        sut.delegate = nil
        mockDelegate = nil
        sut = nil
        super.tearDown()
    }

    // MARK: - Singleton

    func test_shared_returnsSameInstance() {
        // Given
        let first = PrimerCheckoutPresenter.shared

        // When
        let second = PrimerCheckoutPresenter.shared

        // Then
        XCTAssertTrue(first === second)
    }

    // MARK: - isPresenting

    func test_isPresenting_initiallyFalse() {
        // Given / When
        let presenting = PrimerCheckoutPresenter.isPresenting

        // Then
        XCTAssertFalse(presenting)
    }

    // MARK: - handlePaymentSuccess

    func test_handlePaymentSuccess_withDelegate_callsDidCompleteWithSuccess() {
        // Given
        let result = PaymentResult(paymentId: TestData.PaymentIds.success, status: .success)

        // When
        sut.handlePaymentSuccess(result)

        // Then - dismissDirectly calls completion immediately when no active controller
        XCTAssertEqual(mockDelegate.didCompleteWithSuccessCallCount, 1)
        XCTAssertEqual(mockDelegate.capturedSuccessResult?.paymentId, TestData.PaymentIds.success)
        XCTAssertEqual(mockDelegate.capturedSuccessResult?.status, .success)
    }

    // MARK: - handlePaymentFailure

    func test_handlePaymentFailure_withDelegate_callsDidFailWithError() {
        // Given
        let error = PrimerError.invalidValue(
            key: TestData.ErrorKeys.test,
            value: nil,
            reason: nil,
            diagnosticsId: TestData.DiagnosticsIds.test
        )

        // When
        sut.handlePaymentFailure(error)

        // Then
        XCTAssertEqual(mockDelegate.didFailWithErrorCallCount, 1)
        XCTAssertNotNil(mockDelegate.capturedError)
    }

    func test_handlePaymentFailure_withCheckoutData_forwardsItToDelegate() {
        let checkoutData = PrimerCheckoutData(
            payment: PrimerCheckoutDataPayment(
                id: TestData.PaymentIds.failed, orderId: "order-1", paymentFailureReason: nil, status: "FAILED"
            )
        )

        sut.handlePaymentFailure(.unknown(message: "Declined"), checkoutData: checkoutData)

        XCTAssertTrue(mockDelegate.capturedCheckoutData === checkoutData)
    }

    // MARK: - handleCheckoutDismiss

    func test_handleCheckoutDismiss_withDelegate_callsDidDismiss() {
        // Given / When
        sut.handleCheckoutDismiss()

        // Then
        XCTAssertEqual(mockDelegate.didDismissCallCount, 1)
    }

    func test_handleCheckoutDismiss_endsTheLegacyCheckoutSessionBeforeTheCallback() {
        PrimerInternal.shared.checkoutSessionId = "closing"
        defer { PrimerInternal.shared.checkoutSessionId = nil }

        sut.handleCheckoutDismiss(endingSession: "closing")

        XCTAssertEqual(mockDelegate.sessionWasActiveOnDismiss, false)
    }

    // MARK: - dismiss

    func test_dismiss_withNoActiveController_callsCompletionImmediately() {
        // Given
        let expectation = expectation(description: "Completion called")

        // When
        PrimerCheckoutPresenter.dismiss(animated: true) {
            expectation.fulfill()
        }

        // Then
        wait(for: [expectation], timeout: 1.0)
    }

    func test_dismiss_withNoActiveController_doesNotCallDelegate() {
        // Given
        let expectation = expectation(description: "Completion called")

        // When
        PrimerCheckoutPresenter.dismiss(animated: false) {
            expectation.fulfill()
        }

        // Then
        wait(for: [expectation], timeout: 1.0)
        XCTAssertEqual(mockDelegate.didDismissCallCount, 0)
    }

    func test_dismiss_onTheSuccessScreen_callsDidCompleteWithSuccess() {
        // Given
        let result = PaymentResult(paymentId: TestData.PaymentIds.success, status: .success)
        sut.activeNavigator = makeNavigator(showing: .success(result))
        let sheet = ClosingSheetController()
        sut.activeCheckoutController = sheet

        // When
        PrimerCheckoutPresenter.dismiss()
        sheet.finishDismissal()

        // Then
        XCTAssertEqual(mockDelegate.didCompleteWithSuccessCallCount, 1)
        XCTAssertEqual(mockDelegate.capturedSuccessResult?.paymentId, TestData.PaymentIds.success)
        XCTAssertEqual(mockDelegate.didDismissCallCount, 0)
    }

    func test_dismiss_beforeAnOutcome_callsDidDismiss() {
        // Given
        sut.activeNavigator = makeNavigator(showing: .paymentMethodSelection)
        let sheet = ClosingSheetController()
        sut.activeCheckoutController = sheet

        // When
        PrimerCheckoutPresenter.dismiss()
        sheet.finishDismissal()

        // Then
        XCTAssertEqual(mockDelegate.didDismissCallCount, 1)
        XCTAssertEqual(mockDelegate.didCompleteWithSuccessCallCount, 0)
    }

    func test_close_whileANewerCheckoutStarts_keepsItsLegacySession() {
        defer { PrimerInternal.shared.checkoutSessionId = nil }
        let closes: [@MainActor () -> Void] = [{ PrimerCheckoutPresenter.dismiss() }, { PrimerCheckoutPresenter.shared.closeWithDismiss() }]
        for close in closes {
            // Given
            sut.hasDeliveredResult = false
            PrimerInternal.shared.checkoutSessionId = "closing"
            sut.activeNavigator = makeNavigator(showing: .paymentMethodSelection)
            sut.activeNavigator?.checkoutCoordinator.checkoutSessionId = "closing"
            let sheet = ClosingSheetController()
            sut.activeCheckoutController = sheet

            // When
            close()
            PrimerInternal.shared.checkoutSessionId = "newer"
            sheet.finishDismissal()

            // Then
            XCTAssertEqual(PrimerInternal.shared.checkoutSessionId, "newer")
        }
        XCTAssertEqual(mockDelegate.didDismissCallCount, 2)
    }

    // MARK: - dismissDirectly

    func test_dismissDirectly_withNoController_callsCompletionImmediately() {
        // Given
        let expectation = expectation(description: "Completion called")

        // When
        sut.dismissDirectly {
            expectation.fulfill()
        }

        // Then
        wait(for: [expectation], timeout: 1.0)
    }

    func test_dismissDirectly_withAPageOverTheSheet_closesBothFromTheApp() {
        // Given - the sheet the app presented shows a redirect page of its own
        let app = DismissSpyController()
        let sheet = DismissSpyController()
        sheet.presenter = app
        sut.activeCheckoutController = sheet

        // When
        sut.dismissDirectly()

        // Then
        XCTAssertEqual(app.dismissCount, 1)
        XCTAssertEqual(sheet.dismissCount, 0)
    }

    func test_dismissDirectly_endingAfterANewCheckoutStarted_keepsTheNewCheckout() {
        // Given - a new checkout is installed while the old sheet is still closing
        let oldSheet = ClosingSheetController()
        sut.activeCheckoutController = oldSheet
        sut.dismissDirectly()
        let newSheet = UIViewController()
        let newNavigator = makeNavigator(showing: .paymentMethodSelection)
        sut.activeCheckoutController = newSheet
        sut.activeNavigator = newNavigator

        // When
        oldSheet.finishDismissal()

        // Then
        XCTAssertTrue(sut.activeCheckoutController === newSheet)
        XCTAssertTrue(sut.activeNavigator === newNavigator)
    }

    // MARK: - closeWithDismiss

    func test_closeWithDismiss_callsDidDismissOnceTheSheetIsGone() {
        // Given
        let sheet = ClosingSheetController()
        sut.activeCheckoutController = sheet
        var wasPresentingOnDismiss: Bool?
        mockDelegate.onDidDismiss = { wasPresentingOnDismiss = PrimerCheckoutPresenter.isPresenting }

        // When - the X ends the checkout, and the sheet is still closing
        sut.closeWithDismiss()
        XCTAssertEqual(mockDelegate.didDismissCallCount, 0)
        sheet.finishDismissal()

        // Then - the merchant can present again from the callback
        XCTAssertEqual(mockDelegate.didDismissCallCount, 1)
        XCTAssertEqual(wasPresentingOnDismiss, false)
    }

    // MARK: - handleInteractiveDismiss

    private func makeNavigator(showing route: CheckoutRoute) -> CheckoutNavigator {
        let coordinator = CheckoutCoordinator()
        coordinator.navigate(to: route)
        return CheckoutNavigator(coordinator: coordinator)
    }

    private func makeError() -> PrimerError {
        PrimerError.invalidValue(
            key: TestData.ErrorKeys.test,
            value: nil,
            reason: nil,
            diagnosticsId: TestData.DiagnosticsIds.test
        )
    }

    func test_handleInteractiveDismiss_onFailureRoute_callsDidDismiss() {
        // Given - the decline reached the delegate when it happened
        sut.activeNavigator = makeNavigator(showing: .failure(makeError()))

        // When
        sut.handleInteractiveDismiss()

        // Then
        XCTAssertEqual(mockDelegate.didDismissCallCount, 1)
        XCTAssertEqual(mockDelegate.didFailWithErrorCallCount, 0)
    }

    func test_handleInteractiveDismiss_onSuccessRoute_callsDidCompleteWithSuccess() {
        // Given
        let result = PaymentResult(paymentId: TestData.PaymentIds.success, status: .success)
        sut.activeNavigator = makeNavigator(showing: .success(result))

        // When
        sut.handleInteractiveDismiss()

        // Then
        XCTAssertEqual(mockDelegate.didCompleteWithSuccessCallCount, 1)
        XCTAssertEqual(mockDelegate.capturedSuccessResult?.paymentId, TestData.PaymentIds.success)
        XCTAssertEqual(mockDelegate.didDismissCallCount, 0)
    }

    func test_handleInteractiveDismiss_onSelectionRoute_callsDidDismiss() {
        // Given
        sut.activeNavigator = makeNavigator(showing: .paymentMethodSelection)

        // When
        sut.handleInteractiveDismiss()

        // Then
        XCTAssertEqual(mockDelegate.didDismissCallCount, 1)
        XCTAssertEqual(mockDelegate.didFailWithErrorCallCount, 0)
        XCTAssertEqual(mockDelegate.didCompleteWithSuccessCallCount, 0)
    }

    func test_handleInteractiveDismiss_withoutNavigator_callsDidDismiss() {
        // Given / When
        sut.handleInteractiveDismiss()

        // Then
        XCTAssertEqual(mockDelegate.didDismissCallCount, 1)
    }

    func test_handleInteractiveDismiss_clearsActiveNavigator() {
        // Given
        sut.activeNavigator = makeNavigator(showing: .paymentMethodSelection)

        // When
        sut.handleInteractiveDismiss()

        // Then
        XCTAssertNil(sut.activeNavigator)
    }

    func test_allowsInteractiveDismiss_whileProcessing_isFalse() {
        sut.activeNavigator = makeNavigator(showing: .processing)

        XCTAssertFalse(sut.allowsInteractiveDismiss)
    }

    // The swipe closes the checkout, which drops the decision. Without `.gestures` the sheet is modal and UIKit never asks.
    func test_allowsInteractiveDismiss_whileTheGateWaits_isTrue() async throws {
        let scope = try await makeSettledCheckoutScope()
        scope.updateNavigationState(.paymentMethod(TestData.PaymentMethodTypes.card))
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        scope.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
        Task { try await scope.invokeBeforePaymentCreate(paymentMethodType: TestData.PaymentMethodTypes.card) }
        _ = try await awaitValue(scope.isAwaitingPaymentDecisionStream, equalTo: true)
        sut.activeNavigator = scope.checkoutNavigator

        XCTAssertTrue(sut.allowsInteractiveDismiss)
        decide?(.abortPaymentCreation())
    }

    // Apple Pay after authorization and ACH after the mandate stay on their own screen while the payment completes.
    func test_allowsInteractiveDismiss_whileApplePayOrAchCompletes_isFalse() {
        let navigator = makeNavigator(showing: .paymentMethod(PrimerPaymentMethodType.applePay.rawValue, .direct))
        let scope = DefaultCheckoutScope(clientToken: TestData.Tokens.valid, settings: PrimerSettings(), navigator: navigator)
        sut.activeNavigator = navigator

        scope.isCompletingPayment = true

        XCTAssertFalse(sut.allowsInteractiveDismiss)
    }

    func test_allowsInteractiveDismiss_onTheOutcomeAndBeforeAPayment_isTrue() {
        for route in [CheckoutRoute.paymentMethodSelection, .success(PaymentResult(paymentId: "id", status: .success)),
                      .failure(makeError())] {
            sut.activeNavigator = makeNavigator(showing: route)

            XCTAssertTrue(sut.allowsInteractiveDismiss, "\(route)")
        }
    }

    // MARK: - Failures on the error screen

    func test_handlePaymentFailure_onTheErrorScreen_doesNotEndThePresentation() {
        // Given
        let result = PaymentResult(paymentId: TestData.PaymentIds.success, status: .success)

        // When - two declines with a retry each, then a success
        sut.handlePaymentFailure(makeError(), closesCheckout: false)
        sut.handlePaymentFailure(makeError(), closesCheckout: false)
        sut.handlePaymentSuccess(result)

        // Then
        XCTAssertEqual(mockDelegate.didFailWithErrorCallCount, 2)
        XCTAssertEqual(mockDelegate.didCompleteWithSuccessCallCount, 1)
    }

    func test_handlePaymentFailure_onTheErrorScreen_thenCancel_callsDidDismiss() {
        // When - a failed init or payment on the error screen, then the error screen's Cancel
        sut.handlePaymentFailure(makeError(), closesCheckout: false)
        sut.handleCheckoutDismiss()

        // Then
        XCTAssertEqual(mockDelegate.didFailWithErrorCallCount, 1)
        XCTAssertEqual(mockDelegate.didDismissCallCount, 1)
    }

    func test_handlePaymentFailure_closingTheSheet_endsThePresentation() {
        // When - no error screen, so the failure closes the sheet
        sut.handlePaymentFailure(makeError())
        sut.handleCheckoutDismiss()

        // Then
        XCTAssertEqual(mockDelegate.didFailWithErrorCallCount, 1)
        XCTAssertEqual(mockDelegate.didDismissCallCount, 0)
    }

    func test_handlePaymentFailure_closingTheSheet_thenPresentingFromDidFail_reportsTheNewSuccess() {
        // Given - presenting again from the callback resets the latch for the new presentation
        mockDelegate.onDidFail = { PrimerCheckoutPresenter.shared.hasDeliveredResult = false }
        let result = PaymentResult(paymentId: TestData.PaymentIds.success, status: .success)

        // When
        sut.handlePaymentFailure(makeError())
        sut.handlePaymentSuccess(result)

        // Then
        XCTAssertEqual(mockDelegate.didFailWithErrorCallCount, 1)
        XCTAssertEqual(mockDelegate.didCompleteWithSuccessCallCount, 1)
    }

    func test_handleCheckoutDismiss_twice_callsDidDismissOnce() {
        // When
        sut.handleCheckoutDismiss()
        sut.handleCheckoutDismiss()

        // Then
        XCTAssertEqual(mockDelegate.didDismissCallCount, 1)
    }
}

private final class DismissSpyController: UIViewController {
    var presenter: UIViewController?
    private(set) var dismissCount = 0

    override var presentingViewController: UIViewController? { presenter }

    override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        dismissCount += 1
        completion?()
    }
}

/// Stands in for the presented sheet. Its dismissal ends when the test says the animation finished.
private final class ClosingSheetController: UIViewController {
    private var dismissCompletion: (() -> Void)?

    override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        dismissCompletion = completion
    }

    func finishDismissal() {
        dismissCompletion?()
        dismissCompletion = nil
    }
}
