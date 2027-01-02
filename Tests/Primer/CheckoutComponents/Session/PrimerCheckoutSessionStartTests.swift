//
//  PrimerCheckoutSessionStartTests.swift
//
//  Copyright © 2027 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@testable import PrimerSDK
import XCTest

/// `start()` with the real initializer, against a backend setup the test holds open.
@available(iOS 15.0, *)
@MainActor
final class PrimerCheckoutSessionStartTests: XCTestCase {

  private var completions: [PrimerCheckoutState] = []

  override func setUp() async throws {
    try await super.setUp()
    await ContainerTestHelpers.resetSharedContainer()
  }

  override func tearDown() async throws {
    await ContainerTestHelpers.resetSharedContainer()
    SDKSessionHelper.tearDown()
    PrimerDelegateProxy.clientSessionObserver = nil
    PrimerInternal.shared.checkoutSessionId = nil
    PrimerInternal.shared.sdkIntegrationType = nil
    PrimerInternal.shared.intent = nil
    completions = []
    try await super.tearDown()
  }

  func test_cancel_whileInitializing_discardsWhatInitializeBuilt() async throws {
    // Given
    let gate = HeldConfigurationModule()
    let sut = makeSession()
    let start = try await startHeld(sut, by: gate)

    // When
    sut.cancel()
    gate.finishSetup()
    await start.value

    // Then
    assertDiscarded(sut)
  }

  func test_cancel_whileInitializing_dropsTheInitializeFailure() async throws {
    // Given
    let gate = HeldConfigurationModule()
    let sut = makeSession()
    let start = try await startHeld(sut, by: gate)

    // When
    sut.cancel()
    gate.finishSetup(throwing: TestError.networkFailure)
    await start.value

    // Then
    assertDiscarded(sut)
  }

  func test_initializeFailure_reportsTheDeliveredErrorOnce() async throws {
    // Given
    let gate = HeldConfigurationModule()
    let sut = makeSession()
    var reported: [PrimerError] = []
    sut.reportInitFailure = { reported.append($0) }
    let start = try await startHeld(sut, by: gate)

    // When
    gate.finishSetup(throwing: TestError.networkFailure)
    await start.value

    // Then
    guard case let .failure(error, _) = completions.last else { return XCTFail("Expected a failure, got \(completions)") }
    XCTAssertEqual(reported.map(\.diagnosticsId), [error.diagnosticsId])
  }

  func test_cancel_whileInitializing_reportsNoInitFailure() async throws {
    // Given
    let gate = HeldConfigurationModule()
    let sut = makeSession()
    var reported: [PrimerError] = []
    sut.reportInitFailure = { reported.append($0) }
    let start = try await startHeld(sut, by: gate)

    // When
    sut.cancel()
    gate.finishSetup(throwing: TestError.networkFailure)
    await start.value

    // Then
    XCTAssertTrue(reported.isEmpty)
  }

  // No configuration, so the scope fails to load payment methods; it reports through the session.
  func test_scopeFailingToLoadOnTheFirstStart_reportsTheInitFailureOnce() async throws {
    // Given
    let gate = HeldConfigurationModule()
    let sut = makeSession()
    var reported: [PrimerError] = []
    sut.reportInitFailure = { reported.append($0) }
    let start = try await startHeld(sut, by: gate)

    // When
    gate.finishSetup()
    await start.value

    // Then
    guard case let .failure(error, _) = completions.last else { return XCTFail("Expected a failure, got \(completions)") }
    XCTAssertEqual(reported.map(\.diagnosticsId), [error.diagnosticsId])
  }

  func test_setUpAgainAfterItWasReady_whenTheSetupFails_reportsNoInitFailure() async throws {
    // Given
    let sut = makeSession()
    var reported: [PrimerError] = []
    sut.reportInitFailure = { reported.append($0) }
    let first = try await startUntilReady(sut)
    XCTAssertEqual(sut.phase, .ready)
    let gate = HeldConfigurationModule()
    let again = try await startAgainAfterAnotherCheckoutReplacedIt(sut, by: gate)

    // When
    gate.finishSetup(throwing: TestError.networkFailure)
    await again.value
    await first.value

    // Then
    guard case .failure = completions.last else { return XCTFail("Expected the new setup's failure, got \(completions)") }
    XCTAssertTrue(reported.isEmpty, "Reported \(reported)")
  }

