//
//  PrimerCheckoutContainerTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// Closing `PrimerCheckout` clears the DI container its own initialization installed, and no other.
@available(iOS 15.0, *)
@MainActor
final class PrimerCheckoutContainerTests: XCTestCase {

  private var host: UIHostingController<Host>?
  private var window: UIWindow?
  private var failures = 0

  override func setUp() async throws {
    try await super.setUp()
    await ContainerTestHelpers.resetSharedContainer()
  }

  override func tearDown() async throws {
    window?.isHidden = true
    window?.rootViewController = nil
    window = nil
    host = nil
    failures = 0
    await ContainerTestHelpers.resetSharedContainer()
    SDKSessionHelper.tearDown()
    PrimerInternal.shared.checkoutSessionId = nil
    PrimerInternal.shared.sdkIntegrationType = nil
    PrimerInternal.shared.intent = nil
    try await super.tearDown()
  }

  // A parent update builds a new view value, and with it a new initializer that never ran.
  func test_close_afterAParentUpdate_clearsTheContainerItInstalled() async {
    // Given
    await showCheckoutThatInstalledItsContainer()
    update(Host(generation: 1))

    // When
    update(Host(isShown: false))

    // Then
    let cleared = await waitUntil { await DIContainer.current == nil }
    XCTAssertTrue(cleared, "Closing left the checkout's container installed")
    XCTAssertNil(DIContainer.currentSync)
  }

  func test_close_keepsTheContainerAnotherCheckoutInstalled() async throws {
    // Given
    await showCheckoutThatInstalledItsContainer()
    let otherCheckouts = Container()
    await DIContainer.setContainer(otherCheckouts)

    // When
    update(Host(isShown: false))
    // why: the clear runs in a task of its own, so give it time to run
    try await Task.sleep(nanoseconds: 100_000_000)

    // Then
    let current = await DIContainer.current
    XCTAssertTrue((current as? Container) === otherCheckouts)
    XCTAssertTrue((DIContainer.currentSync as? Container) === otherCheckouts)
  }

  /// The test token fails its check after `configure()` installed the container, so the container stays.
  private func showCheckoutThatInstalledItsContainer() async {
    let host = UIHostingController(rootView: Host { [weak self] in
      if case .failure = $0 { self?.failures += 1 }
    })
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    window.rootViewController = host
    window.isHidden = false
    self.host = host
    self.window = window

    let failed = await waitUntil { [unowned self] in failures > 0 }
    XCTAssertTrue(failed, "The checkout never finished its initialization")
    XCTAssertNotNil(DIContainer.currentSync)
  }

  private func update(_ rootView: Host) {
    host?.rootView = rootView
    host?.view.layoutIfNeeded()
  }

  private func waitUntil(timeout: TimeInterval = 3, _ condition: () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if await condition() { return true }
      try? await Task.sleep(nanoseconds: 20_000_000)
    }
    return await condition()
  }

  private struct Host: View {
    var isShown = true
    var generation = 0
    var onCompletion: (PrimerCheckoutState) -> Void = { _ in }

    var body: some View {
      if isShown {
        PrimerCheckout(clientToken: "test_client_token", onCompletion: onCompletion)
      }
    }
  }
}
