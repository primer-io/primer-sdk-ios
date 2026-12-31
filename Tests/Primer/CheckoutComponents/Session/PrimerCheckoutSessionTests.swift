//
//  PrimerCheckoutSessionTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
@MainActor
final class PrimerCheckoutSessionTests: XCTestCase {

  private let token = "test_client_token"

  override func setUp() async throws {
    try await super.setUp()
    await ContainerTestHelpers.resetSharedContainer()
  }

  override func tearDown() async throws {
    await ContainerTestHelpers.resetSharedContainer()
    SDKSessionHelper.tearDown()
    PrimerInternal.shared.checkoutSessionId = nil
    PrimerDelegateProxy.clientSessionObserver = nil
    try await super.tearDown()
  }

  func test_initialPhase_isInitializing() {
    let sut = PrimerCheckoutSession(clientToken: token)
    XCTAssertEqual(sut.phase, .initializing)
  }

  func test_cardForm_isNil_beforeReady() {
    // Sub-sessions are only vended once the session reaches `.ready`.
    let sut = PrimerCheckoutSession(clientToken: token)
    XCTAssertNil(sut.cardForm)
  }

  func test_formatAmount_isNil_beforeReady() {
    // No client session yet means no currency, and a guessed one is worse than nothing.
    let sut = PrimerCheckoutSession(clientToken: token)
    XCTAssertNil(sut.formatAmount(1000))
  }

  func test_cancel_endsTheLegacyCheckoutSession() async {
    let sut = PrimerCheckoutSession(clientToken: token)
    let initializer = CheckoutSDKInitializer(
      clientToken: token,
      primerSettings: PrimerSettings(),
      navigator: CheckoutNavigator(),
      presentationContext: .fromPaymentSelection,
      configurationModule: FailingConfigurationModule()
    )
    sut.initializer = initializer
    // The session id is the one this checkout's start set, which cleanup ends; the setup itself fails here.
    _ = try? await initializer.initialize()
    XCTAssertTrue(Primer.shared.checkoutSessionIsActive())

    sut.cancel()

    XCTAssertFalse(Primer.shared.checkoutSessionIsActive())
  }

  func test_cancel_beforeStart_isSafeAndIdempotent() {
    let sut = PrimerCheckoutSession(clientToken: token)
    sut.cancel()
    sut.cancel()
    XCTAssertEqual(sut.phase, .initializing)
    XCTAssertNil(sut.cardForm)
  }

  func test_start_inACancelledTask_buildsNothing() async {
    // Given
    let sut = PrimerCheckoutSession(clientToken: token)
    var completions: [PrimerCheckoutState] = []
    sut.setCompletionHandler { completions.append($0) }

    // When: the task body runs on the main actor, so only after the cancel.
    let task = Task { await sut.start() }
    task.cancel()
    await task.value

    // Then
    XCTAssertNil(sut.initializer)
    XCTAssertEqual(sut.phase, .initializing)
    XCTAssertTrue(completions.isEmpty, "Expected no outcome, got \(completions)")
  }

  func test_refresh_beforeReady_isNoOp() async {
    // refresh() is gated on `.ready`; calling it during initialization must be a safe no-op.
    let sut = PrimerCheckoutSession(clientToken: token)
    await sut.refresh()
    XCTAssertEqual(sut.phase, .initializing)
  }

  func test_refresh_beforeReady_doesNotFireCompletion_andStaysInitializing() async {
    // A refresh() that no-ops (not yet `.ready`) must neither forward a terminal outcome nor strand
    // the session away from its current lifecycle phase.
    let sut = PrimerCheckoutSession(clientToken: token)
    var completions: [PrimerCheckoutState] = []
    sut.setCompletionHandler { completions.append($0) }

    await sut.refresh()

    XCTAssertEqual(sut.phase, .initializing)
    XCTAssertTrue(completions.isEmpty)
  }

  // MARK: - Completion latch

  func test_cancel_beforeTerminalState_doesNotFireCompletion() {
    // The terminal-outcome latch plus the absence of a scope means a view-lifecycle cancel() before
    // any real outcome must not deliver a spurious `.dismissed` via onCompletion.
    let sut = PrimerCheckoutSession(clientToken: token)
    var completions: [PrimerCheckoutState] = []
    sut.setCompletionHandler { completions.append($0) }

    sut.cancel()
    sut.cancel()

    XCTAssertTrue(completions.isEmpty)
  }