  func test_setUpAgainAfterItWasReady_whenTheScopeFailsToLoad_reportsNoInitFailure() async throws {
    // Given
    let sut = makeSession()
    var reported: [PrimerError] = []
    sut.reportInitFailure = { reported.append($0) }
    let first = try await startUntilReady(sut)
    XCTAssertEqual(sut.phase, .ready)
    // No configuration for the new setup, so its scope finds no payment methods.
    SDKSessionHelper.tearDown()
    let gate = HeldConfigurationModule()
    let again = try await startAgainAfterAnotherCheckoutReplacedIt(sut, by: gate)

    // When
    gate.finishSetup()
    await again.value
    await first.value

    // Then
    guard case .failure = completions.last else { return XCTFail("Expected the new scope's failure, got \(completions)") }
    XCTAssertTrue(reported.isEmpty, "Reported \(reported)")
  }

  func test_newStartAfterAReadySessionWasDismissed_reportsItsInitFailure() async throws {
    // Given
    let sut = makeSession()
    var reported: [PrimerError] = []
    sut.reportInitFailure = { reported.append($0) }
    let first = try await startUntilReady(sut)
    sut.checkoutScope?.onDismiss()
    await first.value
    let gate = HeldConfigurationModule()
    let restart = try await startHeld(sut, by: gate)

    // When
    gate.finishSetup(throwing: TestError.networkFailure)
    await restart.value

    // Then
    guard case let .failure(error, _) = completions.last else { return XCTFail("Expected a failure, got \(completions)") }
    XCTAssertEqual(reported.map(\.diagnosticsId), [error.diagnosticsId])
  }

  func test_startTaskCancelled_whileInitializing_discardsWhatInitializeBuilt() async throws {
    // Given
    let gate = HeldConfigurationModule()
    let sut = makeSession()
    let start = try await startHeld(sut, by: gate)

    // When: the held setup ends with the task and succeeds.
    start.cancel()
    await start.value

    // Then
    assertDiscarded(sut)
  }

  func test_cancelledInitializeReturningLate_keepsWhatAnotherCheckoutWithTheSameTokenSet() async throws {
    // Given: the cancelled start's cleanup has run, then another checkout installs its container.
    let gate = HeldConfigurationModule()
    let sut = makeSession()
    let start = try await startHeld(sut, by: gate)
    sut.cancel()
    try await withTimeout(3) {
      while await DIContainer.current != nil { try await Task.sleep(nanoseconds: 1_000_000) }
    }
    let otherCheckouts = Container()
    await DIContainer.setContainer(otherCheckouts)
    PrimerInternal.shared.checkoutSessionId = "other-checkout"

    // When
    gate.finishSetup()
    await start.value

    // Then
    await assertCurrentContainer(is: otherCheckouts)
    XCTAssertEqual(PrimerInternal.shared.checkoutSessionId, "other-checkout")
    XCTAssertEqual(AppState.current.clientToken, MockAppState.mockClientToken, "The other checkout lost its client token")
    XCTAssertTrue(completions.isEmpty, "Expected no outcome, got \(completions)")
  }

  func test_restart_keepsItsSession_whenTheCancelledInitializeReturnsLate() async throws {
    // Given: a card on the configuration, so the restart reaches `.ready`.
    SDKSessionHelper.setUp()
    let firstGate = HeldConfigurationModule()
    let secondGate = HeldConfigurationModule()
    let sut = makeSession()
    let first = try await startHeld(sut, by: firstGate)
    sut.cancel()
    let second = try await startHeld(sut, by: secondGate)
    secondGate.finishSetup()
    try await withTimeout(3) { [sut] in
      while sut.phase != .ready { try await Task.sleep(nanoseconds: 1_000_000) }
    }
    let restartedScope = sut.checkoutScope

    // When
    firstGate.finishSetup()
    let firstReturned = expectation(description: "first start returned")
    Task {
      await first.value
      firstReturned.fulfill()
    }
    await fulfillment(of: [firstReturned], timeout: 3)

    // Then
    XCTAssertEqual(sut.phase, .ready)
    XCTAssertNotNil(restartedScope)
    XCTAssertTrue(sut.checkoutScope === restartedScope)
    XCTAssertEqual(restartedScope?.checkoutNavigator.checkoutCoordinator.navigationStack, [.paymentMethodSelection])
    XCTAssertTrue(PrimerDelegateProxy.clientSessionObserver === sut)
    XCTAssertNotNil(DIContainer.currentSync)
    XCTAssertEqual(AppState.current.clientToken, MockAppState.mockClientToken)
    XCTAssertTrue(completions.isEmpty, "Expected no outcome, got \(completions)")

    second.cancel()
    sut.cancel()
    await second.value
  }

