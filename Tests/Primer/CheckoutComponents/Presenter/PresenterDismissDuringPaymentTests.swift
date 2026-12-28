//
//  PresenterDismissDuringPaymentTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// `PrimerCheckoutPresenter.dismiss()` does not stop a payment under way, so its outcome still reaches the delegate
/// after `didDismiss`, as in the Drop-in. This runs the real close: the presenter's sheet goes off screen and the
/// checkout view ends. The test host never shows a presented controller, so the sheet is a window's root.
@available(iOS 15.0, *)
@MainActor
final class PresenterDismissDuringPaymentTests: XCTestCase {

    private var sut: PrimerCheckoutPresenter!
    private var delegate: MockPrimerCheckoutPresenterDelegate!
    private var sheet: WindowSheet?

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        sut = PrimerCheckoutPresenter.shared
        sut.hasDeliveredResult = false
        delegate = MockPrimerCheckoutPresenterDelegate()
        sut.delegate = delegate
    }

    override func tearDown() async throws {
        sheet?.close()
        sheet = nil
        sut.delegate = nil
        sut.activeNavigator = nil
        sut.activeCheckoutController = nil
        // A closed checkout clears the container from a task of its own, so let it run before the next test.
        try await Task.sleep(nanoseconds: 100_000_000)
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_dismissWhileACardPaymentRuns_reportsTheDismissThenItsSuccess() async throws {
        // Given - the test holds the scope weakly, as a card payment's method does
        weak var scope = try await presentCheckoutProcessingAPayment()

        // When
        PrimerCheckoutPresenter.dismiss()
        try await waitUntil { self.delegate.didDismissCallCount == 1 }
        try await Task.sleep(nanoseconds: 200_000_000)
        let result = PaymentResult(paymentId: TestData.PaymentIds.success, status: .success)
        try XCTUnwrap(scope, "Nothing kept the payment's checkout after the close").handlePaymentSuccess(result)

        // Then
        try await waitUntil { self.delegate.didCompleteWithSuccessCallCount == 1 }
        XCTAssertEqual(delegate.didDismissCallCount, 1)
        XCTAssertEqual(delegate.didCompleteWithSuccessCallCount, 1)
        XCTAssertEqual(delegate.capturedSuccessResult?.paymentId, TestData.PaymentIds.success)
    }

    func test_dismissWhileACardPaymentRuns_reportsItsDecline() async throws {
        // Given
        weak var scope = try await presentCheckoutProcessingAPayment()

        // When
        PrimerCheckoutPresenter.dismiss()
        try await waitUntil { self.delegate.didDismissCallCount == 1 }
        try await Task.sleep(nanoseconds: 200_000_000)
        let decline = PrimerError.invalidValue(key: "card", value: nil, reason: "declined", diagnosticsId: "card-declined")
        try XCTUnwrap(scope).handlePaymentError(decline)

        // Then
        try await waitUntil { self.delegate.didFailWithErrorCallCount == 1 }
        XCTAssertEqual(delegate.didDismissCallCount, 1)
        XCTAssertEqual(delegate.didFailWithErrorCallCount, 1)
        XCTAssertEqual(delegate.capturedError?.diagnosticsId, decline.diagnosticsId)
    }

    // Redirect methods and Adyen Klarna show the processing screen again right before they report the outcome.
    func test_dismissWhileAPaymentRuns_itsMethodShowingProcessingBeforeTheSuccess_reportsTheSuccess() async throws {
        // Given
        weak var scope = try await presentCheckoutProcessingAPayment()

        // When
        PrimerCheckoutPresenter.dismiss()
        try await waitUntil { self.delegate.didDismissCallCount == 1 }
        try await Task.sleep(nanoseconds: 200_000_000)
        let checkoutScope = try XCTUnwrap(scope)
        checkoutScope.startProcessing(payingWith: nil)
        checkoutScope.handlePaymentSuccess(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success))

        // Then
        try await waitUntil { self.delegate.didCompleteWithSuccessCallCount == 1 }
        XCTAssertEqual(delegate.didCompleteWithSuccessCallCount, 1)
    }

    func test_dismissWhileAPaymentRuns_theCloseStoppingIt_reportsOnlyTheDismiss() async throws {
        // Given
        weak var scope = try await presentCheckoutProcessingAPayment()

        // When - the stopped run goes back to the list, as a cancelled redirect does
        PrimerCheckoutPresenter.dismiss()
        try await waitUntil { self.delegate.didDismissCallCount == 1 }
        let checkoutScope = try XCTUnwrap(scope)
        checkoutScope.updateNavigationState(.paymentMethodSelection)
        try await Task.sleep(nanoseconds: 200_000_000)
        checkoutScope.handlePaymentSuccess(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success))
        try await Task.sleep(nanoseconds: 200_000_000)

        // Then
        XCTAssertEqual(delegate.didDismissCallCount, 1)
        XCTAssertEqual(delegate.didCompleteWithSuccessCallCount, 0)
    }

    // The Apple Pay sheet is a window of its own, so the shopper can still authorize in it while the checkout closes.
    func test_dismissBeforeApplePayAuthorizes_thenItAuthorizesDuringTheClose_reportsTheDismissThenItsSuccess() async throws {
        // Given
        weak var scope = try await presentCheckoutProcessingAPayment(onApplePay: true)
        sheet?.closesWhenTold = true

        // When
        PrimerCheckoutPresenter.dismiss()
        try XCTUnwrap(scope).isCompletingPayment = true
        sheet?.finishClosing()
        try await waitUntil { self.delegate.didDismissCallCount == 1 }
        try await Task.sleep(nanoseconds: 200_000_000)
        try XCTUnwrap(scope, "Nothing kept the payment's checkout after the close")
            .handlePaymentSuccess(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success))

        // Then
        try await waitUntil { self.delegate.didCompleteWithSuccessCallCount == 1 }
        XCTAssertEqual(delegate.didDismissCallCount, 1)
        XCTAssertEqual(delegate.didCompleteWithSuccessCallCount, 1)
    }

    // MARK: - Helpers

    /// Presents a checkout as `presentCheckout` does, with its payment on the processing screen, and returns its scope.
    /// - Parameter onApplePay: shows the Apple Pay screen before the shopper authorizes instead.
    private func presentCheckoutProcessingAPayment(onApplePay: Bool = false) async throws -> DefaultCheckoutScope {
        let navigator = CheckoutNavigator(coordinator: CheckoutCoordinator())
        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: navigator
        )
        // Without a container the scope's own setup ends in `.failure`; wait so it cannot overwrite the state set below.
        _ = try await awaitValue(scope.navigationStateStream, matching: { if case .failure = $0 { true } else { false } })
        scope.updateNavigationState(.paymentMethodSelection)
        if onApplePay {
            scope.updateNavigationState(.paymentMethod(PrimerPaymentMethodType.applePay.rawValue))
        } else {
            scope.startProcessing(payingWith: nil)
        }

        let settings = PrimerSettings()
        let checkout = InternalCheckout(
            clientToken: TestData.Tokens.valid,
            settings: settings,
            theme: PrimerCheckoutTheme(),
            navigator: navigator,
            presentationContext: .direct,
            integrationType: .uiKit,
            handlers: CheckoutHandlers(onBeforePaymentCreate: nil, onShippingAddressChange: nil, onShippingOptionChange: nil),
            onCompletion: sut.onCompletion(for: navigator, settings: settings),
            checkoutScope: scope
        )
        let sheet = WindowSheet(content: PrimerSwiftUIBridgeViewController(swiftUIView: checkout))
        self.sheet = sheet
        sut.hasDeliveredResult = false
        sut.activeNavigator = navigator
        sut.activeCheckoutController = sheet
        try await Task.sleep(nanoseconds: 300_000_000)
        // The checkout reports the setup failure it started from as it appears; only the payment's events count here.
        delegate.reset()
        return scope
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

/// The presenter's sheet, shown as a window's root. Dismissing it takes it off screen, as UIKit does when a sheet closes.
private final class WindowSheet: UIViewController {
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))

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

    private var isClosed = false
    /// When set, a dismissal waits for `finishClosing()`, as the close animation does.
    var closesWhenTold = false
    private var closeCompletion: (() -> Void)?

    override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        // The window dismisses its old root's presentations too, when it lets it go.
        guard !isClosed else { return super.dismiss(animated: flag, completion: completion) }
        guard !closesWhenTold else { return closeCompletion = completion }
        close()
        completion?()
    }

    func finishClosing() {
        close()
        closeCompletion?()
        closeCompletion = nil
    }

    /// Also lets the checkout's controller go, so nothing in the test keeps the closed checkout alive.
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
