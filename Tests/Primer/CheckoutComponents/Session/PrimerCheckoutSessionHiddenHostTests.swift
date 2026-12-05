//
//  PrimerCheckoutSessionHiddenHostTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// A tab switch or a screen pushed over the inline host only hides it, so the session keeps running and still reports.
/// Hiding the host cancels the modifier's task, which ends the session's observation, and showing it again starts it.
@available(iOS 15.0, *)
@MainActor
final class PrimerCheckoutSessionHiddenHostTests: XCTestCase {

  private let token = "test_client_token"
  private var completions: [PrimerCheckoutState] = []
  private var scope: DefaultCheckoutScope!
  private var window: UIWindow?

  override func setUp() async throws {
    try await super.setUp()
    await ContainerTestHelpers.resetSharedContainer()
  }

  override func tearDown() async throws {
    window?.isHidden = true
    window?.rootViewController = nil
    window = nil
    scope = nil
    await ContainerTestHelpers.resetSharedContainer()
    SDKSessionHelper.tearDown()
    try await super.tearDown()
  }

  func test_start_afterTheHostWasHidden_deliversTheLaterOutcome() async throws {
    let (sut, hidden) = try await driveToReady()
    hidden.cancel()
    await hidden.value

    let shownAgain = Task { await sut.start() }
    try await Task.sleep(nanoseconds: 100_000_000)
    scope.handlePaymentSuccess(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success))
    try await withTimeout(2.0) { await shownAgain.value }

    guard completions.count == 1, case .success = completions.first else {
      return XCTFail("Expected [.success], got \(completions)")
    }
  }

  func test_start_afterTheHostWasHidden_reportsAnEarlierFailureOnce() async throws {
    let (sut, hidden) = try await driveToReady()
    scope.handlePaymentError(.unknown(message: "declined"))
    try await withTimeout(2.0) { [self] in
      while completions.isEmpty { await Task.yield() }
    }
    hidden.cancel()
    await hidden.value

    let shownAgain = Task { await sut.start() }
    try await Task.sleep(nanoseconds: 100_000_000)
    scope.handlePaymentSuccess(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success))
    try await withTimeout(2.0) { await shownAgain.value }

    guard completions.count == 2, case .failure = completions.first, case .success = completions.last else {
      return XCTFail("Expected [.failure, .success], got \(completions)")
    }
  }

  func test_start_whileTheSessionReports_addsNoSecondReport() async throws {
    let (sut, observing) = try await driveToReady()

    let second = Task { await sut.start() }
    try await Task.sleep(nanoseconds: 100_000_000)
    scope.handlePaymentSuccess(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success))
    try await withTimeout(2.0) {
      await observing.value
      await second.value
    }

    XCTAssertEqual(completions.count, 1)
  }

  func test_start_afterAFailedInitialization_triesAgain() async throws {
    // Without a container the scope's own setup ends in `.failure` before `.ready`.
    let failed = DefaultCheckoutScope(clientToken: TestData.Tokens.valid, settings: PrimerSettings(), navigator: CheckoutNavigator())
    let sut = PrimerCheckoutSession(clientToken: token)
    sut.setCompletionHandler { [unowned self] in completions.append($0) }
    await sut.observeCheckoutState(failed)
    XCTAssertEqual(completions.count, 1)

    var isFinished = false
    Task { await sut.start(); isFinished = true }
    let deadline = Date().addingTimeInterval(3)
    while !isFinished, Date() < deadline {
      try await Task.sleep(nanoseconds: 20_000_000)
    }

    XCTAssertTrue(isFinished, "start() kept waiting on the scope that failed")
    XCTAssertEqual(completions.count, 2, "The new attempt reported no outcome")
  }

  func test_screenPushedOverTheInlineHost_keepsTheSession() async throws {
    let (sut, observing) = try await driveToReady()
    defer { observing.cancel() }
    let navigation = UINavigationController(rootViewController: UIHostingController(rootView: Color.clear.primerCheckoutSession(sut)))
    show(navigation)
    try await Task.sleep(nanoseconds: 300_000_000)

    navigation.pushViewController(UIViewController(), animated: false)
    try await Task.sleep(nanoseconds: 300_000_000)
    XCTAssertEqual(sut.phase, .ready, "A screen pushed over the host tore the session down")

    navigation.popViewController(animated: false)
    try await Task.sleep(nanoseconds: 300_000_000)
    XCTAssertEqual(sut.phase, .ready)
  }

  func test_inlineHostRemoved_endsTheSession() async throws {
    let (sut, observing) = try await driveToReady()
    defer { observing.cancel() }
    let navigation = UINavigationController(rootViewController: UIViewController())
    show(navigation)
    navigation.pushViewController(UIHostingController(rootView: Color.clear.primerCheckoutSession(sut)), animated: false)
    try await Task.sleep(nanoseconds: 300_000_000)

    navigation.setViewControllers([UIViewController()], animated: false)
    try await withTimeout(2.0) { [sut] in
      while sut.phase == .ready { try await Task.sleep(nanoseconds: 20_000_000) }
    }

    XCTAssertEqual(sut.phase, .initializing)
  }

  // MARK: - Helpers

  /// Drives a session to `.ready`, leaving the observation running as the modifier's task does while the host shows.
  private func driveToReady() async throws -> (PrimerCheckoutSession, Task<Void, Never>) {
    let scope = try await ContainerTestHelpers.createReadyCheckoutScope()
    self.scope = scope
    let sut = PrimerCheckoutSession(clientToken: token)
    sut.setCompletionHandler { [unowned self] in completions.append($0) }
    let task = Task { await sut.observeCheckoutState(scope) }
    try await withTimeout(3.0) { [sut] in
      while sut.phase != .ready { await Task.yield() }
    }
    return (sut, task)
  }

  private func show(_ root: UIViewController) {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    window.rootViewController = root
    window.isHidden = false
    self.window = window
  }
}