  func test_setCompletionHandler_canBeClearedWithNil() {
    // Clearing the sink (modifier teardown) must not retain a stale handler that could fire later.
    let sut = PrimerCheckoutSession(clientToken: token)
    var fired = false
    sut.setCompletionHandler { _ in fired = true }
    sut.setCompletionHandler(nil)

    sut.cancel()

    XCTAssertFalse(fired)
  }

  // MARK: - idempotencyKey

  func test_idempotencyKey_defaultProvider_returnsNil() {
    // The default provider opts out of declarative idempotency.
    let sut = PrimerCheckoutSession(clientToken: token)
    XCTAssertNil(sut.idempotencyKey())
  }

  func test_idempotencyKey_customProvider_isRetained() {
    // Given a custom provider passed at init
    let sut = PrimerCheckoutSession(clientToken: token, idempotencyKey: { "idem-123" })

    // Then it is retained and returns the supplied key
    XCTAssertEqual(sut.idempotencyKey(), "idem-123")
  }

  func test_idempotencyKey_isReassignable() {
    // Given
    let sut = PrimerCheckoutSession(clientToken: token)

    // When
    sut.idempotencyKey = { "reassigned" }

    // Then
    XCTAssertEqual(sut.idempotencyKey(), "reassigned")
  }

  // MARK: - onBeforePaymentCreate

  func test_onBeforePaymentCreate_defaultsToNil() {
    let sut = PrimerCheckoutSession(clientToken: token)
    XCTAssertNil(sut.onBeforePaymentCreate)
  }

  func test_onBeforePaymentCreate_isSettable() {
    // Given
    let sut = PrimerCheckoutSession(clientToken: token)

    // When
    sut.onBeforePaymentCreate = { _, handler in handler(.continuePaymentCreation()) }

    // Then
    XCTAssertNotNil(sut.onBeforePaymentCreate)
  }

  func test_onBeforePaymentCreate_reassignment_isRetainedAndSafeWithoutScope() {
    // The didSet forwards to the (currently nil) checkout scope; the property must still hold the
    // latest value so it is applied at start() and re-applied to the scope post-`.ready`.
    let sut = PrimerCheckoutSession(clientToken: token)
    sut.onBeforePaymentCreate = { _, handler in handler(.abortPaymentCreation()) }
    sut.onBeforePaymentCreate = { _, handler in handler(.continuePaymentCreation()) }
    XCTAssertNotNil(sut.onBeforePaymentCreate)
  }

  func test_idempotencyKey_reassignment_isSafeWithoutScope() {
    // Reassigning post-construction triggers the forwarding didSet; with no scope yet it must be a
    // safe no-op while the getter reflects the latest provider.
    let sut = PrimerCheckoutSession(clientToken: token)
    sut.idempotencyKey = { "first" }
    sut.idempotencyKey = { "second" }
    XCTAssertEqual(sut.idempotencyKey(), "second")
  }

  // MARK: - observeCheckoutState lifecycle

  // A settled scope sitting at `.ready` (config carries a payment method, so the load path does not
  // race to a `.failure(missingConfiguration)`), leaving the only terminal the observation loop sees
  // as the one the test drives.
  private func makeSettledScope() async throws -> DefaultCheckoutScope {
    try await ContainerTestHelpers.createReadyCheckoutScope()
  }

  func test_observeCheckoutState_deliversSuccessExactlyOnce() async throws {
    let scope = try await makeSettledScope()
    let sut = PrimerCheckoutSession(clientToken: token)
    var completions: [PrimerCheckoutState] = []
    sut.setCompletionHandler { completions.append($0) }

    let task = Task { await sut.observeCheckoutState(scope) }
    await Task.yield()
    scope.handlePaymentSuccess(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success))
    await task.value

