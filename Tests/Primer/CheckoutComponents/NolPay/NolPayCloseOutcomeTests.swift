//
//  NolPayCloseOutcomeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// `PrimerCheckoutPresenter.dismiss()` does not stop a payment that is processing, so its outcome still reaches the delegate
/// after `didDismiss`, as in the Drop-in. The checkout sits in a window, because the test host never shows a presented controller.
@available(iOS 15.0, *)
@MainActor
final class NolPayCloseOutcomeTests: XCTestCase {

    private let repository = MockNolPayRepository()
    private var presenter: PrimerCheckoutPresenter!
    private var delegate: MockPrimerCheckoutPresenterDelegate!
    private var checkoutScope: DefaultCheckoutScope?
    private var sheet: NolPaySheet?

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        presenter = PrimerCheckoutPresenter.shared
        presenter.hasDeliveredResult = false
        delegate = MockPrimerCheckoutPresenterDelegate()
        presenter.delegate = delegate
    }

    override func tearDown() async throws {
        repository.releaseHeldPayment()
        sheet?.close()
        sheet = nil
        checkoutScope = nil
        presenter.delegate = nil
        presenter.activeNavigator = nil
        presenter.activeCheckoutController = nil
        PaymentMethodRegistry.shared.reset()
        // A closed checkout clears the container from a task of its own, so let it run before the next test.
        try await Task.sleep(nanoseconds: 100_000_000)
        SDKSessionHelper.tearDown()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_dismissWhileThePaymentResumes_reportsTheDismissThenItsSuccess() async throws {
        let paid = PaymentResult(paymentId: "pay_nol", status: .success)
        repository.completePaymentResult = .success(paid)
        try await presentAndTap()

        PrimerCheckoutPresenter.dismiss()
        try await waitUntil { self.delegate.didDismissCallCount == 1 }
        try await Task.sleep(nanoseconds: 200_000_000)
        repository.releaseHeldPayment()

        try await waitUntil { self.delegate.didCompleteWithSuccessCallCount == 1 }
        XCTAssertEqual(delegate.didDismissCallCount, 1)
        XCTAssertEqual(delegate.capturedSuccessResult?.paymentId, "pay_nol")
        XCTAssertEqual(repository.cancelPollingCallCount, 0)
    }

    func test_dismissWhileThePaymentResumes_reportsItsFailure() async throws {
        let declined = PrimerError.nolError(code: "1", message: "declined")
        repository.completePaymentResult = .failure(declined)
        try await presentAndTap()

        PrimerCheckoutPresenter.dismiss()
        try await waitUntil { self.delegate.didDismissCallCount == 1 }
        try await Task.sleep(nanoseconds: 200_000_000)
        repository.releaseHeldPayment()

        try await waitUntil { self.delegate.didFailWithErrorCallCount == 1 }
        XCTAssertEqual(delegate.didDismissCallCount, 1)
        XCTAssertEqual(delegate.capturedError?.diagnosticsId, declined.diagnosticsId)
        XCTAssertEqual(delegate.didCompleteWithSuccessCallCount, 0)
        XCTAssertEqual(repository.cancelPollingCallCount, 0)
    }

    func test_dismissWhileTheCardIsAwaited_andThePaymentFails_reportsThatFailureOnce() async throws {
        let timedOut = PrimerError.nolError(code: "1", message: "tap timed out")
        repository.requestPaymentError = timedOut
        try await presentAndTap(holding: "requestPayment")

        PrimerCheckoutPresenter.dismiss()
        try await waitUntil { self.delegate.didDismissCallCount == 1 }
        repository.releaseHeldPayment()

        try await waitUntil { self.delegate.didFailWithErrorCallCount == 1 }
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(delegate.didFailWithErrorCallCount, 1)
        XCTAssertEqual(delegate.didCompleteWithSuccessCallCount, 0)
        XCTAssertEqual(delegate.didDismissCallCount, 1)
        XCTAssertEqual(delegate.capturedError?.diagnosticsId, timedOut.diagnosticsId)
    }

    // MARK: - Helpers

    /// Presents a checkout with Nol Pay as its only method, as `presentCheckout` does, and pays up to the held call.
    private func presentAndTap(holding call: String = "completePayment") async throws {
        SDKSessionHelper.setUp(withPaymentMethods: [Mocks.PaymentMethods.nolPaymentMethod])
        let container = try await ContainerTestHelpers.createTestContainer(apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration)
        _ = try await container.register(NolPayRepository.self)
            .asSingleton()
            .with { [repository] _ in repository }
        await DIContainer.setContainer(container)

        let navigator = CheckoutNavigator(coordinator: CheckoutCoordinator())
        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: navigator
        )
        checkoutScope = scope
        // The init registers NOL_PAY only when PrimerNolPaySDK is linked, and the load runs after this line.
        NolPayPaymentMethod.register()
        try await waitUntil { if case .initializing = scope.currentState { false } else { true } }

        let settings = PrimerSettings()
        let checkout = InternalCheckout(
            clientToken: TestData.Tokens.valid,
            settings: settings,
            theme: PrimerCheckoutTheme(),
            navigator: navigator,
            presentationContext: .direct,
            integrationType: .uiKit,
            handlers: CheckoutHandlers(onBeforePaymentCreate: nil, onShippingAddressChange: nil, onShippingOptionChange: nil),
            onCompletion: presenter.onCompletion(for: navigator, settings: settings),
            checkoutScope: scope
        )
        let sheet = NolPaySheet(content: PrimerSwiftUIBridgeViewController(swiftUIView: checkout))
        self.sheet = sheet
        presenter.hasDeliveredResult = false
        presenter.activeNavigator = navigator
        presenter.activeCheckoutController = sheet
        try await Task.sleep(nanoseconds: 300_000_000)
        delegate.reset()

        let nolPay = try XCTUnwrap(scope.getPaymentMethodScope(DefaultNolPayScope.self))
        nolPay.updatePhoneNumber("+971501234567")
        nolPay.submit()
        _ = try await awaitValue(nolPay.state, matching: { $0.step == .cards })
        repository.holdsRequestPayment = call == "requestPayment"
        repository.holdsCompletePayment = call == "completePayment"
        nolPay.selectCard("0011223344")
        try await waitUntil { self.repository.calls.contains(call) }
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

/// The presenter's sheet, shown as a window's root. Dismissing it takes it off screen, as UIKit does when a sheet closes.
private final class NolPaySheet: UIViewController {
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

    override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        // The window dismisses its old root's presentations too, when it lets it go.
        guard !isClosed else { return super.dismiss(animated: flag, completion: completion) }
        close()
        completion?()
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
