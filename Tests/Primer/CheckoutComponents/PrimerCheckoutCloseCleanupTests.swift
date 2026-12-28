//
//  PrimerCheckoutCloseCleanupTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// A close releases what the initializer that ran `initialize()` set up, although a parent update built a new view value
/// with a new initializer since: the close probe for a SwiftUI host, `onDisappear` for the presenter's sheet.
@available(iOS 15.0, *)
@MainActor
final class PrimerCheckoutCloseCleanupTests: XCTestCase {

  private enum Host { case swiftUI, presenter }

  private let clientToken = MockAppState.mockClientToken
  /// No other test uses it, so a checkout an earlier test left cannot clear it. It must decode, or any read of the token clears it.
  private let newerClientToken = IPay88TestData.requiredActionToken(["accessToken": "newer-checkout"])
  private let model = Model()
  private let navigator = CheckoutNavigator(coordinator: CheckoutCoordinator())
  private var host: UIViewController?
  private var window: UIWindow?

  override func setUp() async throws {
    try await super.setUp()
    await ContainerTestHelpers.resetSharedContainer()
    let apiClient = MockPrimerAPIClient()
    apiClient.mockedNetworkDelay = 0
    apiClient.fetchConfigurationResult = (Mocks.createMockAPIConfiguration(clientSession: nil, paymentMethods: []), nil)
    PrimerAPIConfigurationModule.apiClient = apiClient
  }

  override func tearDown() async throws {
    window?.isHidden = true
    window?.rootViewController = nil
    window = nil
    host = nil
    // why: a closed checkout clears the container from a task of its own, so let it run before the next test
    try await Task.sleep(nanoseconds: 100_000_000)
    await ContainerTestHelpers.resetSharedContainer()
    PrimerAPIConfigurationModule.apiClient = nil
    PrimerAPIConfigurationModule.resetSession()
    ConfigurationCache.shared.clearCache()
    SDKSessionHelper.tearDown()
    PrimerInternal.shared.checkoutSessionId = nil
    PrimerInternal.shared.sdkIntegrationType = nil
    PrimerInternal.shared.intent = nil
    try await super.tearDown()
  }

  func test_swiftUIHostClose_afterAParentUpdate_releasesWhatItsInitializerSet() async throws {
    try await assertCloseReleasesWhatItsInitializerSet(in: .swiftUI)
  }

  func test_presenterClose_afterAParentUpdate_releasesWhatItsInitializerSet() async throws {
    try await assertCloseReleasesWhatItsInitializerSet(in: .presenter)
  }

  func test_swiftUIHostClose_whileAPaymentRuns_keepsTheClientToken() async throws {
    try await assertCloseWhileAPaymentRunsKeepsTheClientToken(in: .swiftUI)
  }

  func test_presenterClose_whileAPaymentRuns_keepsTheClientToken() async throws {
    try await assertCloseWhileAPaymentRunsKeepsTheClientToken(in: .presenter)
  }

  func test_swiftUIHostClose_leavesWhatANewerCheckoutSet() async throws {
    try await assertCloseLeavesWhatANewerCheckoutSet(in: .swiftUI)
  }

  func test_presenterClose_leavesWhatANewerCheckoutSet() async throws {
    try await assertCloseLeavesWhatANewerCheckoutSet(in: .presenter)
  }

  // MARK: - Cases

  private func assertCloseReleasesWhatItsInitializerSet(in host: Host) async throws {
    // Given
    try await showInitializedCheckout(in: host)
    try await rebuild()

    // When
    try await close(host)

    // Then
    let cleared = await waitUntil { await DIContainer.current == nil }
    XCTAssertTrue(cleared, "The close left the container the checkout installed")
    XCTAssertNil(AppState.current.clientToken)
    XCTAssertNil(PrimerInternal.shared.checkoutSessionId)
  }

  private func assertCloseWhileAPaymentRunsKeepsTheClientToken(in host: Host) async throws {
    // Given
    try await showInitializedCheckout(in: host)
    navigator.checkoutCoordinator.isCompletingPayment = true
    try await rebuild()

    // When
    try await close(host)

    // Then
    XCTAssertEqual(AppState.current.clientToken, clientToken)
  }

  private func assertCloseLeavesWhatANewerCheckoutSet(in host: Host) async throws {
    // Given
    try await showInitializedCheckout(in: host)
    try await rebuild()
    let newerContainer = Container()
    await DIContainer.setContainer(newerContainer)
    AppState.current.clientToken = newerClientToken
    PrimerInternal.shared.checkoutSessionId = "newer-checkout"

    // When
    try await close(host)
    // why: the clear runs in a task of its own, so give it time to run
    try await Task.sleep(nanoseconds: 100_000_000)

    // Then
    let current = await DIContainer.current
    XCTAssertTrue((current as? Container) === newerContainer)
    XCTAssertEqual(AppState.current.clientToken, newerClientToken)
    XCTAssertEqual(PrimerInternal.shared.checkoutSessionId, "newer-checkout")
  }

  // MARK: - Helpers

  private func showInitializedCheckout(in host: Host) async throws {
    let root = Root(model: model, clientToken: clientToken, navigator: navigator, integrationType: host == .swiftUI ? .swiftUI : .uiKit)
    let controller: UIViewController = switch host {
    case .swiftUI: UIHostingController(rootView: root)
    case .presenter: PrimerSwiftUIBridgeViewController(swiftUIView: root)
    }
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    window.rootViewController = controller
    window.isHidden = false
    self.host = controller
    self.window = window

    // The scope `initialize()` builds reports its payment through the coordinator, so it answers once it exists.
    let initialized = await waitUntil { [navigator] in
      navigator.checkoutCoordinator.isCompletingPayment = true
      defer { navigator.checkoutCoordinator.isCompletingPayment = false }
      return navigator.checkoutCoordinator.paymentOutlivesClose()
    }
    XCTAssertTrue(initialized, "The checkout never finished its initialization")
    XCTAssertEqual(AppState.current.clientToken, clientToken)
    XCTAssertNotNil(PrimerInternal.shared.checkoutSessionId)
    XCTAssertNotNil(DIContainer.currentSync)
  }

  /// A parent update builds a new checkout value, and with it a new initializer that never ran; it renders before the close.
  private func rebuild() async throws {
    model.generation += 1
    host?.view.layoutIfNeeded()
    try await Task.sleep(nanoseconds: 100_000_000)
  }

  private func close(_ host: Host) async throws {
    switch host {
    case .swiftUI:
      model.isShown = false
    case .presenter:
      window?.isHidden = true
      window?.rootViewController = nil
    }
    try await Task.sleep(nanoseconds: 300_000_000)
  }

  private func waitUntil(timeout: TimeInterval = 3, _ condition: () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if await condition() { return true }
      try? await Task.sleep(nanoseconds: 20_000_000)
    }
    return await condition()
  }

  private final class Model: ObservableObject {
    @Published var isShown = true
    @Published var generation = 0
  }

  /// Builds a new checkout value, and with it a new initializer, on every update.
  private struct Root: View {
    @ObservedObject var model: Model
    let clientToken: String
    let navigator: CheckoutNavigator
    let integrationType: CheckoutComponentsIntegrationType

    var body: some View {
      if model.isShown {
        InternalCheckout(
          clientToken: clientToken,
          settings: PrimerSettings(),
          theme: PrimerCheckoutTheme(),
          navigator: navigator,
          presentationContext: .direct,
          integrationType: integrationType,
          handlers: CheckoutHandlers(onBeforePaymentCreate: nil, onShippingAddressChange: nil, onShippingOptionChange: nil),
          onCompletion: nil
        )
      }
    }
  }
}
