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

    // MARK: - Helpers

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