    XCTAssertEqual(completions.count, 1)
    guard case .success = completions.first else {
      return XCTFail("Expected .success, got \(String(describing: completions.first))")
    }
  }

  // Regression: the loop used to latch on the first terminal state of any kind, so a merchant who
  // retried after a decline never heard the second outcome. A failure is recoverable and must not
  // end the session; success still ends it, so exactly two outcomes arrive, in order.
  func test_observeCheckoutState_deliversRetryOutcomeAfterAFailure() async throws {
    let scope = try await makeSettledScope()
    let sut = PrimerCheckoutSession(clientToken: token)
    var completions: [PrimerCheckoutState] = []
    let failureDelivered = expectation(description: "first attempt failed")
    sut.setCompletionHandler {
      completions.append($0)
      if case .failure = $0 { failureDelivered.fulfill() }
    }

    let task = Task { await sut.observeCheckoutState(scope) }
    // The loop must have consumed `.ready` before the failure is driven. A failure arriving earlier is
    // an *initialization* failure, which correctly ends the session rather than being a retryable
    // attempt — driving one here would test the opposite branch.
    for _ in 0 ..< 100 where sut.phase != .ready {
      await Task.yield()
    }
    XCTAssertEqual(sut.phase, .ready, "Session never reached .ready, so the retry branch is untested")

    scope.handlePaymentError(.unknown(message: "boom"))
    await fulfillment(of: [failureDelivered], timeout: 2)

    scope.handlePaymentSuccess(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success))
    await task.value

    XCTAssertEqual(completions.count, 2)
    guard case .failure = completions.first, case .success = completions.last else {
      return XCTFail("Expected [.failure, .success], got \(completions)")
    }
  }

  func test_observeCheckoutState_deliversDismissedExactlyOnce() async throws {
    let scope = try await makeSettledScope()
    let sut = PrimerCheckoutSession(clientToken: token)
    var completions: [PrimerCheckoutState] = []
    sut.setCompletionHandler { completions.append($0) }

    let task = Task { await sut.observeCheckoutState(scope) }
    await Task.yield()
    scope.onDismiss()
    await task.value

    XCTAssertEqual(completions.count, 1)
    guard case .dismissed = completions.first else {
      return XCTFail("Expected .dismissed, got \(String(describing: completions.first))")
    }
  }

  func test_observeCheckoutState_dismissAfterTerminal_doesNotDoubleFire() async throws {
    // A view-lifecycle cancel()/onDismiss after a terminal outcome must not deliver a second completion.
    let scope = try await makeSettledScope()
    let sut = PrimerCheckoutSession(clientToken: token)
    var completions: [PrimerCheckoutState] = []
    sut.setCompletionHandler { completions.append($0) }

    let task = Task { await sut.observeCheckoutState(scope) }
    await Task.yield()
    scope.handlePaymentSuccess(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success))
    await task.value

    scope.onDismiss()
    await Task.yield()

    XCTAssertEqual(completions.count, 1)
  }

  func test_observeCheckoutState_forwardsHandlersToScope() async throws {
    let scope = try await makeSettledScope()
    let sut = PrimerCheckoutSession(clientToken: token, idempotencyKey: { "idem-key" })
    sut.onBeforePaymentCreate = { _, handler in handler(.continuePaymentCreation()) }

    let task = Task { await sut.observeCheckoutState(scope) }
    await Task.yield()

    XCTAssertNotNil(scope.onBeforePaymentCreate)
    XCTAssertEqual(scope.idempotencyKeyProvider?(), "idem-key")

    scope.onDismiss()  // end the observation loop
    await task.value
  }

  // MARK: - Ready-state sub-sessions and lifecycle

  /// Drives `sut` to `.ready` by observing a settled scope, leaving the observation task running so the
  /// `.ready`-gated surface (cardForm, selection, refresh, cancel) is reachable.
  private func driveToReady() async throws -> (PrimerCheckoutSession, Task<Void, Never>) {
    let scope = try await makeSettledScope()
    let sut = PrimerCheckoutSession(clientToken: token)
    let task = Task { await sut.observeCheckoutState(scope) }
    try await withTimeout(3.0) { [sut] in
      while sut.phase != .ready { await Task.yield() }
    }
    return (sut, task)
  }

  // Consolidated into one ready-state setup (each `driveToReady` builds a full scope, which is slow on
  // CI) — asserts phase, the cached sub-session getters, and live handler forwarding together.
  func test_ready_vendsSubSessionsAndForwardsHandlers() async throws {
    let (sut, task) = try await driveToReady()
    defer { task.cancel() }

    XCTAssertEqual(sut.phase, .ready)

    // Sub-session getters are safe and cached (cardForm is registry-vended; selection always exists).
    XCTAssertTrue(sut.cardForm === sut.cardForm)
    let selection = sut.selection
    XCTAssertNotNil(selection)
    XCTAssertTrue(selection === sut.selection)

    // The decimal digits come from the client session's currency, which a merchant cannot work out
    // from the currency code alone.
    let formatted = sut.formatAmount(1000)
    XCTAssertNotNil(formatted)
    XCTAssertTrue(formatted?.contains("10") == true, "Expected 1000 minor units to render as 10, got \(formatted ?? "nil")")

    // Reassigning handlers now forwards to the live scope (the non-nil didSet path).
    sut.onBeforePaymentCreate = { _, handler in handler(.continuePaymentCreation()) }
    sut.idempotencyKey = { "live-key" }
    XCTAssertNotNil(sut.checkoutScope?.onBeforePaymentCreate)
    XCTAssertEqual(sut.checkoutScope?.idempotencyKeyProvider?(), "live-key")
  }

  func test_refresh_whenReady_returnsToReady() async throws {
    let (sut, task) = try await driveToReady()
    defer { task.cancel() }

    await sut.refresh()

    XCTAssertEqual(sut.phase, .ready)
  }

  // A reload would leave the screen the merchant decides on, which drops the decision.
  func test_refresh_whileTheMerchantDecides_doesNothingAndTheContinueStillPays() async throws {
    _ = try await makeSettledScope()
    // Inline, as the session's own scope, so the reload ends on the list as it does for the merchant.
    let scope = DefaultCheckoutScope(
      clientToken: TestData.Tokens.valid,
      settings: PrimerSettings(),
      navigator: CheckoutNavigator(coordinator: CheckoutCoordinator()),
      isInlineFlow: true
    )
    let sut = PrimerCheckoutSession(clientToken: token)
    let task = Task { await sut.observeCheckoutState(scope) }
    defer { task.cancel() }
    try await withTimeout(3.0) { [sut] in
      while sut.phase != .ready { await Task.yield() }
    }
    let card = PrimerPaymentMethodType.paymentCard.rawValue
    scope.updateNavigationState(.paymentMethod(card))
    var decide: ((PrimerPaymentCreationDecision) -> Void)?
    scope.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
    let decision = Task { try await scope.invokeBeforePaymentCreate(paymentMethodType: card) }
    for _ in 0 ..< 100 where decide == nil { try await Task.sleep(nanoseconds: 20_000_000) }

    await sut.refresh()
    decide?(.continuePaymentCreation())
    let outcome = await decision.result

    XCTAssertEqual(scope.navigationState, .paymentMethod(card))
    XCTAssertNoThrow(try outcome.get(), "The merchant's continue was dropped")
  }

  // Regression: a failed refresh used the one-shot latch, so the payment that followed never arrived.
  func test_refresh_whenReloadFails_stillDeliversTheLaterSuccess() async throws {
    let scope = try await makeSettledScope()
    let sut = PrimerCheckoutSession(clientToken: token)
    var completions: [PrimerCheckoutState] = []
    sut.setCompletionHandler { completions.append($0) }
    let task = Task { await sut.observeCheckoutState(scope) }
    try await withTimeout(3.0) { [sut] in
      while sut.phase != .ready { await Task.yield() }
    }
    sut.initializer = CheckoutSDKInitializer(
      clientToken: token,
      primerSettings: PrimerSettings(),
      navigator: CheckoutNavigator(),
      presentationContext: .fromPaymentSelection,
      configurationModule: FailingConfigurationModule()
    )

    await sut.refresh()
    scope.handlePaymentSuccess(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success))
    await task.value

    XCTAssertEqual(sut.phase, .ready)
    guard completions.count == 2, case .failure = completions.first, case .success = completions.last else {
      return XCTFail("Expected [.failure, .success], got \(completions)")
    }
  }

  func test_refresh_cancelledWhileReloading_staysRestartableAndDeliversNothing() async throws {
    for reloadFails in [true, false] {
      // Given - the merchant's view disappears while the configuration reloads
      let (sut, task) = try await driveToReady()
      var completions: [PrimerCheckoutState] = []
      sut.setCompletionHandler { completions.append($0) }
      sut.initializer = makeInitializer(InterruptedConfigurationModule(fails: reloadFails) { [sut] in sut.cancel() })

      // When
      await sut.refresh()
      await task.value

      // Then
      XCTAssertEqual(sut.phase, .initializing, "reload fails: \(reloadFails)")
      XCTAssertNil(AppState.current.clientToken, "reload fails: \(reloadFails)")
      XCTAssertTrue(completions.isEmpty, "reload fails: \(reloadFails), got \(completions)")
    }
  }

  func test_refresh_afterTheSessionEnded_deliversNothing() async throws {
    // Given
    let scope = try await makeSettledScope()
    let sut = PrimerCheckoutSession(clientToken: token)
    var completions: [PrimerCheckoutState] = []
    sut.setCompletionHandler { completions.append($0) }
    let task = Task { await sut.observeCheckoutState(scope) }
    try await withTimeout(3.0) { [sut] in
      while sut.phase != .ready { await Task.yield() }
    }
    scope.handlePaymentSuccess(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success))
    await task.value
    sut.initializer = makeInitializer(FailingConfigurationModule())

    // When
    await sut.refresh()

    // Then
    guard completions.count == 1, case .success = completions.first else {
      return XCTFail("Expected [.success], got \(completions)")
    }
  }

  func test_refresh_cancelledWhileTheMethodsReload_staysRestartable() async throws {
    // Given - the view disappears after the configuration is back, while the payment methods reload
    let (sut, task) = try await driveToReady()
    sut.initializer = makeInitializer(InterruptedConfigurationModule(fails: false) {})
    let container = Container()
    _ = try await container.register(ConfigurationService.self).asSingleton().with { [sut] _ in
      await sut.cancel()
      return MockConfigurationService.withDefaultConfiguration()
    }
    await DIContainer.setContainer(container)

    // When
    await sut.refresh()
    await task.value

    // Then
    XCTAssertEqual(sut.phase, .initializing)
  }

  private func makeInitializer(
    _ configurationModule: PrimerAPIConfigurationModuleProtocol & AnalyticsSessionConfigProviding
  ) -> CheckoutSDKInitializer {
    CheckoutSDKInitializer(
      clientToken: token,
      primerSettings: PrimerSettings(),
      navigator: CheckoutNavigator(),
      presentationContext: .fromPaymentSelection,
      configurationModule: configurationModule
    )
  }

  // Regression: the old loop delivered the `.dismissed` that `cancel()` caused after the latch reset,
  // which latched again and swallowed the restarted session's outcome.
  func test_cancel_thenRestart_deliversTheRestartedOutcome() async throws {
    let firstScope = try await makeSettledScope()
    let sut = PrimerCheckoutSession(clientToken: token)
    var completions: [PrimerCheckoutState] = []
    sut.setCompletionHandler { completions.append($0) }
    let firstTask = Task { await sut.observeCheckoutState(firstScope) }
    try await withTimeout(3.0) { [sut] in
      while sut.phase != .ready { await Task.yield() }
    }

    sut.cancel()
    await firstTask.value

    let secondScope = try await makeSettledScope()
    let secondTask = Task { await sut.observeCheckoutState(secondScope) }
    try await withTimeout(3.0) { [sut] in
      while sut.phase != .ready { await Task.yield() }
    }
    secondScope.handlePaymentSuccess(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success))
    await secondTask.value

    guard completions.count == 1, case .success = completions.first else {
      return XCTFail("Expected [.success], got \(completions)")
    }
  }

  // A no-sheet card payment or the app's own cancel() during a payment: the payment runs on, so its outcome still arrives.
  func test_cancel_whileAPaymentProcesses_deliversItsSuccessOnce_andStaysRestartable() async throws {
    let scope = try await makeSettledScope()
    let sut = PrimerCheckoutSession(clientToken: token)
    var completions: [PrimerCheckoutState] = []
    sut.setCompletionHandler { completions.append($0) }
    let task = Task { await sut.observeCheckoutState(scope) }
    try await withTimeout(3.0) { [sut] in
      while sut.phase != .ready { await Task.yield() }
    }
    scope.startProcessing(payingWith: nil)

    sut.cancel()
    scope.handlePaymentSuccess(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success))
    await task.value
    for _ in 0 ..< 100 where completions.isEmpty {
      try await Task.sleep(nanoseconds: 20_000_000)
    }
    try await Task.sleep(nanoseconds: 100_000_000)

    guard completions.count == 1, case let .success(result) = completions.first else {
      return XCTFail("Expected [.success], got \(completions)")
    }
    XCTAssertEqual(result.paymentId, TestData.PaymentIds.success)
    XCTAssertEqual(sut.phase, .initializing)
  }

  func test_cancel_whenReady_resetsToRestartableState() async throws {
    let (sut, task) = try await driveToReady()

    XCTAssertNotNil(sut.selection)
    sut.cancel()
    await task.value

    // Restartable: phase resets so a reappearing inline view re-initializes (not bricked at .ready).
    // This is the regression guard for the inline onDisappear brick.
    XCTAssertEqual(sut.phase, .initializing)
    XCTAssertNil(sut.selection)
    XCTAssertNil(sut.cardForm)
  }

  // MARK: - Live client session

  // Every SDK-sent update ends in this proxy call, so the test drives it without the global token.
  func test_clientSession_publishesEachDidUpdateFromTheDelegateProxy() async throws {
    // Given
    let (sut, task) = try await driveToReady()
    defer { task.cancel() }
    let integrationType = PrimerInternal.shared.sdkIntegrationType
    defer { PrimerInternal.shared.sdkIntegrationType = integrationType }
    XCTAssertNil(sut.clientSession?.totalAmount)
    XCTAssertTrue(PrimerDelegateProxy.clientSessionObserver === sut)

    // Inside CheckoutComponents the integration type reads either value.
    for (type, total) in [(PrimerSDKIntegrationType.checkoutComponents, 1100), (.headless, 1200)] {
      // When
      PrimerInternal.shared.sdkIntegrationType = type
      await didUpdateClientSession(totalOrderAmount: total)

      // Then
      XCTAssertEqual(sut.clientSession?.totalAmount, total, "sdkIntegrationType \(type)")
    }
  }

  func test_clientSession_ignoresUpdatesAfterCancel() async throws {
    // Given
    let (sut, task) = try await driveToReady()
    sut.cancel()
    await task.value
    XCTAssertNil(PrimerDelegateProxy.clientSessionObserver)

    // When
    await didUpdateClientSession(totalOrderAmount: 1100)

    // Then
    XCTAssertNil(sut.clientSession)

    // A late update that still reaches it must not write either.
    PrimerDelegateProxy.clientSessionObserver = sut
    await didUpdateClientSession(totalOrderAmount: 1200)
    XCTAssertNil(sut.clientSession)
  }

  private func didUpdateClientSession(totalOrderAmount: Int) async {
    await PrimerDelegateProxy.primerClientSessionDidUpdate(
      PrimerClientSession(from: TestData.APIResponses.updatedConfiguration(totalOrderAmount: totalOrderAmount))
    )
  }
}

