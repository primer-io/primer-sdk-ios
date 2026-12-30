//
//  PrimerCheckoutLegacySessionTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

@available(iOS 15.0, *)
@MainActor
final class PrimerCheckoutLegacySessionTests: XCTestCase {

  private let clientToken = MockAppState.mockClientToken
  private let model = Model()
  private var window: UIWindow?

  override func setUp() async throws {
    try await super.setUp()
    await ContainerTestHelpers.resetSharedContainer()
    PrimerInternal.shared.checkoutSessionId = nil
    let apiClient = MockPrimerAPIClient()
    apiClient.mockedNetworkDelay = 0
    apiClient.fetchConfigurationResult = (Mocks.createMockAPIConfiguration(clientSession: nil, paymentMethods: []), nil)
    PrimerAPIConfigurationModule.apiClient = apiClient
  }

  override func tearDown() async throws {
    window?.isHidden = true
    window?.rootViewController = nil
    window = nil
    // A closed checkout clears the container from a task of its own, so let it run before the next test.
    try await Task.sleep(nanoseconds: 100_000_000)
    await ContainerTestHelpers.resetSharedContainer()
    PrimerAPIConfigurationModule.apiClient = nil
    PrimerAPIConfigurationModule.resetSession()
    ConfigurationCache.shared.clearCache()
    SDKSessionHelper.tearDown()
    PrimerInternal.shared.checkoutSessionId = nil
    PrimerInternal.shared.sdkIntegrationType = nil
    PrimerInternal.shared.sdkIntegrationProduct = nil
    PrimerInternal.shared.intent = nil
    try await super.tearDown()
  }

  func test_close_afterAParentUpdate_endsTheLegacyCheckoutSession() async throws {
    // Given
    let host = UIHostingController(rootView: Root(model: model, clientToken: clientToken))
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    window.rootViewController = host
    window.isHidden = false
    self.window = window
    let started = await waitUntil {
      Primer.shared.checkoutSessionIsActive() && AppState.current.clientToken == self.clientToken
    }
    XCTAssertTrue(started, "The checkout never started")

    // When
    model.generation += 1
    host.view.layoutIfNeeded()
    try await Task.sleep(nanoseconds: 100_000_000)
    XCTAssertTrue(Primer.shared.checkoutSessionIsActive())
    model.isShown = false

    // Then
    let ended = await waitUntil { !Primer.shared.checkoutSessionIsActive() }
    XCTAssertTrue(ended, "The close left the legacy checkout session active")
    XCTAssertNil(AppState.current.clientToken)
  }

  private func waitUntil(timeout: TimeInterval = 3, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if condition() { return true }
      try? await Task.sleep(nanoseconds: 20_000_000)
    }
    return condition()
  }

  private final class Model: ObservableObject {
    @Published var isShown = true
    @Published var generation = 0
  }

  /// Builds a new checkout value, and with it a new initializer, on every update.
  private struct Root: View {
    @ObservedObject var model: Model
    let clientToken: String

    var body: some View {
      if model.isShown {
        PrimerCheckout(clientToken: clientToken)
      }
    }
  }
}
