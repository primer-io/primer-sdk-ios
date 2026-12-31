//
//  NolPayScreenTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// The header buttons the screen draws. A unit test's accessibility tree leaves out scroll view content,
/// so only the header outside the scroll view is checked here.
@available(iOS 15.0, *)
@MainActor
final class NolPayScreenTests: XCTestCase {

    func test_header_withTheDefaultDismissal_hasNoCloseButton() async {
        // When
        let identifiers = await headerIdentifiers(dismissalMechanism: [.gestures])

        // Then
        XCTAssertTrue(identifiers.contains(AccessibilityIdentifiers.Common.backButton), "\(identifiers)")
        XCTAssertFalse(identifiers.contains(AccessibilityIdentifiers.Common.closeButton), "\(identifiers)")
    }

    func test_header_withoutAnyDismissal_hasNoCloseButton() async {
        // When
        let identifiers = await headerIdentifiers(dismissalMechanism: [])

        // Then
        XCTAssertTrue(identifiers.contains(AccessibilityIdentifiers.Common.backButton), "\(identifiers)")
        XCTAssertFalse(identifiers.contains(AccessibilityIdentifiers.Common.closeButton), "\(identifiers)")
    }

    func test_header_withTheCloseButtonDismissal_hasTheCloseButton() async {
        // When
        let identifiers = await headerIdentifiers(dismissalMechanism: [.closeButton])

        // Then
        XCTAssertTrue(identifiers.contains(AccessibilityIdentifiers.Common.backButton), "\(identifiers)")
        XCTAssertTrue(identifiers.contains(AccessibilityIdentifiers.Common.closeButton), "\(identifiers)")
    }

    // MARK: - Helpers

    private func headerIdentifiers(dismissalMechanism: [DismissalMechanism]) async -> [String] {
        let checkoutScope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(dismissalMechanism: dismissalMechanism)),
            navigator: CheckoutNavigator()
        )
        let scope = DefaultNolPayScope(checkoutScope: checkoutScope, repository: MockNolPayRepository())
        return await renderedIdentifiers(of: NolPayScreen(scope: scope))
    }

    /// Hosts the view in a visible, non-key window (as `SwiftUIRenderProbe` does) and reads its accessibility tree.
    private func renderedIdentifiers(of view: some View) async -> [String] {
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
        return identifiers(in: controller.view)
    }

    private func identifiers(in element: NSObject) -> [String] {
        let children = element.accessibilityElements ?? (element as? UIView)?.subviews ?? []
        let own = (element as AnyObject).accessibilityIdentifier ?? nil
        return [own].compactMap { $0 } + children.compactMap { $0 as? NSObject }.flatMap(identifiers(in:))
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
