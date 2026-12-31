//
//  FormRedirectScreenTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// The header buttons the BLIK, MB WAY and OVO form draws. A unit test's accessibility tree leaves out scroll view
/// content, so only the header outside the scroll view is checked here. The screen's identifier covers its
/// children's, so the buttons are told apart by their labels.
@available(iOS 15.0, *)
@MainActor
final class FormRedirectScreenTests: XCTestCase {

    override func tearDown() async throws {
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_header_withTheDefaultDismissal_hasNoCloseButton() async {
        // When
        let labels = await headerLabels(dismissalMechanism: [.gestures])

        // Then
        XCTAssertTrue(labels.contains(CheckoutComponentsStrings.a11yBack), "\(labels)")
        XCTAssertFalse(labels.contains(CheckoutComponentsStrings.a11yCancel), "\(labels)")
    }

    func test_header_withoutAnyDismissal_hasNoCloseButton() async {
        // When
        let labels = await headerLabels(dismissalMechanism: [])

        // Then
        XCTAssertTrue(labels.contains(CheckoutComponentsStrings.a11yBack), "\(labels)")
        XCTAssertFalse(labels.contains(CheckoutComponentsStrings.a11yCancel), "\(labels)")
    }

    func test_header_withTheCloseButtonDismissal_hasTheCloseButton() async {
        // When
        let labels = await headerLabels(dismissalMechanism: [.closeButton])

        // Then
        XCTAssertTrue(labels.contains(CheckoutComponentsStrings.a11yBack), "\(labels)")
        XCTAssertTrue(labels.contains(CheckoutComponentsStrings.a11yCancel), "\(labels)")
    }

    // MARK: - Helpers

    private func headerLabels(dismissalMechanism: [DismissalMechanism]) async -> [String] {
        let checkoutScope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(dismissalMechanism: dismissalMechanism)),
            navigator: CheckoutNavigator()
        )
        let scope = DefaultFormRedirectScope(
            paymentMethodType: PrimerPaymentMethodType.adyenBlik.rawValue,
            checkoutScope: checkoutScope,
            processPaymentInteractor: MockProcessFormRedirectPaymentInteractor()
        )
        return await renderedLabels(of: FormRedirectScreen(scope: scope, state: PrimerFormRedirectState()))
    }

    /// Hosts the view in a visible, non-key window (as `SwiftUIRenderProbe` does) and reads its accessibility tree.
    private func renderedLabels(of view: some View) async -> [String] {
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
        try? await Task.sleep(nanoseconds: 200_000_000)
        controller.view.layoutIfNeeded()
        return labels(in: controller.view)
    }

    private func labels(in element: NSObject) -> [String] {
        let children = element.accessibilityElements ?? (element as? UIView)?.subviews ?? []
        return [element.accessibilityLabel].compactMap { $0 } + children.compactMap { $0 as? NSObject }.flatMap(labels(in:))
    }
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
