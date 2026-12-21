//
//  BackendDrivenCloseOutcomeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable @_spi(PrimerInternal) import PrimerBDCCore
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerSDK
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
    private let provider = HeldPayInstructionProvider()
    private var presenter: PrimerCheckoutPresenter!
    private var delegate: MockPrimerCheckoutPresenterDelegate!
    private var sheet: PresenterSheet?
    private var window: UIWindow?
    private var outcomes: [PrimerCheckoutState] = []
    private var callbacks: [String] = []

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        SDKSessionHelper.setUp(withPaymentMethods: [config])
        presenter = PrimerCheckoutPresenter.shared
        presenter.hasDeliveredResult = false
        delegate = MockPrimerCheckoutPresenterDelegate()
        delegate.onDidDismiss = { [unowned self] in callbacks.append("dismiss") }
        delegate.onDidSucceed = { [unowned self] in callbacks.append("success") }
        presenter.delegate = delegate
    }

    override func tearDown() async throws {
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

    // MARK: - Helpers

    /// A checkout whose backend-driven flow sent its pay request and waits for the answer, holding the shopper.
    private func startHeldFlow() async throws -> DefaultCheckoutScope {
        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator())
        )
        try await withTimeout(3.0) {
            while scope.navigationState == .loading { await Task.yield() }
        }
        let backendDriven = DefaultBackendDrivenScope(
            paymentMethodType: config.type,
            checkoutScope: scope,
            presentationContext: .direct,
            makeFlow: { [provider] config in
                BackendDrivenCheckoutFlow(
                    config: config,
                    makeOrchestrator: { _ in BackendDrivenCheckoutOrchestrator(stepOrchestrator: MockBDCStepOrchestrator()) },
                    makeInstructionProvider: { _ in provider }
                )
            }
        )
        scope.availablePaymentMethods = [InternalPaymentMethod(id: "mock_bdc_id", type: config.type, name: "Mock BDC")]
        scope.paymentMethodScopeCache[config.type] = backendDriven
        scope.updateNavigationState(.paymentMethod(config.type))
        backendDriven.start()
        try await waitUntil { self.provider.isWaiting }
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

    func fetchNextInstruction() async throws -> ClientInstruction { .wait(delayMilliseconds: 0) }

    func answer(with result: Result<ClientInstruction, Error>) {
        pending?.resume(with: result)
        pending = nil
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
