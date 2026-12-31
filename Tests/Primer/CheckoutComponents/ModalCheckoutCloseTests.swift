//
//  ModalCheckoutCloseTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// An app that closes the modal checkout stops the payment method still running, as the inline session does.
/// A checkout only covered by a pushed screen keeps it running. The test host has no window scene and never shows a
/// presented controller, so this hosts the checkout in a window.
@available(iOS 15.0, *)
@MainActor
final class ModalCheckoutCloseTests: XCTestCase {

    private let repository = MockWebRedirectRepository()
    private var window: UIWindow?

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        // A closed checkout clears the container from a task of its own, so let it run before the next test.
        try await Task.sleep(nanoseconds: 100_000_000)
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_checkoutViewGoingAway_stopsTheRunningPaymentMethod() async throws {
        // Given
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = try await UIHostingController(rootView: makeCheckout())
        window.isHidden = false
        self.window = window
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(repository.cancelPollingCallCount, 0)

        // When
        window.isHidden = true
        window.rootViewController = nil

        // Then
        try await waitUntil { self.repository.cancelPollingCallCount > 0 }
        XCTAssertEqual(repository.cancelPollingCallCount, 1)
    }

    func test_screenPushedOverTheCheckout_keepsTheMethodRunningUntilTheCheckoutIsGone() async throws {
        // Given
        let navigation = try await UINavigationController(rootViewController: UIHostingController(rootView: makeCheckout()))
        show(navigation)
        try await Task.sleep(nanoseconds: 300_000_000)

        // When
        navigation.pushViewController(UIViewController(), animated: false)
        try await Task.sleep(nanoseconds: 300_000_000)

        // Then
        XCTAssertEqual(repository.cancelPollingCallCount, 0)

        // When - the app drops the checkout for good
        navigation.setViewControllers([UIViewController()], animated: false)

        // Then
        try await waitUntil { self.repository.cancelPollingCallCount > 0 }
        XCTAssertEqual(repository.cancelPollingCallCount, 1)
    }

    func test_sheetStartingToClose_stopsTheRunningPaymentMethodAtOnce() async throws {
        // Given - the app keeps the sheet's controller, so SwiftUI releases none of the checkout's state
        let sheet = try await ClosingSheet(content: UIHostingController(rootView: makeCheckout()))
        show(sheet)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(repository.cancelPollingCallCount, 0)

        // When
        sheet.close()

        // Then
        XCTAssertEqual(repository.cancelPollingCallCount, 1)
    }

    func test_checkoutRemovedByTheViewAroundIt_stopsTheRunningPaymentMethod() async throws {
        // Given
        let host = try await CheckoutHost(checkout: makeCheckout())
        show(UIHostingController(rootView: host))
        try await Task.sleep(nanoseconds: 300_000_000)

        // When
        host.toggle.isShown = false

        // Then
        try await waitUntil { self.repository.cancelPollingCallCount > 0 }
        XCTAssertEqual(repository.cancelPollingCallCount, 1)
    }

    func test_otherTabSelected_keepsTheMethodRunning() async throws {
        // Given
        let tabs = UITabBarController()
        tabs.viewControllers = try await [UIHostingController(rootView: makeCheckout()), UIViewController()]
        show(tabs)
        try await Task.sleep(nanoseconds: 300_000_000)

        // When
        tabs.selectedIndex = 1
        try await Task.sleep(nanoseconds: 300_000_000)

        // Then
        XCTAssertEqual(repository.cancelPollingCallCount, 0)
    }

    func test_presenterSheetGoingAway_stopsTheRunningPaymentMethod() async throws {
        // Given - the checkout inside the bridge PrimerCheckoutPresenter shows as its sheet
        try await show(PrimerSwiftUIBridgeViewController(swiftUIView: makeCheckout()))
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(repository.cancelPollingCallCount, 0)

        // When
        window?.isHidden = true
        window?.rootViewController = nil

        // Then
        try await waitUntil { self.repository.cancelPollingCallCount > 0 }
        XCTAssertEqual(repository.cancelPollingCallCount, 1)
    }

    // MARK: - Helpers

    private func show(_ root: UIViewController) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = root
        window.isHidden = false
        self.window = window
    }

    /// A checkout already past initialization, on a redirect method whose polling the test watches.
    private func makeCheckout() async throws -> InternalCheckout {
        let navigator = CheckoutNavigator(coordinator: CheckoutCoordinator())
        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: navigator
        )
        // Without a container the scope's own setup ends in `.failure`; wait so it cannot overwrite the state set below.
        try await waitUntil { if case .failure = scope.navigationState { true } else { false } }
        scope.paymentMethodScopeCache["ADYEN_SOFORT"] = DefaultWebRedirectScope(
            paymentMethodType: "ADYEN_SOFORT",
            checkoutScope: scope,
            processWebRedirectInteractor: MockProcessWebRedirectPaymentInteractor(),
            repository: repository
        )
        scope.updateNavigationState(.paymentMethod("ADYEN_SOFORT"))
        return InternalCheckout(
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
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }
}

/// An app view that shows the checkout behind an `if`.
@available(iOS 15.0, *)
private struct CheckoutHost: View {
    final class Toggle: ObservableObject {
        @Published var isShown = true
    }

    @ObservedObject var toggle = Toggle()
    let checkout: InternalCheckout

    var body: some View {
        if toggle.isShown { checkout } else { Color.clear }
    }
}