  func test_cancel_whenReady_keepsTheContainerAnotherCheckoutInstalled() async throws {
    // Given: another checkout installed its container after this one became ready.
    SDKSessionHelper.setUp()
    let gate = HeldConfigurationModule()
    let sut = makeSession()
    let start = try await startHeld(sut, by: gate)
    gate.finishSetup()
    try await withTimeout(3) { [sut] in
      while sut.phase != .ready { try await Task.sleep(nanoseconds: 1_000_000) }
    }
    let otherCheckouts = Container()
    await DIContainer.setContainer(otherCheckouts)

    // When
    sut.cancel()
    await start.value
    // why: the clear runs in a task of its own, so give it time to run
    try await Task.sleep(nanoseconds: 100_000_000)

    // Then
    await assertCurrentContainer(is: otherCheckouts)
  }

  func test_start_afterTheInitializeFailed_deliversTheRestartedOutcome() async throws {
    // Given
    let gate = HeldConfigurationModule()
    let sut = makeSession()
    let failed = try await startHeld(sut, by: gate)
    gate.finishSetup(throwing: TestError.networkFailure)
    await failed.value

    // When
    try await restartAndPay(sut)

    // Then
    assertFailureThenSuccess()
  }

  func test_start_afterTheScopeFailedBeforeReady_deliversTheRestartedOutcome() async throws {
    // Given: no configuration, so the scope fails to load payment methods.
    let gate = HeldConfigurationModule()
    let sut = makeSession()
    let failed = try await startHeld(sut, by: gate)
    gate.finishSetup()
    await failed.value

    // When
    try await restartAndPay(sut)

    // Then
    assertFailureThenSuccess()
  }

  func test_start_afterTheSessionWasDismissed_deliversTheRestartedOutcome() async throws {
    // Given
    let sut = makeSession()
    let start = try await startUntilReady(sut)
    sut.checkoutScope?.onDismiss()
    await start.value

    // When
    try await restartAndPay(sut)

    // Then
    guard completions.count == 2, completions.first == .dismissed, case .success = completions.last else {
      return XCTFail("Expected [.dismissed, .success], got \(completions)")
    }
  }

  func test_start_afterTheSessionPaid_staysEnded() async throws {
    // Given - the paid checkout can be dismissed after its success
    let sut = makeSession()
    let start = try await startUntilReady(sut)
    let paid = sut.checkoutScope
    paid?.handlePaymentSuccess(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success))
    await start.value
    paid?.onDismiss()

    // When
    try await withTimeout(3) { await sut.start() }

