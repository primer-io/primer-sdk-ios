//
//  PrimerCheckoutSessionModifierTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import XCTest

@available(iOS 15.0, *)
@MainActor
final class PrimerCheckoutSessionModifierTests: XCTestCase {

  private let token = "test_client_token"

  override func setUp() async throws {
    try await super.setUp()
    await ContainerTestHelpers.resetSharedContainer()
  }

  override func tearDown() async throws {
    await ContainerTestHelpers.resetSharedContainer()
    SDKSessionHelper.tearDown()
    try await super.tearDown()
  }

  /// Drives a session to `.ready` so the modifier renders its inline-flow overlay and resolves the
  /// card-form / selection sub-sessions, while `start()` short-circuits (no real SDK init).
  private func driveToReady(showsPaymentStatusSheet: Bool = true) async throws -> (PrimerCheckoutSession, Task<Void, Never>) {
    let scope = try await ContainerTestHelpers.createReadyCheckoutScope()
    let sut = PrimerCheckoutSession(clientToken: token, showsPaymentStatusSheet: showsPaymentStatusSheet)
    let task = Task { await sut.observeCheckoutState(scope) }
    try await withTimeout(3.0) { [sut] in
      while sut.phase != .ready { await Task.yield() }
    }
    return (sut, task)
  }

  func test_modifier_rendersInlineFlowOverlay_whenReady() async throws {
    let (session, task) = try await driveToReady()
    defer { task.cancel() }

    // Precondition: the session is ready, so the modifier renders its inline-flow overlay and
    // resolves the card-form / selection sub-sessions. (The probe's teardown fires `onDisappear`,
    // which resets the session — so phase is asserted here, before rendering, not after.)
    XCTAssertEqual(session.phase, .ready)

    let view = Color.clear.primerCheckoutSession(session) { _ in }
    XCTAssertTrue(SwiftUIRenderProbe.render(view))
  }

  // The session's flag reaches the inline sheet only through the modifier.
  func test_modifier_withoutPaymentStatusSheet_presentsNoSheetWhileProcessing() async throws {
    let (session, task) = try await driveToReady(showsPaymentStatusSheet: false)
    let scope = try XCTUnwrap(session.checkoutScope)
    let host = UIHostingController(rootView: Color.clear.primerCheckoutSession(session))
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    window.rootViewController = host
    window.isHidden = false
    defer {
      host.dismiss(animated: false)
      window.isHidden = true
      window.rootViewController = nil
      task.cancel()
    }

    scope.updateNavigationState(.processing)
    try await Task.sleep(nanoseconds: 1_000_000_000)
    XCTAssertNil(host.presentedViewController)

    // The host is mounted: a screen that needs the shopper still opens the sheet.
    scope.updateNavigationState(.paymentMethod(PrimerPaymentMethodType.paymentCard.rawValue))
    let deadline = Date().addingTimeInterval(10)
    while host.presentedViewController == nil, Date() < deadline {
      try await Task.sleep(nanoseconds: 20_000_000)
    }
    XCTAssertNotNil(host.presentedViewController)
  }
}
