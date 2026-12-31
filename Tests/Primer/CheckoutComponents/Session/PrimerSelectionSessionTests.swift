//
//  PrimerSelectionSessionTests.swift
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
final class PrimerSelectionSessionTests: XCTestCase {

  private final class StubSelectionScope: PrimerPaymentMethodSelectionScope {
    var continuation: AsyncStream<PrimerPaymentMethodSelectionState>.Continuation?
    private(set) var selectedPaymentMethod: CheckoutPaymentMethod?

    lazy var stateStream: AsyncStream<PrimerPaymentMethodSelectionState> =
      AsyncStream { self.continuation = $0 }
    var state: AsyncStream<PrimerPaymentMethodSelectionState> { stateStream }

    var dismissalMechanism: [DismissalMechanism] = []
    var requiresCvvInput = false

    func onPaymentMethodSelected(paymentMethod: CheckoutPaymentMethod) {
      selectedPaymentMethod = paymentMethod
    }
    func cancel() {}
    func payWithVaultedPaymentMethod() async {}
    func payWithVaultedPaymentMethodAndCvv(_ cvv: String) async {}
    func validateCvv(_ cvv: String) -> (isValid: Bool, errorMessage: String?) { (false, nil) }
    func showAllVaultedPaymentMethods() {}
    func showOtherWaysToPay() {}
  }

  /// Selection scope conforming to `PaymentMethodSelectionScopeInternal`, recording forwarded calls.
  private final class TrackingSelectionScope: PaymentMethodSelectionScopeInternal {
    var continuation: AsyncStream<PrimerPaymentMethodSelectionState>.Continuation?

    private(set) var selectedPaymentMethod: CheckoutPaymentMethod?
    private(set) var cancelCalled = false
    private(set) var showAllCalled = false
    private(set) var selectedVaulted: PrimerHeadlessUniversalCheckout.VaultedPaymentMethod?
    private(set) var deletedVaulted: PrimerHeadlessUniversalCheckout.VaultedPaymentMethod?
    private(set) var paidWithVaulted = false

    var stubbedVaultedPaymentMethods: [PrimerHeadlessUniversalCheckout.VaultedPaymentMethod] = []
    var stubbedCurrentState = PrimerPaymentMethodSelectionState()

    lazy var stateStream: AsyncStream<PrimerPaymentMethodSelectionState> =
      AsyncStream { self.continuation = $0 }
    var state: AsyncStream<PrimerPaymentMethodSelectionState> { stateStream }

    var dismissalMechanism: [DismissalMechanism] = []
    var requiresCvvInput = false

    var currentState: PrimerPaymentMethodSelectionState { stubbedCurrentState }

    var vaultedPaymentMethods: [PrimerHeadlessUniversalCheckout.VaultedPaymentMethod] {
      stubbedVaultedPaymentMethods
    }

    var vaultContinuation: AsyncStream<[PrimerHeadlessUniversalCheckout.VaultedPaymentMethod]>.Continuation?
    lazy var vaultStream: AsyncStream<[PrimerHeadlessUniversalCheckout.VaultedPaymentMethod]> =
      AsyncStream { self.vaultContinuation = $0 }
    var vaultedPaymentMethodsStream: AsyncStream<[PrimerHeadlessUniversalCheckout.VaultedPaymentMethod]> {
      vaultStream
    }

    func onPaymentMethodSelected(paymentMethod: CheckoutPaymentMethod) {
      selectedPaymentMethod = paymentMethod
    }
    func cancel() { cancelCalled = true }
    func payWithVaultedPaymentMethod() async { paidWithVaulted = true }
    func payWithVaultedPaymentMethodAndCvv(_ cvv: String) async {}
    func validateCvv(_ cvv: String) -> (isValid: Bool, errorMessage: String?) { (false, nil) }
    func showAllVaultedPaymentMethods() { showAllCalled = true }
    func showOtherWaysToPay() {}

    func syncSelectedVaultedPaymentMethod() {}
    func collapsePaymentMethods() {}
    func setLoading(_ isLoading: Bool) {}
    func selectVaultedPaymentMethod(_ method: PrimerHeadlessUniversalCheckout.VaultedPaymentMethod) {
      selectedVaulted = method
    }
    func deleteVaultedPaymentMethod(_ method: PrimerHeadlessUniversalCheckout.VaultedPaymentMethod) async throws {
      deletedVaulted = method
    }
  }

