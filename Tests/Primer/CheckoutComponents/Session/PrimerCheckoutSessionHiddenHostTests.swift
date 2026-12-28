//
//  PrimerCheckoutSessionHiddenHostTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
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
    let deadline = Date().addingTimeInterval(10)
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

  // MARK: - Another checkout started meanwhile

  // A tab switch hides the host; a second checkout installs its container and session id, then closes and clears them.
  func test_start_afterAnotherCheckoutTookTheContainer_buildsTheSessionAgain() async throws {
    let (sut, observing) = try await driveToReady()
    let first = try await install(on: sut)
    let other = PrimerCheckoutSession(clientToken: "other_client_token")
    _ = try await install(on: other, clientToken: "other_client_token")
    other.cancel()
    try await Task.sleep(nanoseconds: 200_000_000)
    observing.cancel()
    await observing.value

    var isFinished = false
    let shownAgain = Task {
      await sut.start()
      isFinished = true
    }
    defer { shownAgain.cancel() }
    try await waitUntil { isFinished }

    XCTAssertFalse(sut.initializer === first, "A session whose container another checkout cleared kept running on it")
    let current = await DIContainer.current as? Container
    XCTAssertNotNil(sut.initializer?.installedContainer)
    XCTAssertTrue(current === sut.initializer?.installedContainer, "The rebuilt session runs on a container that is not its own")
  }

  func test_start_whileAnotherCheckoutIsOpen_buildsTheSessionAgainOnItsOwnContainer() async throws {
    let (sut, observing) = try await driveToReady()
    let first = try await install(on: sut)
    _ = try await install(on: PrimerCheckoutSession(clientToken: "other_client_token"), clientToken: "other_client_token")
    observing.cancel()
    await observing.value

    var isFinished = false
    let shownAgain = Task {
      await sut.start()
      isFinished = true
    }
    defer { shownAgain.cancel() }
    try await waitUntil { isFinished }

    XCTAssertFalse(sut.initializer === first, "A session that runs on another checkout's container kept running")
    let current = await DIContainer.current as? Container
    XCTAssertTrue(current === sut.initializer?.installedContainer)
  }

  // After a declined 3DS or redirect attempt the global token is the attempt's, while the checkout is still the live one.
  func test_start_afterARequiredActionTokenWasStored_keepsTheSession() async throws {
    let (sut, observing) = try await driveToReady()
    let first = try await install(on: sut)
    PrimerAPIConfigurationModule.clientToken = "required_action_token"
    observing.cancel()
    await observing.value

    let shownAgain = Task { await sut.start() }
    try await Task.sleep(nanoseconds: 100_000_000)
    scope.handlePaymentSuccess(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success))
    try await withTimeout(2.0) { await shownAgain.value }

    XCTAssertTrue(sut.initializer === first, "A stored required-action token rebuilt the live session")
    guard completions.count == 1, case .success = completions.first else {
      return XCTFail("Expected [.success], got \(completions)")
    }
  }

  // The payment's 3DS or redirect step still reads the container it started on.
  func test_start_whileAPaymentRuns_keepsTheSessionEvenWhenAnotherCheckoutTookTheContainer() async throws {
    let (sut, observing) = try await driveToReady()
    let first = try await install(on: sut)
    scope.startProcessing(payingWith: MockPaymentMethodScope())
    _ = try await install(on: PrimerCheckoutSession(clientToken: "other_client_token"), clientToken: "other_client_token")
    observing.cancel()
    await observing.value

    let shownAgain = Task { await sut.start() }
    try await Task.sleep(nanoseconds: 100_000_000)
    scope.handlePaymentSuccess(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success))
    try await withTimeout(2.0) { await shownAgain.value }

    XCTAssertTrue(sut.initializer === first, "A running payment was rebuilt")
  }

  // The other checkout's payment reads the client token they share, so a rebuild would move it to this session's.
  func test_start_whileTheOtherCheckoutPays_leavesItsSetup() async throws {
    let (sut, observing) = try await driveToReady()
    let first = try await install(on: sut)
    let other = try await install(on: PrimerCheckoutSession(clientToken: "other_client_token"), clientToken: "other_client_token")
    let otherScope = try await ContainerTestHelpers.createReadyCheckoutScope()
    otherScope.startProcessing(payingWith: MockPaymentMethodScope())
    CheckoutSDKInitializer.latestScope = otherScope
    await DIContainer.setContainer(try XCTUnwrap(other.installedContainer))
    observing.cancel()
    await observing.value

    let shownAgain = Task { await sut.start() }
    defer { shownAgain.cancel() }
    try await Task.sleep(nanoseconds: 100_000_000)

    XCTAssertTrue(sut.initializer === first)
    let current = await DIContainer.current as? Container
    XCTAssertTrue(current === other.installedContainer, "The session took the setup from a checkout that pays")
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

  /// Gives the session an initializer that installed its container and legacy session id, as its `start()` does.
  private func install(on session: PrimerCheckoutSession, clientToken: String? = nil) async throws -> CheckoutSDKInitializer {
    let initializer = CheckoutSDKInitializer(
      clientToken: clientToken ?? token,
      primerSettings: PrimerSettings(),
      navigator: CheckoutNavigator(),
      presentationContext: .fromPaymentSelection,
      configurationModule: FailingSetupConfigurationModule()
    )
    session.initializer = initializer
    // The setup itself fails here, after the container is installed.
    _ = try? await initializer.initialize()
    return initializer
  }

  private func waitUntil(_ condition: () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(10)
    while !condition(), Date() < deadline {
      try await Task.sleep(nanoseconds: 20_000_000)
    }
  }

  private func show(_ root: UIViewController) {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    window.rootViewController = root
    window.isHidden = false
    self.window = window
  }
}

/// Fails the session setup after the container is installed, so a test can start the initializer without a network.
@available(iOS 15.0, *)
private final class FailingSetupConfigurationModule: PrimerAPIConfigurationModuleProtocol, AnalyticsSessionConfigProviding {
  static var apiClient: PrimerAPIClientProtocol?
  static var clientToken: JWTToken?
  static var decodedJWTToken: DecodedJWTToken?
  static var apiConfiguration: PrimerAPIConfiguration?

  static func resetSession() {}

  func setupSession(
    forClientToken _: String,
    requestDisplayMetadata _: Bool,
    requestClientTokenValidation _: Bool,
    requestVaultedPaymentMethods _: Bool
  ) async throws {
    throw PrimerError.unknown(message: "setup failed")
  }

  func updateSession(withActions _: ClientSessionUpdateRequest) async throws {}

  func refreshSession() async throws {}

  func storeRequiredActionClientToken(_: String) async throws {}

  func makeAnalyticsSessionConfig(checkoutSessionId _: String, clientToken _: String, sdkVersion _: String) -> AnalyticsSessionConfig? {
    nil
  }
}
