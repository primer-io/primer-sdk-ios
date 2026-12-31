//
//  PrimerCheckoutPresenterLateEventTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import UIKit
import XCTest

/// Events a checkout sends after it closed reach only the presentation they belong to, never one presented after it.
@available(iOS 15.0, *)
@MainActor
final class PrimerCheckoutPresenterLateEventTests: XCTestCase {

    private var sut: PrimerCheckoutPresenter!
    private var delegate: MockPrimerCheckoutPresenterDelegate!
    private let settings = PrimerSettings()
    /// The presenter holds its sheet weakly, so the test keeps it.
    private let sheet = SpySheet()
    private let oldResult = PaymentResult(paymentId: "pay_old", status: .success)
    private let newResult = PaymentResult(paymentId: "pay_new", status: .success)

    override func setUp() {
        super.setUp()
        sut = PrimerCheckoutPresenter.shared
        sut.activeNavigator = nil
        sut.activeCheckoutController = nil
        sut.hasDeliveredResult = false
        delegate = MockPrimerCheckoutPresenterDelegate()
        sut.delegate = delegate
    }

    override func tearDown() {
        sut.delegate = nil
        sut.activeNavigator = nil
        sut.activeCheckoutController = nil
        delegate = nil
        sut = nil
        super.tearDown()
    }

    // MARK: - Closed checkouts

    func test_lateSuccessOfASwipedCheckout_afterPresentingAgain_isIgnored() throws {
        // Given - the shopper swiped the success screen away, and the merchant presented again from didSucceed
        let oldNavigator = present(showing: .success(oldResult))
        let oldCompletion = sut.onCompletion(for: oldNavigator, settings: settings)
        let newSheet = SpySheet()
        var newNavigator: CheckoutNavigator?
        delegate.onDidSucceed = { [unowned self] in
            delegate.onDidSucceed = nil
            newNavigator = present(showing: .processing, in: newSheet)
        }
        sut.handleInteractiveDismiss()

        // When - the old success screen's auto-dismiss reports the same payment again
        oldCompletion(.success(oldResult))

        // Then
        XCTAssertEqual(delegate.didCompleteWithSuccessCallCount, 1)
        XCTAssertEqual(newSheet.dismissCount, 0)
        XCTAssertTrue(sut.activeNavigator === newNavigator)
        XCTAssertFalse(sut.hasDeliveredResult)

        // And the new checkout still reports its own payment
        try sut.onCompletion(for: XCTUnwrap(newNavigator), settings: settings)(.success(newResult))
        XCTAssertEqual(delegate.didCompleteWithSuccessCallCount, 2)
        XCTAssertEqual(delegate.capturedSuccessResult?.paymentId, newResult.paymentId)
    }

    func test_lateDismissOfASwipedCheckout_afterPresentingAgain_keepsTheNewCheckout() {
        // Given
        let oldNavigator = present(showing: .paymentMethodSelection)
        let oldCompletion = sut.onCompletion(for: oldNavigator, settings: settings)
        let newSheet = SpySheet()
        var newNavigator: CheckoutNavigator?
        delegate.onDidDismiss = { [unowned self] in
            delegate.onDidDismiss = nil
            newNavigator = present(showing: .paymentMethodSelection, in: newSheet)
        }
        sut.handleInteractiveDismiss()

        // When
        oldCompletion(.dismissed)

        // Then
        XCTAssertEqual(delegate.didDismissCallCount, 1)
        XCTAssertEqual(newSheet.dismissCount, 0)
        XCTAssertTrue(sut.activeNavigator === newNavigator)
        XCTAssertTrue(sut.activeCheckoutController === newSheet)
        XCTAssertFalse(sut.hasDeliveredResult)
    }

    // MARK: - dismiss() while a payment runs

    func test_dismissWhileAPaymentRuns_reportsTheDismissThenThePaymentsSuccessOnce() {
        // Given
        let navigator = present(showing: .processing, in: sheet)
        let completion = sut.onCompletion(for: navigator, settings: settings)
        var callbacks: [String] = []
        delegate.onDidDismiss = { callbacks.append("dismiss") }
        delegate.onDidSucceed = { callbacks.append("success") }

        // When
        PrimerCheckoutPresenter.dismiss()
        completion(.success(oldResult))
        completion(.success(oldResult))

        // Then
        XCTAssertEqual(callbacks, ["dismiss", "success"])
        XCTAssertEqual(delegate.capturedSuccessResult?.paymentId, oldResult.paymentId)
    }