  private func makeVaultedPaymentMethod(
    id: String = "vault_1"
  ) -> PrimerHeadlessUniversalCheckout.VaultedPaymentMethod {
    let data = try! JSONSerialization.data(withJSONObject: ["last4Digits": "4242"]) // swiftlint:disable:this force_try
    let instrumentData = try! JSONDecoder().decode( // swiftlint:disable:this force_try
      Response.Body.Tokenization.PaymentInstrumentData.self,
      from: data
    )
    return PrimerHeadlessUniversalCheckout.VaultedPaymentMethod(
      id: id,
      paymentMethodType: PrimerPaymentMethodType.paymentCard.rawValue,
      paymentInstrumentType: .paymentCard,
      paymentInstrumentData: instrumentData,
      analyticsId: "analytics_\(id)"
    )
  }

  func test_init_seedsDefaultState() {
    let session = PrimerSelectionSession(scope: StubSelectionScope())
    XCTAssertTrue(session.state.paymentMethods.isEmpty)
  }

  func test_init_seedsStateFromInternalScopeCurrentState() {
    // Given
    let scope = TrackingSelectionScope()
    var seeded = PrimerPaymentMethodSelectionState()
    seeded.paymentMethods = [CheckoutPaymentMethod(id: "pm_1", type: "PAYMENT_CARD", name: "Card")]
    scope.stubbedCurrentState = seeded

    // When
    let session = PrimerSelectionSession(scope: scope)

    // Then
    XCTAssertEqual(session.state.paymentMethods.map(\.id), ["pm_1"])
  }

  func test_stateStream_updatesPublishedState() async throws {
    let scope = StubSelectionScope()
    let session = PrimerSelectionSession(scope: scope)

    // Wait for the session's observation task to start iterating scope.state,
    // which is when the stream's continuation becomes available.
    try await withTimeout(2.0) { [scope] in
      while scope.continuation == nil { await Task.yield() }
    }

    var updated = PrimerPaymentMethodSelectionState()
    updated.isLoading = true
    scope.continuation?.yield(updated)

    try await withTimeout(2.0) { [session] in
      while !session.state.isLoading { await Task.yield() }
    }
    XCTAssertTrue(session.state.isLoading)
  }

  func test_vaultedPaymentMethods_emptyWhenScopeNotInternal() {
    // A non-`PaymentMethodSelectionScopeInternal` scope yields no vaulted methods.
    let session = PrimerSelectionSession(scope: StubSelectionScope())
    XCTAssertTrue(session.vaultedPaymentMethods.isEmpty)
  }

  func test_vaultedPaymentMethods_seededFromScopeAtInit() {
    // Given
    let scope = TrackingSelectionScope()
    scope.stubbedVaultedPaymentMethods = [makeVaultedPaymentMethod(id: "v1")]

    // When
    let session = PrimerSelectionSession(scope: scope)

    // Then
    XCTAssertEqual(session.vaultedPaymentMethods.map(\.id), ["v1"])
  }

  // Regression: the list used to be a plain computed getter, so a merchant's own inline list never
  // re-rendered after a delete — nothing published when the set changed.
  func test_vaultedPaymentMethodsStream_updatesPublishedList() async throws {
    // Given
    let scope = TrackingSelectionScope()
    let session = PrimerSelectionSession(scope: scope)

    try await withTimeout(2.0) { [scope] in
      while scope.vaultContinuation == nil { await Task.yield() }
    }

    // When
    scope.vaultContinuation?.yield([makeVaultedPaymentMethod(id: "v9")])

    // Then
    try await withTimeout(2.0) { [session] in
      while session.vaultedPaymentMethods.isEmpty { await Task.yield() }
    }
    XCTAssertEqual(session.vaultedPaymentMethods.map(\.id), ["v9"])
  }

  // MARK: - Selection forwarding

  func test_select_forwardsToOnPaymentMethodSelected() {
    // Given
    let scope = TrackingSelectionScope()
    let session = PrimerSelectionSession(scope: scope)
    let method = CheckoutPaymentMethod(id: "pm_1", type: "PAYMENT_CARD", name: "Card")

    // When
    session.select(method)

    // Then
    XCTAssertEqual(scope.selectedPaymentMethod, method)
  }

  func test_cancel_forwardsToScope() {
    // Given
    let scope = TrackingSelectionScope()

    // When
    PrimerSelectionSession(scope: scope).cancel()

    // Then
    XCTAssertTrue(scope.cancelCalled)
  }

  // MARK: - Vaulted forwarding

