//
//  FormRedirectProcessingScreenTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// The modal and the presenter show a running payment through `FlowScreenFactory`, so a form redirect's
/// pending screen has to come from there while the SDK polls for the shopper's approval in the method's app.
@available(iOS 15.0, *)
@MainActor
final class FormRedirectProcessingScreenTests: XCTestCase {

  private typealias Constants = FormRedirectTestData.Constants

  private var interactor: MockProcessFormRedirectPaymentInteractor!
  private var checkoutScope: DefaultCheckoutScope!

  override func setUp() async throws {
    try await super.setUp()
    await ContainerTestHelpers.resetSharedContainer()
    interactor = MockProcessFormRedirectPaymentInteractor()
    interactor.shouldHold = true
    checkoutScope = makeCheckoutScope()
  }

  override func tearDown() async throws {
    interactor.release()
    interactor = nil
    checkoutScope = nil
    await ContainerTestHelpers.resetSharedContainer()
    try await super.tearDown()
  }

  func test_processing_whilePolling_showsTheMethodsPendingMessage() async throws {
    interactor.shouldCallOnPollingStarted = true
    let messages = [
      Constants.blikPaymentMethodType: CheckoutComponentsStrings.formRedirectBlikPendingMessage,
      Constants.mbwayPaymentMethodType: CheckoutComponentsStrings.formRedirectMBWayPendingMessage,
      Constants.ovoPaymentMethodType: CheckoutComponentsStrings.formRedirectOvoPendingMessage
    ]

    for (type, message) in messages {
      // A checkout refuses a second payment while the held one runs.
      checkoutScope = makeCheckoutScope()
      let scope = try await submit(type)
      _ = try await awaitValue(scope.state, matching: { $0.status == .awaitingExternalCompletion })

      let labels = await processingScreenLabels(until: message)

      XCTAssertTrue(labels.contains(message), "\(type): \(labels)")
      XCTAssertFalse(labels.contains(CheckoutComponentsStrings.processingPayment), "\(type): \(labels)")
    }
  }

  func test_processing_beforePolling_showsTheProcessingScreen() async throws {
    let scope = try await submit(Constants.ovoPaymentMethodType)
    try await withTimeout(10) { [self] in
      while interactor.executeCallCount == 0 { await Task.yield() }
    }

    let labels = await processingScreenLabels()

    let status = try await awaitFirst(scope.state).status
    XCTAssertEqual(status, .submitting)
    XCTAssertTrue(labels.contains(CheckoutComponentsStrings.processingPayment), "\(labels)")
    XCTAssertFalse(labels.contains(CheckoutComponentsStrings.formRedirectOvoPendingMessage), "\(labels)")
  }

  // MARK: - Helpers

  private func makeCheckoutScope() -> DefaultCheckoutScope {
    DefaultCheckoutScope(clientToken: TestData.Tokens.valid, settings: PrimerSettings(), navigator: CheckoutNavigator())
  }

  private func submit(_ type: String) async throws -> DefaultFormRedirectScope {
    let scope = DefaultFormRedirectScope(paymentMethodType: type, checkoutScope: checkoutScope, processPaymentInteractor: interactor)
    scope.start()
    switch type {
    case Constants.blikPaymentMethodType: scope.updateField(.otpCode, value: Constants.validBlikCode)
    case Constants.ovoPaymentMethodType: scope.updateField(.phoneNumber, value: Constants.validOvoNumber)
    default: scope.updateField(.phoneNumber, value: Constants.validPhoneNumber)
    }
    _ = try await awaitValue(scope.state, matching: { $0.isSubmitEnabled })
    scope.submit()
    return scope
  }

  private func processingScreenLabels(until message: String? = nil) async -> [String] {
    let screen = FlowScreenFactory(scope: checkoutScope, theme: PrimerCheckoutTheme(), onCompletion: nil, isInlineFlow: false)
      .view(for: .processing)
    return await SwiftUIRenderProbe.accessibilityElements(of: screen) { elements in
      message == nil || elements.contains { $0.accessibilityLabel == message }
    }.compactMap(\.accessibilityLabel)
  }
}