    // Then
    XCTAssertNotNil(paid)
    XCTAssertTrue(sut.checkoutScope === paid, "The paid session started again")
    XCTAssertEqual(completions.count, 1)
  }

  private func startUntilReady(_ sut: PrimerCheckoutSession) async throws -> Task<Void, Never> {
    SDKSessionHelper.setUp()
    let gate = HeldConfigurationModule()
    let start = try await startHeld(sut, by: gate)
    gate.finishSetup()
    try await withTimeout(3) { [sut] in
      while sut.phase != .ready { try await Task.sleep(nanoseconds: 1_000_000) }
    }
    return start
  }

  /// Installs another checkout's container, as a second checkout does, then starts `sut` again, which sets it up again.
  private func startAgainAfterAnotherCheckoutReplacedIt(
    _ sut: PrimerCheckoutSession,
    by gate: HeldConfigurationModule
  ) async throws -> Task<Void, Never> {
    await DIContainer.setContainer(Container())
    return try await startHeld(sut, by: gate)
  }

  /// Starts `sut` again with a card configured, and pays once it is ready.
  private func restartAndPay(_ sut: PrimerCheckoutSession) async throws {
    SDKSessionHelper.setUp()
    let gate = HeldConfigurationModule()
    let restart = try await startHeld(sut, by: gate)
    gate.finishSetup()
    try await withTimeout(3) { [sut] in
      while sut.phase != .ready { try await Task.sleep(nanoseconds: 1_000_000) }
    }
    sut.checkoutScope?.handlePaymentSuccess(PaymentResult(paymentId: TestData.PaymentIds.success, status: .success))
    await restart.value
  }

  private func assertFailureThenSuccess(file: StaticString = #filePath, line: UInt = #line) {
    guard completions.count == 2, case .failure = completions.first, case .success = completions.last else {
      return XCTFail("Expected [.failure, .success], got \(completions)", file: file, line: line)
    }
  }

  // MARK: - CheckoutSDKInitializer.cleanup()

  func test_cleanup_clearsTheContainerItInstalled() async {
    // Given
    let sut = await makeInitializerThatInstalledItsContainer()

    // When
    await sut.cleanup().value

    // Then
    let current = await DIContainer.current
    XCTAssertNil(current)
    XCTAssertNil(DIContainer.currentSync)
  }

  func test_cleanup_keepsTheContainerAnotherCheckoutInstalled() async {
    // Given
    let sut = await makeInitializerThatInstalledItsContainer()
    let otherCheckouts = Container()
    await DIContainer.setContainer(otherCheckouts)

    // When
    await sut.cleanup().value

    // Then
    await assertCurrentContainer(is: otherCheckouts)
  }

  func test_cleanup_beforeInitialize_clearsNothing() async {
    // Given
    let otherCheckouts = Container()
    await DIContainer.setContainer(otherCheckouts)

    // When
    await makeInitializer(HeldConfigurationModule()).cleanup().value

    // Then
    await assertCurrentContainer(is: otherCheckouts)
  }

  // Two checkouts can use one client token, so the end of a replaced one must not take it from the one that pays.
  func test_cleanup_whileAnotherCheckoutPays_keepsTheClientToken() async throws {
    // Given
    let (sut, _) = try await makeInitializedCheckout()
    let (_, otherScope) = try await makeInitializedCheckout()
    otherScope.isCompletingPayment = true
    PrimerInternal.shared.checkoutSessionId = nil

    // When
    await sut.cleanup().value

    // Then
    XCTAssertEqual(AppState.current.clientToken, MockAppState.mockClientToken)
  }

  // MARK: - A setup another checkout replaced

  func test_waitForClientToken_duringItsOwnPayment_returnsAtOnce() async throws {
    // Given
    let (sut, scope) = try await makeInitializedCheckout()
    scope.isCompletingPayment = true

    // When
    let mayTakeTheToken = try await withTimeout(1) { await sut.waitForClientToken() }

    // Then
    XCTAssertTrue(mayTakeTheToken)
  }

  func test_payment_afterAnotherCheckoutInstalledItsContainer_failsWithoutAskingTheMerchant() async throws {
    // Given
    let (sut, scope) = try await makeInitializedCheckout()
    scope.onBeforePaymentCreate = { _, _ in XCTFail("The merchant was asked about a payment that cannot run") }
    await DIContainer.setContainer(Container())

    // When
    do {
      try await scope.invokeBeforePaymentCreate(paymentMethodType: "PAYMENT_CARD")
      XCTFail("The payment would run on the other checkout's client token")
    } catch {
      // Then
      guard case .invalidClientToken = error as? PrimerError else { return XCTFail("Got \(error)") }
    }
    XCTAssertTrue(sut.isContainerReplaced)
  }

  // Drop-in and Headless set the legacy session id, which leaves this checkout's container in place.
  func test_payment_afterOnlyTheLegacySessionIdChanged_continues() async throws {
    // Given
    let (sut, scope) = try await makeInitializedCheckout()
    PrimerInternal.shared.checkoutSessionId = "drop-in"

    // When / Then - should not throw
    try await scope.invokeBeforePaymentCreate(paymentMethodType: "PAYMENT_CARD")
    XCTAssertFalse(sut.isContainerReplaced)
  }

  private func makeInitializedCheckout() async throws -> (CheckoutSDKInitializer, DefaultCheckoutScope) {
    let gate = HeldConfigurationModule()
    gate.finishSetup()
    let initializer = makeInitializer(gate)
    return (initializer, try await initializer.initialize().checkoutScope)
  }

  private func makeInitializer(_ configurationModule: HeldConfigurationModule) -> CheckoutSDKInitializer {
    CheckoutSDKInitializer(
      clientToken: MockAppState.mockClientToken,
      primerSettings: PrimerSettings(),
      navigator: CheckoutNavigator(),
      presentationContext: .fromPaymentSelection,
      configurationModule: configurationModule
    )
  }

  /// The backend setup fails after `configure()` installed the container, so the container stays.
  private func makeInitializerThatInstalledItsContainer(file: StaticString = #filePath, line: UInt = #line) async -> CheckoutSDKInitializer {
    let gate = HeldConfigurationModule()
    gate.finishSetup(throwing: TestError.networkFailure)
    let sut = makeInitializer(gate)
    _ = try? await sut.initialize()
    XCTAssertNotNil(DIContainer.currentSync, file: file, line: line)
    return sut
  }

  private func assertCurrentContainer(is expected: Container, file: StaticString = #filePath, line: UInt = #line) async {
    let current = await DIContainer.current
    XCTAssertTrue((current as? Container) === expected, file: file, line: line)
    XCTAssertTrue((DIContainer.currentSync as? Container) === expected, file: file, line: line)
  }

  private func makeSession() -> PrimerCheckoutSession {
    let sut = PrimerCheckoutSession(clientToken: MockAppState.mockClientToken)
    sut.setCompletionHandler { [unowned self] in completions.append($0) }
    return sut
  }

  /// Starts `sut` and returns once its `initialize()` waits on `gate`.
  private func startHeld(_ sut: PrimerCheckoutSession, by gate: HeldConfigurationModule) async throws -> Task<Void, Never> {
    sut.configurationModule = gate
    let task = Task { await sut.start() }
    try await withTimeout(3) { await gate.waitForSetup() }
    return task
  }

  private func assertDiscarded(_ sut: PrimerCheckoutSession, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(sut.phase, .initializing, file: file, line: line)
    XCTAssertNil(sut.checkoutScope, file: file, line: line)
    XCTAssertNil(sut.initializer, file: file, line: line)
    XCTAssertNil(PrimerDelegateProxy.clientSessionObserver, file: file, line: line)
    XCTAssertNil(DIContainer.currentSync, file: file, line: line)
    XCTAssertNil(AppState.current.clientToken, "The late setup left its client token", file: file, line: line)
    XCTAssertNil(PrimerInternal.shared.checkoutSessionId, file: file, line: line)
    XCTAssertTrue(completions.isEmpty, "Expected no outcome, got \(completions)", file: file, line: line)
  }
}

