//
//  ErrorScreenCloseButtonTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// With `.closeButton` the error screen has the Cancel the other screens have, as in the Drop-in, so a
/// shopper who cannot swipe the sheet away and has nothing to retry can still leave. The modal and the
/// presenter render it with `isInlineFlow: false`, the inline sheet with `true`. Inline, Cancel closes
/// only the sheet and the session stays.
@available(iOS 15.0, *)
@MainActor
final class ErrorScreenCloseButtonTests: XCTestCase {

  private var wasAccessibilityEnabled = false

  override func setUp() async throws {
    try await super.setUp()
    wasAccessibilityEnabled = AccessibilityRuntime.isEnabled
    AccessibilityRuntime.isEnabled = true
  }

  override func tearDown() async throws {
    AccessibilityRuntime.isEnabled = wasAccessibilityEnabled
    // A rendered `PrimerCheckout` sets up the shared containers.
    DependencyContainer.register(PrimerSettings() as PrimerSettingsProtocol)
    await ContainerTestHelpers.resetSharedContainer()
    try await super.tearDown()
  }

  func test_modalErrorScreen_withCloseButton_showsCancel() async {
    let identifiers = await errorScreenIdentifiers(of: failedScope(dismissalMechanism: [.closeButton]), isInlineFlow: false)

    XCTAssertTrue(identifiers.contains(AccessibilityIdentifiers.Common.closeButton), "\(identifiers)")
  }

  func test_inlineErrorScreen_withCloseButton_showsCancel() async {
    let identifiers = await errorScreenIdentifiers(of: failedScope(dismissalMechanism: [.closeButton]), isInlineFlow: true)

    XCTAssertTrue(identifiers.contains(AccessibilityIdentifiers.Common.closeButton), "\(identifiers)")
  }

  func test_errorScreen_withGesturesOnly_showsNoCancel() async {
    let identifiers = await errorScreenIdentifiers(of: failedScope(dismissalMechanism: [.gestures]), isInlineFlow: false)

    XCTAssertTrue(identifiers.contains(AccessibilityIdentifiers.Error.title), "\(identifiers)")
    XCTAssertFalse(identifiers.contains(AccessibilityIdentifiers.Common.closeButton), "\(identifiers)")
  }

  func test_errorScreen_withNoMechanism_showsNoCancel() async {
    let identifiers = await errorScreenIdentifiers(of: failedScope(dismissalMechanism: []), isInlineFlow: false)

    XCTAssertTrue(identifiers.contains(AccessibilityIdentifiers.Error.title), "\(identifiers)")
    XCTAssertFalse(identifiers.contains(AccessibilityIdentifiers.Common.closeButton), "\(identifiers)")
  }

  func test_cancelOnTheErrorScreen_endsTheCheckout() throws {
    // Given
    let scope = failedScope(dismissalMechanism: [.closeButton])
    let cancel = try XCTUnwrap(factory(for: scope, isInlineFlow: false).closeAction)

    // When
    cancel()

    // Then
    XCTAssertEqual(scope.navigationState, .dismissed)
    guard case .dismissed = scope.currentState else {
      return XCTFail("Expected .dismissed, got \(scope.currentState)")
    }
  }

  func test_cancelOnTheInlineErrorScreen_closesTheSheetAndKeepsTheSession() throws {
    // Given
    let scope = failedScope(dismissalMechanism: [.closeButton])
    let cancel = try XCTUnwrap(factory(for: scope, isInlineFlow: true).closeAction)

    // When
    cancel()

    // Then - the selection state closes the inline sheet, as every other inline Cancel does
    XCTAssertEqual(scope.navigationState, .paymentMethodSelection)
    if case .dismissed = scope.currentState { XCTFail("Cancel ended the inline session") }
  }

  // MARK: - Init error screen

  func test_initErrorScreen_withCloseButton_showsCancel() async throws {
    let texts = try await initErrorScreenTexts(dismissalMechanism: [.closeButton])

    XCTAssertTrue(texts.contains(CheckoutComponentsStrings.retryButton), "\(texts)")
    XCTAssertTrue(texts.contains(AccessibilityIdentifiers.Common.closeButton), "\(texts)")
  }

  func test_initErrorScreen_withGesturesOnly_showsNoCancel() async throws {
    let texts = try await initErrorScreenTexts(dismissalMechanism: [.gestures])

    XCTAssertTrue(texts.contains(CheckoutComponentsStrings.retryButton), "\(texts)")
    XCTAssertFalse(texts.contains(AccessibilityIdentifiers.Common.closeButton), "\(texts)")
  }

