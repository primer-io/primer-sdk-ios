//
//  FlowScreenFactoryCompletionTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

/// When the merchant disables the SDK success or error screen, the terminal state must still reach
/// `onCompletion`. The disabled branch renders no SDK UI, so the completion has to fire from a view
/// that actually enters the hierarchy.
@available(iOS 15.0, *)
@MainActor
final class FlowScreenFactoryCompletionTests: XCTestCase {

  private final class Recorder {
    var states: [PrimerCheckoutState] = []
    var statesWhileShown: [PrimerCheckoutState] = []
  }

  override func setUp() async throws {
    try await super.setUp()
    await ContainerTestHelpers.resetSharedContainer()
  }

  override func tearDown() async throws {
    await ContainerTestHelpers.resetSharedContainer()
    try await super.tearDown()
  }

  // MARK: - Error screen

  func test_failureState_errorScreenDisabled_callsCompletionOnceWithFailure() async {
    let recorder = await render(.failure(PrimerError.unknown()), successScreen: true, errorScreen: false)

    XCTAssertEqual(recorder.states.count, 1)
    guard case .failure = recorder.states.first else {
      return XCTFail("Expected .failure, got \(String(describing: recorder.states.first))")
    }
  }

  func test_failureState_errorScreenEnabled_doesNotCallCompletion() async {
    let recorder = await render(.failure(PrimerError.unknown()), successScreen: true, errorScreen: true)

    XCTAssertTrue(recorder.states.isEmpty)
  }

  // MARK: - Success screen

  func test_successState_successScreenDisabled_callsCompletionOnceWithSuccess() async {
    let result = PaymentResult(paymentId: TestData.PaymentIds.success, status: .success, paymentMethodType: nil)
    let recorder = await render(.success(result), successScreen: false, errorScreen: true)

    XCTAssertEqual(recorder.states.count, 1)
    guard case let .success(received) = recorder.states.first else {
      return XCTFail("Expected .success, got \(String(describing: recorder.states.first))")
    }
    XCTAssertEqual(received.paymentId, result.paymentId)
  }

  func test_successState_successScreenEnabled_completesAfterTheAutoDismiss() async {
    let result = PaymentResult(paymentId: TestData.PaymentIds.success, status: .success, paymentMethodType: nil)
    let recorder = await render(.success(result), successScreen: true, errorScreen: true, timeout: AnimationConstants.autoDismissDelay + 1)

    XCTAssertEqual(recorder.states.count, 1)
  }

  // MARK: - Voucher screen

  func test_voucherSuccess_successScreenEnabled_staysPastTheAutoDismiss() async {
    let recorder = await render(.success(voucherResult), successScreen: true, errorScreen: true, timeout: AnimationConstants.autoDismissDelay + 1)

    XCTAssertTrue(recorder.statesWhileShown.isEmpty)
  }

  // A swipe on the merchant's sheet removes the screen without Done; the success screen reports then too.
  func test_voucherSuccess_removedBeforeDone_completesOnceWithTheVoucher() async {
    let recorder = await render(.success(voucherResult), successScreen: true, errorScreen: true)

    XCTAssertTrue(recorder.statesWhileShown.isEmpty)
    XCTAssertEqual(recorder.states.count, 1)
    guard case let .success(received) = recorder.states.first else {
      return XCTFail("Expected .success, got \(String(describing: recorder.states.first))")
    }
    XCTAssertEqual(received.status, .pending)
    XCTAssertEqual((received.additionalInfo as? XenditCheckoutVoucherAdditionalInfo)?.couponCode, "ABC123")
  }

  func test_voucherSuccess_successScreenDisabled_completesAtOnceWithTheVoucher() async {
    let recorder = await render(.success(voucherResult), successScreen: false, errorScreen: true)

    XCTAssertEqual(recorder.states.count, 1)
    guard case let .success(received) = recorder.states.first else {
      return XCTFail("Expected .success, got \(String(describing: recorder.states.first))")
    }
    XCTAssertEqual((received.additionalInfo as? XenditCheckoutVoucherAdditionalInfo)?.couponCode, "ABC123")
  }

  private var voucherResult: PaymentResult {
    PaymentResult(
      paymentId: TestData.PaymentIds.success,
      status: .pending,
      paymentMethodType: "XENDIT_RETAIL_OUTLETS",
      additionalInfo: XenditCheckoutVoucherAdditionalInfo(expiresAt: "Jan 1, 2050", couponCode: "ABC123", retailerName: "Alfamart")
    )
  }

  // MARK: - Multibanco voucher screen

  func test_multibancoVoucher_successScreenEnabled_staysPastTheAutoDismiss() async {
    let recorder = await render(.success(multibancoResult), successScreen: true, errorScreen: true, timeout: AnimationConstants.autoDismissDelay + 1)

    XCTAssertTrue(recorder.statesWhileShown.isEmpty)
  }

  func test_multibancoVoucher_removedBeforeDone_completesOnceWithTheVoucher() async {
    let recorder = await render(.success(multibancoResult), successScreen: true, errorScreen: true)

    XCTAssertTrue(recorder.statesWhileShown.isEmpty)
    XCTAssertEqual(recorder.states.count, 1)
    guard case let .success(received) = recorder.states.first else {
      return XCTFail("Expected .success, got \(String(describing: recorder.states.first))")
    }
    XCTAssertEqual(received.status, .pending)
    XCTAssertEqual((received.additionalInfo as? MultibancoCheckoutAdditionalInfo)?.reference, "123 456 789")
  }