/// Holds `setupSession` until the test finishes it, so the test can act while `initialize()` runs.
private final class HeldConfigurationModule: PrimerAPIConfigurationModuleProtocol, AnalyticsSessionConfigProviding {
  static var apiClient: PrimerAPIClientProtocol?
  static var clientToken: JWTToken?
  static var decodedJWTToken: DecodedJWTToken?
  static var apiConfiguration: PrimerAPIConfiguration?

  private let (setups, setupStarted) = AsyncStream.makeStream(of: Void.self)
  private let (answers, answer) = AsyncStream.makeStream(of: Error?.self)
  /// What the test configured, because the cleanup of an earlier start clears it and the real setup fetches it again.
  private let configuration = AppState.current.apiConfiguration

  static func resetSession() {}

  func waitForSetup() async {
    for await _ in setups { return }
  }

  func finishSetup(throwing error: Error? = nil) {
    answer.yield(error)
  }

  func setupSession(
    forClientToken clientToken: String,
    requestDisplayMetadata: Bool,
    requestClientTokenValidation: Bool,
    requestVaultedPaymentMethods: Bool
  ) async throws {
    setupStarted.yield()
    // A cancelled task stops waiting and the setup succeeds.
    for await error in answers {
      if let error {
        AppState.current.clientToken = nil
        throw error
      }
      break
    }
    AppState.current.clientToken = clientToken
    AppState.current.apiConfiguration = configuration
  }

  func updateSession(withActions actionsRequest: ClientSessionUpdateRequest) async throws {}

  func refreshSession() async throws {}

  func storeRequiredActionClientToken(_ newClientToken: String) async throws {}

  func makeAnalyticsSessionConfig(checkoutSessionId: String, clientToken: String, sdkVersion: String) -> AnalyticsSessionConfig? {
    nil
  }
}