/// Fails every session setup, so `refresh()` takes its reload-failure branch.
private final class FailingConfigurationModule: PrimerAPIConfigurationModuleProtocol, AnalyticsSessionConfigProviding {
  static var apiClient: PrimerAPIClientProtocol?
  static var clientToken: JWTToken?
  static var decodedJWTToken: DecodedJWTToken?
  static var apiConfiguration: PrimerAPIConfiguration?

  static func resetSession() {}

  func setupSession(
    forClientToken clientToken: String,
    requestDisplayMetadata: Bool,
    requestClientTokenValidation: Bool,
    requestVaultedPaymentMethods: Bool
  ) async throws {
    throw PrimerError.unknown(message: "reload failed")
  }

  func updateSession(withActions actionsRequest: ClientSessionUpdateRequest) async throws {}

  func refreshSession() async throws {}

  func storeRequiredActionClientToken(_ newClientToken: String) async throws {}

  func makeAnalyticsSessionConfig(checkoutSessionId: String, clientToken: String, sdkVersion: String) -> AnalyticsSessionConfig? {
    nil
  }
}

/// Runs `whileReloading` during session setup, so it lands while `refresh()` waits, then fails or returns.
private final class InterruptedConfigurationModule: PrimerAPIConfigurationModuleProtocol, AnalyticsSessionConfigProviding {
  static var apiClient: PrimerAPIClientProtocol?
  static var clientToken: JWTToken?
  static var decodedJWTToken: DecodedJWTToken?
  static var apiConfiguration: PrimerAPIConfiguration?

  private let fails: Bool
  private let whileReloading: @MainActor () -> Void

  init(fails: Bool, whileReloading: @escaping @MainActor () -> Void) {
    self.fails = fails
    self.whileReloading = whileReloading
  }

  static func resetSession() {}

  func setupSession(
    forClientToken clientToken: String,
    requestDisplayMetadata: Bool,
    requestClientTokenValidation: Bool,
    requestVaultedPaymentMethods: Bool
  ) async throws {
    await whileReloading()
    AppState.current.clientToken = fails ? nil : clientToken
    if fails { throw PrimerError.unknown(message: "reload failed") }
  }

  func updateSession(withActions actionsRequest: ClientSessionUpdateRequest) async throws {}

  func refreshSession() async throws {}

  func storeRequiredActionClientToken(_ newClientToken: String) async throws {}

  func makeAnalyticsSessionConfig(checkoutSessionId: String, clientToken: String, sdkVersion: String) -> AnalyticsSessionConfig? {
    nil
  }
}