  func test_multibancoVoucher_successScreenDisabled_completesAtOnceWithTheVoucher() async {
    let recorder = await render(.success(multibancoResult), successScreen: false, errorScreen: true)

    XCTAssertEqual(recorder.states.count, 1)
    guard case let .success(received) = recorder.states.first else {
      return XCTFail("Expected .success, got \(String(describing: recorder.states.first))")
    }
    XCTAssertEqual((received.additionalInfo as? MultibancoCheckoutAdditionalInfo)?.reference, "123 456 789")
  }

  private var multibancoResult: PaymentResult {
    PaymentResult(
      paymentId: TestData.PaymentIds.success,
      status: .pending,
      amount: 1000,
      currencyCode: "EUR",
      paymentMethodType: "ADYEN_MULTIBANCO",
      additionalInfo: MultibancoCheckoutAdditionalInfo(expiresAt: "Jan 1, 2050 at 10:00", entity: "12345", reference: "123 456 789")
    )
  }

  // MARK: - Harness sanity

  /// Guards the harness itself: if appearance callbacks never fire in this host, the positive tests
  /// above cannot be trusted.
  func test_harness_deliversAppearanceCallbacks() {
    let recorder = Recorder()
    let view = Color.clear.onAppear { recorder.states.append(.dismissed) }
    let controller = UIHostingController(rootView: view)
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    window.rootViewController = controller
    window.makeKeyAndVisible()
    controller.view.layoutIfNeeded()
    let deadline = Date().addingTimeInterval(1)
    while recorder.states.isEmpty, Date() < deadline {
      RunLoop.current.run(until: Date().addingTimeInterval(0.02))
    }
    window.isHidden = true
    window.rootViewController = nil
    XCTAssertEqual(recorder.states.count, 1)
  }

  // MARK: - Helpers

  /// Hosts the factory's view for `state` in a key window and suspends until the completion fires
  /// or the timeout passes. Suspending (rather than spinning the run loop) lets both the appearance
  /// callback and the main-actor hop it schedules run.
  private func render(
    _ state: CheckoutNavigationState,
    successScreen: Bool,
    errorScreen: Bool,
    timeout: TimeInterval = 1
  ) async -> Recorder {
    let settings = PrimerSettings(
      uiOptions: PrimerUIOptions(isSuccessScreenEnabled: successScreen, isErrorScreenEnabled: errorScreen)
    )
    let scope = DefaultCheckoutScope(
      clientToken: TestData.Tokens.valid,
      settings: settings,
      navigator: CheckoutNavigator(coordinator: CheckoutCoordinator())
    )
    let recorder = Recorder()
    let factory = FlowScreenFactory(
      scope: scope,
      theme: PrimerCheckoutTheme(),
      onCompletion: { recorder.states.append($0) },
      isInlineFlow: false
    )

    let controller = UIHostingController(rootView: factory.view(for: state))
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    window.rootViewController = controller
    window.makeKeyAndVisible()
    controller.view.layoutIfNeeded()

    let deadline = Date().addingTimeInterval(timeout)
    while recorder.states.isEmpty, Date() < deadline {
      try? await Task.sleep(nanoseconds: 20_000_000)
    }
    // One extra tick so a second, unexpected delivery would be caught by the count assertions.
    try? await Task.sleep(nanoseconds: 50_000_000)

    recorder.statesWhileShown = recorder.states
    window.isHidden = true
    window.rootViewController = nil
    // Lets a completion sent on disappearance arrive.
    try? await Task.sleep(nanoseconds: 100_000_000)
    return recorder
  }
}

/// `PrimerCheckout` must honour the same completion contract as the session.
@available(iOS 15.0, *)
@MainActor
final class CheckoutOutcomeRelayTests: XCTestCase {

  func test_deliver_forwardsEveryFailedAttempt_thenEndsOnce() {
    let sut = CheckoutOutcomeRelay()
    var states: [PrimerCheckoutState] = []
    let result = PaymentResult(paymentId: TestData.PaymentIds.success, status: .success)

    sut.deliver(.failure(.unknown(message: "declined")), to: { states.append($0) })
    sut.deliver(.failure(.unknown(message: "declined")), to: { states.append($0) })
    sut.deliver(.success(result), to: { states.append($0) })
    sut.deliver(.dismissed, to: { states.append($0) })
    sut.deliver(.failure(.unknown(message: "late")), to: { states.append($0) })

    guard states.count == 3, case .failure = states[0], case .failure = states[1], case .success = states[2] else {
      return XCTFail("Expected [.failure, .failure, .success], got \(states)")
    }
  }

  func test_deliver_sameFailureFromTwoSources_forwardsItOnce() {
    let sut = CheckoutOutcomeRelay()
    var states: [PrimerCheckoutState] = []
    let failure = PrimerCheckoutState.failure(.unknown(message: "declined"))

    sut.deliver(failure, to: { states.append($0) })
    sut.deliver(failure, to: { states.append($0) })

    XCTAssertEqual(states.count, 1)
  }

  func test_deliver_ignoresLifecycleStates() {
    let sut = CheckoutOutcomeRelay()
    var states: [PrimerCheckoutState] = []

    sut.deliver(.initializing, to: { states.append($0) })

    XCTAssertTrue(states.isEmpty)
  }
}
