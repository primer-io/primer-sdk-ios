//
//  SingleMethodCloseButtonTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// A lone method that pays once picked waits for the merchant on the launch loading view or, after a Retry, on the
/// error screen, and neither has a way back to a list. With `.closeButton` the shopper can still close the checkout.
@available(iOS 15.0, *)
@MainActor
final class SingleMethodCloseButtonTests: XCTestCase {

    private let ideal = InternalPaymentMethod(id: "ideal", type: PrimerPaymentMethodType.adyenIDeal.rawValue, name: "iDEAL")
    private let webRedirect = MockProcessWebRedirectPaymentInteractor()
    private let closeButton = AccessibilityIdentifiers.Common.closeButton
    private let heldDecision = HeldDecision()

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
    }

    override func tearDown() async throws {
        webRedirect.release()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_launchLoading_whileTheMerchantDecides_withCloseButton_showsIt() async throws {
        for isInitScreenEnabled in [true, false] {
            let scope = try await makeScope([.closeButton], isInitScreenEnabled: isInitScreenEnabled)
            try await waitAtTheLaunchGate(scope)

            let shown = await showsCloseButton(factory(scope).view(for: .loading))

            XCTAssertTrue(shown, "init screen \(isInitScreenEnabled)")
        }
    }

    func test_launchLoading_whileTheMerchantDecides_withoutCloseButton_showsNone() async throws {
        let scope = try await makeScope([.gestures])
        try await waitAtTheLaunchGate(scope)

        let shown = await showsCloseButton(factory(scope).view(for: .loading))

        XCTAssertFalse(shown)
        XCTAssertNil(factory(scope).closeAction)
    }

    func test_loadingBeforeTheMethodsLoad_showsNoCloseButton() async throws {
        let scope = try await makeScope([.closeButton], isInitScreenEnabled: true)

        let shown = await showsCloseButton(factory(scope).view(for: .loading))

        XCTAssertFalse(shown)
    }

    // A handler that returns without keeping `decide` ends the wait with nothing opened, as Drop-in's loading screen stays.
    func test_launchLoading_afterTheMerchantDropsTheDecision_keepsLoadingAndTheCloseButton() async throws {
        defer { SDKSessionHelper.tearDown() }
        for isInitScreenEnabled in [true, false] {
            let scope = try await makeReadyScope([.closeButton], isInitScreenEnabled: isInitScreenEnabled)
            let dropped = HeldDecision()
            scope.onBeforePaymentCreate = { _, _ in dropped.wasAsked = true }
            scope.updateNavigationState(.loading)
            scope.handlePaymentMethodSelection(ideal)
            let deadline = Date().addingTimeInterval(10)
            while !dropped.wasAsked || scope.isLaunchingPaymentMethod, Date() < deadline {
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            XCTAssertEqual(scope.navigationState, .loading)

            let shown = await shownIdentifiers(factory(scope).view(for: .loading))

            XCTAssertTrue(shown.contains(closeButton), "init screen \(isInitScreenEnabled)")
            XCTAssertTrue(shown.contains(AccessibilityIdentifiers.Common.loadingIndicator), "init screen \(isInitScreenEnabled)")
        }
    }

    func test_closeWhileTheMerchantDecides_closesTheCheckoutAndALateAnswerStartsNothing() async throws {
        let scope = try await makeScope([.closeButton])
        try await waitAtTheLaunchGate(scope)

        factory(scope).closeAction?()
        heldDecision.handler?(.continuePaymentCreation())
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(scope.navigationState, .dismissed)
        XCTAssertFalse(scope.isLaunchingPaymentMethod)
        XCTAssertEqual(webRedirect.executeCallCount, 0)
    }

    func test_errorScreenOfALoneMethod_withCloseButton_showsIt() async throws {
        let scope = try await makeScope([.closeButton])

        let shown = await showsCloseButton(factory(scope).view(for: .failure(PrimerError.unknown())))

        XCTAssertTrue(shown)
    }

    // As Cancel on the Drop-in's result screens, next to "Choose other payment method".
    func test_errorScreenWithOtherMethods_withCloseButton_showsIt() async throws {
        let scope = try await makeScope([.closeButton])
        scope.availablePaymentMethods.append(InternalPaymentMethod(id: "card", type: PrimerPaymentMethodType.paymentCard.rawValue, name: "Card"))

        let shown = await showsCloseButton(factory(scope).view(for: .failure(PrimerError.unknown())))

        XCTAssertTrue(shown)
    }

    // MARK: - Helpers

    /// Without a container the scope's own setup ends in `.failure`; waiting keeps it from overwriting the state a test sets.
    private func makeScope(_ dismissalMechanism: [DismissalMechanism], isInitScreenEnabled: Bool = false) async throws -> DefaultCheckoutScope {
        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: isInitScreenEnabled, dismissalMechanism: dismissalMechanism)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator())
        )
        let settled = Date().addingTimeInterval(10)
        while scope.navigationState == .loading, Date() < settled {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        scope.availablePaymentMethods = [ideal]
        scope.paymentMethodScopeCache[ideal.type] = DefaultWebRedirectScope(
            paymentMethodType: ideal.type, checkoutScope: scope, processWebRedirectInteractor: webRedirect
        )
        return scope
    }

    /// A scope whose methods loaded, as when the lone method's launch starts. Pair with `SDKSessionHelper.tearDown()`.
    private func makeReadyScope(_ dismissalMechanism: [DismissalMechanism], isInitScreenEnabled: Bool) async throws -> DefaultCheckoutScope {
        SDKSessionHelper.setUp()
        await DIContainer.setContainer(try await ContainerTestHelpers.createTestContainer(apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration))
        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: isInitScreenEnabled, dismissalMechanism: dismissalMechanism)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator())
        )
        _ = try await awaitValue(scope.state, matching: { if case .ready = $0 { true } else { false } }, timeout: 10)
        scope.availablePaymentMethods = [ideal]
        scope.paymentMethodScopeCache[ideal.type] = DefaultWebRedirectScope(
            paymentMethodType: ideal.type, checkoutScope: scope, processWebRedirectInteractor: webRedirect
        )
        return scope
    }

    /// Keeps the merchant's decision handler, because a dropped one ends the gate.
    private func waitAtTheLaunchGate(_ scope: DefaultCheckoutScope) async throws {
        scope.updateNavigationState(.loading)
        scope.onBeforePaymentCreate = { [heldDecision] _, decisionHandler in heldDecision.handler = decisionHandler }
        scope.handlePaymentMethodSelection(ideal)
        _ = try await awaitValue(scope.isAwaitingPaymentDecisionStream, equalTo: true, timeout: 10)
    }

    private func factory(_ scope: DefaultCheckoutScope) -> FlowScreenFactory {
        FlowScreenFactory(scope: scope, theme: PrimerCheckoutTheme(), onCompletion: nil, isInlineFlow: false)
    }

    /// Hosts the view in a visible, non-key window (as `SwiftUIRenderProbe` does) and looks for the close button
    /// in its accessibility tree. A unit test host does not run the button's action on activation.
    private func showsCloseButton(_ view: some View) async -> Bool {
        await shownIdentifiers(view).contains(closeButton)
    }

    private func shownIdentifiers(_ view: some View) async -> [String] {
        let wasEnabled = AccessibilityRuntime.isEnabled
        AccessibilityRuntime.isEnabled = true
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let controller = UIHostingController(rootView: view)
        window.rootViewController = controller
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
            AccessibilityRuntime.isEnabled = wasEnabled
        }
        controller.view.layoutIfNeeded()
        try? await Task.sleep(nanoseconds: 300_000_000)
        controller.view.layoutIfNeeded()
        return identifiers(in: controller.view)
    }

    private func identifiers(in element: NSObject) -> [String] {
        let children = element.accessibilityElements ?? (element as? UIView)?.subviews ?? []
        let own = (element as AnyObject).accessibilityIdentifier ?? nil
        return [own].compactMap { $0 } + children.compactMap { $0 as? NSObject }.flatMap(identifiers(in:))
    }
}

private final class HeldDecision: @unchecked Sendable {
    var handler: ((PrimerPaymentCreationDecision) -> Void)?
    var wasAsked = false
}

/// SwiftUI builds no accessibility tree while the accessibility runtime is off, as on a fresh simulator.
private enum AccessibilityRuntime {
    static var isEnabled: Bool {
        get { symbol("_AXSApplicationAccessibilityEnabled", as: (@convention(c) () -> Bool).self)?() ?? false }
        set { symbol("_AXSApplicationAccessibilitySetEnabled", as: (@convention(c) (Bool) -> Void).self)?(newValue) }
    }

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        dlsym(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), name).map { unsafeBitCast($0, to: type) }
    }
}