    func test_dismissWhileApplePayCompletes_reportsThePaymentsFailure() {
        // Given
        let navigator = present(showing: .paymentMethod("APPLE_PAY", .fromPaymentSelection), in: sheet)
        navigator.checkoutCoordinator.isCompletingPayment = true
        let completion = sut.onCompletion(for: navigator, settings: settings)

        // When
        PrimerCheckoutPresenter.dismiss()
        completion(.failure(makeError(), checkoutData: nil))

        // Then
        XCTAssertEqual(delegate.didDismissCallCount, 1)
        XCTAssertEqual(delegate.didFailWithErrorCallCount, 1)
    }

    // A backend-driven payment runs behind the card, so the card's decline is not the last outcome owed.
    func test_dismissWhileTwoPaymentsRun_reportsTheFirstOnesFailureThenTheOthersSuccessOnce() {
        // Given
        let navigator = present(showing: .processing, in: sheet)
        navigator.checkoutCoordinator.paymentOutlivesClose = { true }
        let completion = sut.onCompletion(for: navigator, settings: settings)
        var callbacks: [String] = []
        delegate.onDidDismiss = { callbacks.append("dismiss") }
        delegate.onDidFail = { callbacks.append("failure") }
        delegate.onDidSucceed = { callbacks.append("success") }

        // When
        PrimerCheckoutPresenter.dismiss()
        completion(.failure(makeError(), checkoutData: nil))
        navigator.checkoutCoordinator.paymentOutlivesClose = { false }
        completion(.success(oldResult))
        completion(.success(oldResult))

        // Then
        XCTAssertEqual(callbacks, ["dismiss", "failure", "success"])
    }

    func test_dismissWhileAPaymentRuns_thenTheCloseStopsIt_reportsNothingMore() {
        // Given - a redirect payment, which the close stops
        let navigator = present(showing: .processing, in: sheet)
        let completion = sut.onCompletion(for: navigator, settings: settings)

        // When
        PrimerCheckoutPresenter.dismiss()
        completion(.dismissed)
        completion(.success(oldResult))

        // Then
        XCTAssertEqual(delegate.didDismissCallCount, 1)
        XCTAssertEqual(delegate.didCompleteWithSuccessCallCount, 0)
    }

    func test_dismissWhileAPaymentRuns_theCloseStoppingItBeforeTheSheetIsGone_stillReportsTheDismiss() {
        // Given
        let closingSheet = AnimatedSheet()
        let navigator = present(showing: .processing, in: closingSheet)
        let completion = sut.onCompletion(for: navigator, settings: settings)

        // When - the stopped run reports while the sheet is still closing
        PrimerCheckoutPresenter.dismiss()
        completion(.dismissed)
        closingSheet.finishDismissal()

        // Then
        XCTAssertEqual(delegate.didDismissCallCount, 1)
    }

    func test_dismissWhileAPaymentRuns_itsSuccessBeforeTheSheetIsGone_alsoReportsTheDismiss() {
        // Given
        let closingSheet = AnimatedSheet()
        let navigator = present(showing: .processing, in: closingSheet)
        let completion = sut.onCompletion(for: navigator, settings: settings)

        // When
        PrimerCheckoutPresenter.dismiss()
        completion(.success(oldResult))
        closingSheet.finishDismissal()

        // Then
        XCTAssertEqual(delegate.didCompleteWithSuccessCallCount, 1)
        XCTAssertEqual(delegate.didDismissCallCount, 1)
    }

    func test_dismissWhileACardPaymentRuns_itsDeclineBeforeTheSheetIsGone_reportsTheFailureThenTheDismiss() {
        // Given - the error screen is on, so the decline alone does not end the checkout
        let closingSheet = AnimatedSheet()
        let navigator = present(showing: .processing, in: closingSheet)
        let completion = sut.onCompletion(for: navigator, settings: settings)
        var callbacks: [String] = []
        delegate.onDidFail = { callbacks.append("failure") }
        delegate.onDidDismiss = { callbacks.append("dismiss") }

        // When
        PrimerCheckoutPresenter.dismiss()
        completion(.failure(makeError(), checkoutData: nil))
        closingSheet.finishDismissal()

        // Then
        XCTAssertEqual(callbacks, ["failure", "dismiss"])
    }

