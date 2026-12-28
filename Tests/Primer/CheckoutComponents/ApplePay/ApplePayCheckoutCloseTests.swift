//
//  ApplePayCheckoutCloseTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import PassKit
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// A checkout closed while Apple Pay gets ready opens no Apple Pay sheet, from the host's close down to the payment.
/// The presenter and the modal close without `.dismissed`, so only their close hook stops it. The test host has no
/// window scene and never shows a presented controller, so this hosts the checkout in a window.
@available(iOS 15.0, *)
@MainActor
final class ApplePayCheckoutCloseTests: XCTestCase {

    private let sheet = MockApplePayPresentationManager()
    private let update = NetworkSelectionGate()
    private var window: UIWindow?

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
    }

    override func tearDown() async throws {
        PrimerCheckoutPresenter.shared.delegate = nil
        PrimerCheckoutPresenter.shared.activeNavigator = nil
        await update.release()
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        // A closed checkout clears the container from a task of its own, so let it run before the next test.
        try await Task.sleep(nanoseconds: 100_000_000)
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_presenterSheetClosing_whileApplePayGetsReady_opensNoApplePaySheet() async throws {
        let (checkout, applePay) = try await makeCheckoutOnApplePay()
        show(PrimerSwiftUIBridgeViewController(swiftUIView: checkout))
        try await waitForHeldSelections(1, on: update)

        window?.isHidden = true
        window?.rootViewController = nil
        try await assertNoApplePaySheet(after: applePay)
    }

    // The app keeps the sheet's controller, so only the close probe stops the payment.
    func test_modalCheckoutSheetClosing_whileApplePayGetsReady_opensNoApplePaySheet() async throws {
        let (checkout, applePay) = try await makeCheckoutOnApplePay()
        let sheet = ClosingSheet(content: UIHostingController(rootView: checkout))
        show(sheet)
        try await waitForHeldSelections(1, on: update)

        sheet.close()
        try await assertNoApplePaySheet(after: applePay)
    }

    // The presenter owes no outcome while the sheet is open, so only the close stops the shopper from paying.
    func test_presenterDismiss_whileTheApplePaySheetIsOpen_dismissesItAndCreatesNoPayment() async throws {
        let scope = try await ContainerTestHelpers.createReadyCheckoutScope()
        scope.onBeforePaymentCreate = nil
        let interactor = CountingApplePayInteractor()
        let container = try await ContainerTestHelpers.createTestContainer(apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration)
        _ = try await container.register(ProcessApplePayPaymentInteractor.self).asSingleton().with { _ in interactor }
        await DIContainer.setContainer(container)
        var applePayDelegate: PKPaymentAuthorizationControllerDelegate?
        sheet.onPresent = { _, presented in
            applePayDelegate = presented
            return .success(())
        }
        let applePay = DefaultApplePayScope(
            checkoutScope: scope,
            applePayPresentationManager: sheet,
            applePayRequestFactory: { _ in
                ApplePayRequest(
                    currency: Currency(code: "GBP", decimalDigits: 2),
                    merchantIdentifier: ApplePayTestData.Constants.merchantIdentifier,
                    countryCode: .gb,
                    items: []
                )
            }
        )
        let type = PrimerPaymentMethodType.applePay.rawValue
        scope.paymentMethodScopeCache[type] = applePay
        scope.updateNavigationState(.paymentMethod(type))
        let checkout = InternalCheckout(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(),
            theme: PrimerCheckoutTheme(),
            navigator: scope.checkoutNavigator,
            presentationContext: .direct,
            integrationType: .uiKit,
            handlers: CheckoutHandlers(onBeforePaymentCreate: nil, onShippingAddressChange: nil, onShippingOptionChange: nil),
            onCompletion: nil,
            checkoutScope: scope
        )
        let presented = PresentedSheet(content: PrimerSwiftUIBridgeViewController(swiftUIView: checkout))
        show(presented)
        let delegate = MockPrimerCheckoutPresenterDelegate()
        PrimerCheckoutPresenter.shared.delegate = delegate
        PrimerCheckoutPresenter.shared.activeCheckoutController = presented
        PrimerCheckoutPresenter.shared.activeNavigator = scope.checkoutNavigator
        applePay.submit()
        try await waitUntil { self.sheet.presentCallCount > 0 }

        PrimerCheckoutPresenter.dismiss(animated: false)
        try await Task.sleep(nanoseconds: 300_000_000)
        let dismissCountAfterTheClose = sheet.sheet.dismissCallCount
        var results: [PKPaymentAuthorizationResult] = []
        applePayDelegate?.paymentAuthorizationController?(sheet.sheet, didAuthorizePayment: SharedMockPKPayment()) { results.append($0) }
        await Task.yield()

        XCTAssertEqual(sheet.presentCallCount, 1, "The screen and the app each started a payment")
        XCTAssertEqual(dismissCountAfterTheClose, 1, "The Apple Pay sheet stayed open under the closed checkout")
        XCTAssertEqual(interactor.executeCount, 0, "An authorization after the presenter closed created a payment")
        XCTAssertEqual(results.map(\.status), [.failure])
        XCTAssertEqual(delegate.didDismissCallCount, 1)
        XCTAssertEqual(delegate.didCompleteWithSuccessCallCount, 0)
        XCTAssertEqual(delegate.didFailWithErrorCallCount, 0)
    }

    // MARK: - Helpers

    /// A checkout past initialization on the Apple Pay screen, which submits at once and holds in the client-session
    /// update that runs before the Apple Pay sheet opens.
    private func makeCheckoutOnApplePay() async throws -> (InternalCheckout, DefaultApplePayScope) {
        let navigator = CheckoutNavigator(coordinator: CheckoutCoordinator())
        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: navigator
        )
        // Without a container the scope's own setup ends in `.failure`; wait so it cannot overwrite the state set below.
        try await waitUntil { if case .failure = scope.navigationState { true } else { false } }
        let actions = MockClientSessionActionsModule()
        actions.onSelectPaymentMethod = { [update] in await update.wait() }
        sheet.onPresent = { _, _ in .failure(TestError.unknown) }
        let applePay = DefaultApplePayScope(
            checkoutScope: scope,
            applePayPresentationManager: sheet,
            clientSessionActionsFactory: { actions },
            applePayRequestFactory: { _ in
                ApplePayRequest(
                    currency: Currency(code: "GBP", decimalDigits: 2),
                    merchantIdentifier: ApplePayTestData.Constants.merchantIdentifier,
                    countryCode: .gb,
                    items: []
                )
            }
        )
        let type = PrimerPaymentMethodType.applePay.rawValue
        scope.paymentMethodScopeCache[type] = applePay
        scope.updateNavigationState(.paymentMethod(type))
        let checkout = InternalCheckout(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(),
            theme: PrimerCheckoutTheme(),
            navigator: navigator,
            presentationContext: .direct,
            integrationType: .uiKit,
            handlers: CheckoutHandlers(onBeforePaymentCreate: nil, onShippingAddressChange: nil, onShippingOptionChange: nil),
            onCompletion: nil,
            checkoutScope: scope
        )
        return (checkout, applePay)
    }

    private func assertNoApplePaySheet(after applePay: DefaultApplePayScope, line: UInt = #line) async throws {
        try await Task.sleep(nanoseconds: 300_000_000)
        await update.release()
        await applePay.paymentTask?.value

        XCTAssertEqual(sheet.presentCallCount, 0, "The Apple Pay sheet opened after the checkout closed", line: line)
    }

    private func show(_ root: UIViewController) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = root
        window.isHidden = false
        self.window = window
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

/// Counts the payments that reach the backend.
@available(iOS 15.0, *)
private final class CountingApplePayInteractor: ProcessApplePayPaymentInteractor {
    private(set) var executeCount = 0

    func execute(payment _: PKPayment) async throws -> PaymentResult {
        executeCount += 1
        throw TestError.unknown
    }
}

/// The sheet the presenter presents. The test host presents nothing, so this closes itself when the presenter dismisses
/// it, as the app's controller closes the sheet it presented, by taking it out of its window.
private final class PresentedSheet: UIViewController {
    private var isClosing = false

    init(content: UIViewController) {
        super.init(nibName: nil, bundle: nil)
        addChild(content)
        view.addSubview(content.view)
        content.view.frame = view.bounds
        content.didMove(toParent: self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isBeingDismissed: Bool { isClosing }

    override func dismiss(animated _: Bool, completion: (() -> Void)? = nil) {
        // UIKit dismisses what a removed root presented, which comes back here.
        guard !isClosing else { return completion?() ?? () }
        isClosing = true
        view.window?.isHidden = true
        view.window?.rootViewController = nil
        completion?()
    }
}
