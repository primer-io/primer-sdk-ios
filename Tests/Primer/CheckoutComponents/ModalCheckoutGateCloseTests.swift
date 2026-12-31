//
//  ModalCheckoutGateCloseTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// A modal checkout that closes while the merchant decides starts no payment on a late answer.
/// Host dismiss, swipe and `PrimerCheckoutPresenter.dismiss` all end in the view's `onDisappear`. The test host
/// has no window scene and never shows a presented controller, so this hosts the checkout as a window's root.
@available(iOS 15.0, *)
@MainActor
final class ModalCheckoutGateCloseTests: XCTestCase {

    private let ideal = InternalPaymentMethod(id: "ideal", type: PrimerPaymentMethodType.adyenIDeal.rawValue, name: "iDEAL")
    private let webRedirect = MockProcessWebRedirectPaymentInteractor()
    private let gate = HeldGate()
    private var window: UIWindow?

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
    }

    override func tearDown() async throws {
        webRedirect.release()
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        // A closed checkout clears the container from a task of its own, so let it run before the next test.
        try await Task.sleep(nanoseconds: 100_000_000)
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_closingWhileTheMerchantDecidesOnAMethodScreen_startsNoPaymentOnALateContinue() async throws {
        let scope = try await makeScope()
        let method = DefaultWebRedirectScope(paymentMethodType: ideal.type, checkoutScope: scope, processWebRedirectInteractor: webRedirect)
        scope.paymentMethodScopeCache[ideal.type] = method
        scope.updateNavigationState(.paymentMethod(ideal.type))
        try await show(scope)

        method.submit()
        try await waitUntil { self.gate.decide != nil }
        try await closeAndAnswer()

        XCTAssertEqual(webRedirect.executeCallCount, 0)
        XCTAssertNotEqual(scope.navigationState, .processing)
    }

    func test_closingWhileTheMerchantDecidesOnAPick_opensNothingOnALateContinue() async throws {
        let scope = try await makeScope()
        scope.paymentMethodScopeCache[ideal.type] = DefaultWebRedirectScope(
            paymentMethodType: ideal.type, checkoutScope: scope, processWebRedirectInteractor: webRedirect
        )
        scope.updateNavigationState(.paymentMethodSelection)
        try await show(scope)

        scope.handlePaymentMethodSelection(ideal)
        try await waitUntil { self.gate.decide != nil }
        try await closeAndAnswer()

        XCTAssertEqual(webRedirect.executeCallCount, 0)
        XCTAssertEqual(scope.navigationState, .paymentMethodSelection)
        XCTAssertFalse(scope.isLaunchingPaymentMethod)
    }

    // The swipe is not locked while Adyen Klarna fetches its options, because the merchant is not asked yet.
    func test_closingWhileAdyenKlarnaFetchesItsOptions_asksTheMerchantNothing() async throws {
        let scope = try await makeScope()
        let interactor = MockProcessAdyenKlarnaPaymentInteractor()
        interactor.fetchPaymentOptionsResult = .success([AdyenKlarnaPaymentOption(id: "pay_now", name: "Pay Now")])
        interactor.holdsFetch = true
        let adyenKlarna = InternalPaymentMethod(id: "adyen-klarna", type: PrimerPaymentMethodType.adyenKlarna.rawValue, name: "Klarna")
        scope.paymentMethodScopeCache[adyenKlarna.type] = DefaultAdyenKlarnaScope(checkoutScope: scope, interactor: interactor)
        scope.updateNavigationState(.paymentMethodSelection)
        try await show(scope)

        scope.handlePaymentMethodSelection(adyenKlarna)
        try await waitUntil { interactor.fetchPaymentOptionsCallCount == 1 }
        close()
        try await Task.sleep(nanoseconds: 300_000_000)
        interactor.release()
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(gate.askCount, 0)
        XCTAssertEqual(interactor.executeCallCount, 0)
    }

    // A swipe while the merchant decides ends the checkout as Close does.
    func test_closingWhileTheMerchantDecides_reportsDismissedOnce() async throws {
        let scope = try await makeScope()
        let method = DefaultWebRedirectScope(paymentMethodType: ideal.type, checkoutScope: scope, processWebRedirectInteractor: webRedirect)
        scope.paymentMethodScopeCache[ideal.type] = method
        scope.updateNavigationState(.paymentMethod(ideal.type))
        var dismissedCount = 0
        try await show(scope) { if case .dismissed = $0 { dismissedCount += 1 } }

        method.submit()
        try await waitUntil { self.gate.decide != nil }
        try await closeAndAnswer()

        XCTAssertEqual(dismissedCount, 1)
    }

    // The presenter reports its own dismissal to its delegate, so the view reports none.
    func test_closingThePresenterSheetWhileTheMerchantDecides_startsNoPaymentAndReportsNothing() async throws {
        let scope = try await makeScope()
        let method = DefaultWebRedirectScope(paymentMethodType: ideal.type, checkoutScope: scope, processWebRedirectInteractor: webRedirect)
        scope.paymentMethodScopeCache[ideal.type] = method
        scope.updateNavigationState(.paymentMethod(ideal.type))
        var dismissedCount = 0
        try await show(scope, inPresenterSheet: PresenterSheet(isBeingDismissed: true)) { if case .dismissed = $0 { dismissedCount += 1 } }

        method.submit()
        try await waitUntil { self.gate.decide != nil }
        try await closeAndAnswer()

        XCTAssertEqual(webRedirect.executeCallCount, 0)
        XCTAssertEqual(dismissedCount, 0)
    }

    // A full-screen merchant screen over the presenter's sheet makes the checkout disappear without closing it.
    func test_aScreenTheMerchantPresentsOverThePresenterSheet_keepsTheDecision() async throws {
        let scope = try await makeScope()
        let method = DefaultWebRedirectScope(paymentMethodType: ideal.type, checkoutScope: scope, processWebRedirectInteractor: webRedirect)
        scope.paymentMethodScopeCache[ideal.type] = method
        scope.updateNavigationState(.paymentMethod(ideal.type))
        webRedirect.shouldHold = true
        try await show(scope, inPresenterSheet: PresenterSheet(isBeingDismissed: false))

        method.submit()
        try await waitUntil { self.gate.decide != nil }
        try await closeAndAnswer()
        try await waitUntil { self.webRedirect.executeCallCount == 1 }

        XCTAssertEqual(webRedirect.executeCallCount, 1, "The merchant's continue started no payment")
    }

    // A pop has no sheet swipe that drops the decision first, and both `onDisappear` and the close probe see it.
    func test_poppingWhileTheMerchantDecides_reportsDismissedOnceAndStartsNoPayment() async throws {
        let scope = try await makeScope()
        let method = DefaultWebRedirectScope(paymentMethodType: ideal.type, checkoutScope: scope, processWebRedirectInteractor: webRedirect)
        scope.paymentMethodScopeCache[ideal.type] = method
        scope.updateNavigationState(.paymentMethod(ideal.type))
        var dismissedCount = 0
        let navigation = UINavigationController(rootViewController: UIViewController())
        show(navigation)
        navigation.pushViewController(
            UIHostingController(rootView: makeCheckout(scope) { if case .dismissed = $0 { dismissedCount += 1 } }),
            animated: false
        )
        try await Task.sleep(nanoseconds: 300_000_000)

        method.submit()
        try await waitUntil { self.gate.decide != nil }
        navigation.popViewController(animated: false)
        try await Task.sleep(nanoseconds: 300_000_000)
        gate.decide?(.continuePaymentCreation())
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(webRedirect.executeCallCount, 0)
        XCTAssertEqual(dismissedCount, 1)
    }

    // The sheet observer, the close probe and `onDisappear` all see a sheet the app closes.
    func test_sheetStartingToCloseWhileTheMerchantDecides_reportsDismissedOnceAndStartsNoPayment() async throws {
        let scope = try await makeScope()
        let method = DefaultWebRedirectScope(paymentMethodType: ideal.type, checkoutScope: scope, processWebRedirectInteractor: webRedirect)
        scope.paymentMethodScopeCache[ideal.type] = method
        scope.updateNavigationState(.paymentMethod(ideal.type))
        var dismissedCount = 0
        let sheet = ClosingSheet(content: UIHostingController(rootView: makeCheckout(scope) { if case .dismissed = $0 { dismissedCount += 1 } }))
        show(sheet)
        try await Task.sleep(nanoseconds: 300_000_000)

        method.submit()
        try await waitUntil { self.gate.decide != nil }
        sheet.close()
        try await Task.sleep(nanoseconds: 300_000_000)
        gate.decide?(.continuePaymentCreation())
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(webRedirect.executeCallCount, 0)
        XCTAssertEqual(dismissedCount, 1)
    }

    // A swipe at any other time is the merchant's own sheet closing, as before.
    func test_closingWithoutAPendingDecision_reportsNothing() async throws {
        let scope = try await makeScope()
        scope.updateNavigationState(.paymentMethodSelection)
        var dismissedCount = 0
        try await show(scope) { if case .dismissed = $0 { dismissedCount += 1 } }

        close()
        try await Task.sleep(nanoseconds: 300_000_000)

        XCTAssertEqual(dismissedCount, 0)
    }

    // MARK: - Helpers

    /// Without a container the scope's own setup ends in `.failure`; waiting keeps it from overwriting the state a test sets.
    private func makeScope() async throws -> DefaultCheckoutScope {
        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator())
        )
        try await waitUntil { if case .failure = scope.navigationState { true } else { false } }
        scope.onBeforePaymentCreate = gate.handler
        return scope
    }

    /// - Parameter sheet: hosts the checkout in the controller `PrimerCheckoutPresenter` presents, inside a stand-in
    ///   for its presented sheet, since the test host presents nothing.
    private func show(
        _ scope: DefaultCheckoutScope,
        inPresenterSheet sheet: PresenterSheet? = nil,
        onCompletion: ((PrimerCheckoutState) -> Void)? = nil
    ) async throws {
        let checkout = makeCheckout(scope, onCompletion: onCompletion)
        if let sheet {
            let bridge = PrimerSwiftUIBridgeViewController(swiftUIView: checkout)
            sheet.addChild(bridge)
            sheet.view.addSubview(bridge.view)
            bridge.didMove(toParent: sheet)
            show(sheet)
        } else {
            show(UIHostingController(rootView: checkout))
        }
        try await Task.sleep(nanoseconds: 300_000_000)
    }

    private func show(_ root: UIViewController) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = root
        window.isHidden = false
        self.window = window
    }

    private func makeCheckout(_ scope: DefaultCheckoutScope, onCompletion: ((PrimerCheckoutState) -> Void)?) -> InternalCheckout {
        InternalCheckout(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(),
            theme: PrimerCheckoutTheme(),
            navigator: scope.checkoutNavigator,
            presentationContext: .direct,
            integrationType: .uiKit,
            handlers: CheckoutHandlers(onBeforePaymentCreate: nil, onShippingAddressChange: nil, onShippingOptionChange: nil),
            onCompletion: onCompletion,
            checkoutScope: scope
        )
    }

    private func close() {
        window?.isHidden = true
        window?.rootViewController = nil
    }

    private func closeAndAnswer() async throws {
        close()
        try await Task.sleep(nanoseconds: 300_000_000)
        gate.decide?(.continuePaymentCreation())
        try await Task.sleep(nanoseconds: 300_000_000)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

/// Stands in for the presented sheet: dismissed when the presenter closes it, still presented under a merchant screen.
@available(iOS 15.0, *)
private final class PresenterSheet: UIViewController {
    private let closing: Bool
    private let presenter = UIViewController()

    init(isBeingDismissed: Bool) {
        closing = isBeingDismissed
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isBeingDismissed: Bool { closing }
    override var presentingViewController: UIViewController? { presenter }
}

/// Counts the merchant's gate calls and keeps the decision handler, so the test answers late.
private final class HeldGate: @unchecked Sendable {
    private(set) var askCount = 0
    private(set) var decide: ((PrimerPaymentCreationDecision) -> Void)?

    var handler: BeforePaymentCreateHandler {
        { [self] _, decisionHandler in
            askCount += 1
            decide = decisionHandler
        }
    }
}
