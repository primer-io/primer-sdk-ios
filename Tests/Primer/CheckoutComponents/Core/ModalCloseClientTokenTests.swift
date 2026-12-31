//
//  ModalCloseClientTokenTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// The modal checkout's close keeps the client token of a payment that completes outside `.processing`.
/// The close ends in the view's `onDisappear`, so this hosts the checkout as a window's root, as ModalCheckoutGateCloseTests does.
@available(iOS 15.0, *)
@MainActor
final class ModalCloseClientTokenTests: XCTestCase {

    /// Any late reader of the client token, such as analytics, clears one that does not decode.
    private let clientToken = MockAppState.mockClientToken
    private var window: UIWindow?

    override func setUp() async throws {
        try await super.setUp()
        PrimerInternal.shared.checkoutSessionId = nil
        await ContainerTestHelpers.resetSharedContainer()
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        PrimerAPIConfigurationModule.resetSession()
        // A closed checkout clears the container from a task of its own, so let it run before the next test.
        try await Task.sleep(nanoseconds: 100_000_000)
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_close_whileApplePayOrAchCompletes_keepsTheClientToken() async throws {
        let scope = try await makeScope()
        scope.updateNavigationState(.paymentMethod(PrimerPaymentMethodType.applePay.rawValue))
        scope.isCompletingPayment = true

        try await closeCheckout(scope)

        XCTAssertEqual(AppState.current.clientToken, clientToken)
    }

    func test_close_onAMethodScreenBeforeTheyPay_clearsTheClientToken() async throws {
        let scope = try await makeScope()
        scope.updateNavigationState(.paymentMethod(PrimerPaymentMethodType.applePay.rawValue))

        try await closeCheckout(scope)

        XCTAssertNil(AppState.current.clientToken)
    }

    // MARK: - Helpers

    /// Without a container the scope's own setup ends in `.failure`; waiting keeps it from overwriting the state a test sets.
    private func makeScope() async throws -> DefaultCheckoutScope {
        let scope = DefaultCheckoutScope(
            clientToken: clientToken,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator())
        )
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if case .failure = scope.navigationState { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        return scope
    }

    private func closeCheckout(_ scope: DefaultCheckoutScope) async throws {
        let checkout = InternalCheckout(
            clientToken: clientToken,
            settings: PrimerSettings(),
            theme: PrimerCheckoutTheme(),
            navigator: scope.checkoutNavigator,
            presentationContext: .direct,
            integrationType: .uiKit,
            handlers: CheckoutHandlers(onBeforePaymentCreate: nil, onShippingAddressChange: nil, onShippingOptionChange: nil),
            onCompletion: nil,
            checkoutScope: scope
        )
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UIHostingController(rootView: checkout)
        window.isHidden = false
        self.window = window
        try await Task.sleep(nanoseconds: 300_000_000)
        AppState.current.clientToken = clientToken

        window.isHidden = true
        window.rootViewController = nil
        try await Task.sleep(nanoseconds: 300_000_000)
    }
}