  // `selectVaulted` is the pay verb, matching Android's `controller.select(method)`. It marks first
  // so the SDK's own screens act on the same card, then charges it.
  func test_selectVaulted_marksTheMethod() {
    // Given
    let scope = TrackingSelectionScope()
    let session = PrimerSelectionSession(scope: scope)
    let method = makeVaultedPaymentMethod(id: "v1")

    // When
    session.selectVaulted(method)

    // Then
    XCTAssertEqual(scope.selectedVaulted?.id, "v1")
  }

  func test_selectVaulted_paysWithTheMethod() async throws {
    // Given
    let scope = TrackingSelectionScope()
    let session = PrimerSelectionSession(scope: scope)

    // When
    session.selectVaulted(makeVaultedPaymentMethod(id: "v1"))

    // Then — the pay call is wrapped in a Task so the method itself stays synchronous
    try await withTimeout(2.0) { [scope] in
      while !scope.paidWithVaulted { await Task.yield() }
    }
    XCTAssertTrue(scope.paidWithVaulted)
  }

  // A session kept across `refresh()` holds a scope that the checkout no longer syncs.
  func test_selectVaulted_onAScopeTheCheckoutNoLongerSyncs_paysTheMethodPassedIn() async throws {
    // Given
    let checkoutScope = try await ContainerTestHelpers.createSettledCheckoutScope()
    addTeardownBlock { await ContainerTestHelpers.resetSharedContainer() }
    let interactor = RecordingVaultInteractor()
    let container = try await ContainerTestHelpers.createTestContainer()
    _ = try await container.register(SubmitVaultedPaymentInteractor.self).asSingleton().with { _ in interactor }
    await DIContainer.setContainer(container)
    let scope = DefaultPaymentMethodSelectionScope(checkoutScope: checkoutScope)
    checkoutScope.setVaultedPaymentMethods([makeVaultedPaymentMethod(id: "v1"), makeVaultedPaymentMethod(id: "v2")])
    scope.syncSelectedVaultedPaymentMethod()

    // When
    PrimerSelectionSession(scope: scope).selectVaulted(makeVaultedPaymentMethod(id: "v2"))

    // Then
    for _ in 0 ..< 200 where interactor.paidId == nil {
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    XCTAssertEqual(interactor.paidId, "v2")
  }

  func test_setSelectedVaulted_marksWithoutPaying() async throws {
    // Given
    let scope = TrackingSelectionScope()
    let session = PrimerSelectionSession(scope: scope)

    // When
    session.setSelectedVaulted(makeVaultedPaymentMethod(id: "v1"))
    await Task.yield()

    // Then
    XCTAssertEqual(scope.selectedVaulted?.id, "v1")
    XCTAssertFalse(scope.paidWithVaulted)
  }

  // Regression: `delete(_:)` used to only route to a confirmation screen — a navigation state the
  // inline host never presents — so nothing was ever deleted from merchant code.
  func test_delete_deletesTheVaultedMethod() async throws {
    // Given
    let scope = TrackingSelectionScope()
    let session = PrimerSelectionSession(scope: scope)
    let method = makeVaultedPaymentMethod(id: "v2")

    // When
    try await session.delete(method)

    // Then
    XCTAssertEqual(scope.deletedVaulted?.id, "v2")
  }

  func test_showAll_forwardsToShowAllVaultedPaymentMethods() {
    // Given
    let scope = TrackingSelectionScope()

    // When
    PrimerSelectionSession(scope: scope).showAll()

    // Then
    XCTAssertTrue(scope.showAllCalled)
  }

  func test_vaultedPaymentMethods_readsFromInternalScope() {
    // Given
    let scope = TrackingSelectionScope()
    scope.stubbedVaultedPaymentMethods = [makeVaultedPaymentMethod(id: "v1"), makeVaultedPaymentMethod(id: "v2")]
    let session = PrimerSelectionSession(scope: scope)

    // Then
    XCTAssertEqual(session.vaultedPaymentMethods.map(\.id), ["v1", "v2"])
  }
}

@available(iOS 15.0, *)
private final class RecordingVaultInteractor: SubmitVaultedPaymentInteractor, @unchecked Sendable {
  private(set) var paidId: String?

  func execute(
    vaultedPaymentMethodId: String,
    paymentMethodType: String,
    additionalData: PrimerVaultedPaymentMethodAdditionalData?
  ) async throws -> PaymentResult {
    paidId = vaultedPaymentMethodId
    return PaymentResult(paymentId: "payment", status: .success)
  }
}