    func test_dismissWhileAPaymentRuns_presentingAgain_thenItsSuccess_keepsTheNewCheckout() throws {
        // Given - the merchant presents again from didDismiss, while the first payment still runs
        let oldNavigator = present(showing: .processing, in: sheet)
        let oldCompletion = sut.onCompletion(for: oldNavigator, settings: settings)
        let newSheet = SpySheet()
        var newNavigator: CheckoutNavigator?
        delegate.onDidDismiss = { [unowned self] in newNavigator = present(showing: .paymentMethodSelection, in: newSheet) }
        PrimerCheckoutPresenter.dismiss()

        // When
        oldCompletion(.success(oldResult))

        // Then - the first payment's success arrives and leaves the new checkout as it was
        XCTAssertEqual(delegate.didCompleteWithSuccessCallCount, 1)
        XCTAssertEqual(delegate.capturedSuccessResult?.paymentId, oldResult.paymentId)
        XCTAssertEqual(newSheet.dismissCount, 0)
        XCTAssertTrue(sut.activeNavigator === newNavigator)
        XCTAssertFalse(sut.hasDeliveredResult)

        // And the new checkout still reports its own payment
        try sut.onCompletion(for: XCTUnwrap(newNavigator), settings: settings)(.success(newResult))
        XCTAssertEqual(delegate.didCompleteWithSuccessCallCount, 2)
        XCTAssertEqual(delegate.capturedSuccessResult?.paymentId, newResult.paymentId)
    }

    func test_dismissBeforeAPayment_thenALateSuccess_isIgnored() {
        // Given
        let navigator = present(showing: .paymentMethodSelection, in: sheet)
        let completion = sut.onCompletion(for: navigator, settings: settings)

        // When
        PrimerCheckoutPresenter.dismiss()
        completion(.success(oldResult))

        // Then
        XCTAssertEqual(delegate.didDismissCallCount, 1)
        XCTAssertEqual(delegate.didCompleteWithSuccessCallCount, 0)
    }

    // MARK: - Presenting while a checkout is up

    func test_presentingAgainWhileACheckoutIsUp_isIgnored_andTheShownCheckoutKeepsItsSuccess() async throws {
        // Given
        let shownSheet = ShownSheet()
        let navigator = present(showing: .processing, in: shownSheet)
        let completion = sut.onCompletion(for: navigator, settings: settings)
        let host = SpyHost()
        var didFinishPresenting = false

        // When
        PrimerCheckoutPresenter.presentCheckout(clientToken: TestData.Tokens.valid, from: host, primerSettings: settings) {
            didFinishPresenting = true
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        completion(.success(oldResult))

        // Then
        XCTAssertTrue(didFinishPresenting)
        XCTAssertEqual(host.presentCount, 0)
        XCTAssertEqual(delegate.didCompleteWithSuccessCallCount, 1)
        XCTAssertEqual(delegate.capturedSuccessResult?.paymentId, oldResult.paymentId)
    }

    // The app dismissed the screen under the sheet, which UIKit does not report, and the sheet's controller lives on.
    func test_presentingAgain_afterTheAppClosedTheSheetFromOutside_presents() async throws {
        // Given - no longer presented, so it has no presenting controller
        present(showing: .paymentMethodSelection, in: sheet)
        let host = SpyHost()

        // When
        PrimerCheckoutPresenter.presentCheckout(clientToken: TestData.Tokens.valid, from: host, primerSettings: settings)
        try await Task.sleep(nanoseconds: 200_000_000)

        // Then
        XCTAssertEqual(host.presentCount, 1)
    }

    // MARK: - Helpers

    private func makeError() -> PrimerError {
        PrimerError.invalidValue(key: TestData.ErrorKeys.test, value: nil, reason: nil, diagnosticsId: TestData.DiagnosticsIds.test)
    }

    /// Installs a presentation as `presentCheckout` does.
    @discardableResult
    private func present(showing route: CheckoutRoute, in sheet: UIViewController? = nil) -> CheckoutNavigator {
        let coordinator = CheckoutCoordinator()
        coordinator.navigate(to: route)
        let navigator = CheckoutNavigator(coordinator: coordinator)
        sut.hasDeliveredResult = false
        sut.activeNavigator = navigator
        sut.activeCheckoutController = sheet
        return navigator
    }
}

/// A presented sheet that closes at once and counts its closes.
private final class SpySheet: UIViewController {
    private(set) var dismissCount = 0

    override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        dismissCount += 1
        completion?()
    }
}

/// A presented sheet whose close ends when the test says the animation finished.
private final class AnimatedSheet: UIViewController {
    private var dismissCompletion: (() -> Void)?

    override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        dismissCompletion = completion
    }

    func finishDismissal() {
        dismissCompletion?()
        dismissCompletion = nil
    }
}

/// A sheet on screen: it reports the app's screen it was presented from, which closes it at once.
private final class ShownSheet: UIViewController {
    private let host = SpySheet()

    override var presentingViewController: UIViewController? { host }
}

/// The merchant's screen a checkout is presented from. It counts presentations and finishes them at once.
private final class SpyHost: UIViewController {
    private(set) var presentCount = 0

    override func present(_ viewControllerToPresent: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        presentCount += 1
        completion?()
    }
}