  func test_initErrorScreen_withNoMechanism_showsNoCancel() async throws {
    let texts = try await initErrorScreenTexts(dismissalMechanism: [])

    XCTAssertTrue(texts.contains(CheckoutComponentsStrings.retryButton), "\(texts)")
    XCTAssertFalse(texts.contains(AccessibilityIdentifiers.Common.closeButton), "\(texts)")
  }

  func test_cancelOnTheInitErrorScreen_endsTheCheckoutOnce() throws {
    // Given
    var outcomes: [PrimerCheckoutState] = []
    let checkout = InternalCheckout(
      clientToken: TestData.Tokens.valid,
      settings: PrimerSettings(uiOptions: PrimerUIOptions(dismissalMechanism: [.closeButton])),
      theme: PrimerCheckoutTheme(),
      navigator: CheckoutNavigator(coordinator: CheckoutCoordinator()),
      presentationContext: .direct,
      integrationType: .uiKit,
      handlers: CheckoutHandlers(onBeforePaymentCreate: nil, onShippingAddressChange: nil, onShippingOptionChange: nil),
      onCompletion: { outcomes.append($0) }
    )
    let cancel = try XCTUnwrap(checkout.closeAction)

    // When
    cancel()
    cancel()

    // Then - the presenter closes its sheet and calls didDismiss on this `.dismissed`
    XCTAssertEqual(outcomes.count, 1)
    guard case .dismissed = outcomes.first else { return XCTFail("Expected .dismissed, got \(outcomes)") }
  }

  // MARK: - Helpers

  private func failedScope(dismissalMechanism: [DismissalMechanism]) -> DefaultCheckoutScope {
    let scope = DefaultCheckoutScope(
      clientToken: TestData.Tokens.valid,
      settings: PrimerSettings(uiOptions: PrimerUIOptions(dismissalMechanism: dismissalMechanism)),
      navigator: CheckoutNavigator(coordinator: CheckoutCoordinator())
    )
    scope.handlePaymentError(.unknown(message: "declined"))
    return scope
  }

  private func factory(for scope: DefaultCheckoutScope, isInlineFlow: Bool) -> FlowScreenFactory {
    FlowScreenFactory(scope: scope, theme: PrimerCheckoutTheme(), onCompletion: nil, isInlineFlow: isInlineFlow)
  }

  /// Hosts the scope's current screen in a visible, non-key window and reads its accessibility tree.
  private func errorScreenIdentifiers(of scope: DefaultCheckoutScope, isInlineFlow: Bool) async -> [String] {
    let controller = UIHostingController(rootView: factory(for: scope, isInlineFlow: isInlineFlow).view(for: scope.navigationState))
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    window.rootViewController = controller
    window.isHidden = false
    defer {
      window.isHidden = true
      window.rootViewController = nil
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

  private func labels(in element: NSObject) -> [String] {
    let children = element.accessibilityElements ?? (element as? UIView)?.subviews ?? []
    return [element.accessibilityLabel].compactMap { $0 } + children.compactMap { $0 as? NSObject }.flatMap(labels(in:))
  }

  /// The test token fails the SDK setup, so the checkout lands on its init error screen. Returns the
  /// screen's accessibility identifiers and labels once the merchant has heard of the failure.
  private func initErrorScreenTexts(dismissalMechanism: [DismissalMechanism]) async throws -> [String] {
    var hasFailed = false
    let settings = PrimerSettings(uiOptions: PrimerUIOptions(dismissalMechanism: dismissalMechanism))
    let controller = UIHostingController(rootView: PrimerCheckout(clientToken: TestData.Tokens.valid, primerSettings: settings) {
      if case .failure = $0 { hasFailed = true }
    })
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    window.rootViewController = controller
    window.isHidden = false
    defer {
      window.isHidden = true
      window.rootViewController = nil
    }
    let deadline = Date().addingTimeInterval(10)
    while !hasFailed, Date() < deadline {
      controller.view.layoutIfNeeded()
      try await Task.sleep(nanoseconds: 50_000_000)
    }
    XCTAssertTrue(hasFailed, "The SDK setup did not fail")
    controller.view.layoutIfNeeded()
    try await Task.sleep(nanoseconds: 300_000_000)
    controller.view.layoutIfNeeded()
    return identifiers(in: controller.view) + labels(in: controller.view)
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
