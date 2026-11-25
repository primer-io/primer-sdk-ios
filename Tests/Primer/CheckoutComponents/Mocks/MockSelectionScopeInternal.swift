//
//  MockSelectionScopeInternal.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK

/// Selection scope conforming to `PaymentMethodSelectionScopeInternal`, recording forwarded calls and
/// letting tests seed the current state and vaulted methods used to render the selection views.
@available(iOS 15.0, *)
@MainActor
final class MockSelectionScopeInternal: PaymentMethodSelectionScopeInternal {

  var stubbedCurrentState = PrimerPaymentMethodSelectionState()
  var stubbedVaultedPaymentMethods: [PrimerHeadlessUniversalCheckout.VaultedPaymentMethod] = []

  private(set) var selectedPaymentMethod: CheckoutPaymentMethod?
  private(set) var cancelCalled = false
  private(set) var showAllCalled = false
  private(set) var showOtherWaysCalled = false
  private(set) var paidWithVaulted = false
  private(set) var paidWithVaultedAndCvv: String?
  private(set) var selectedVaulted: PrimerHeadlessUniversalCheckout.VaultedPaymentMethod?
  private(set) var deletedVaulted: PrimerHeadlessUniversalCheckout.VaultedPaymentMethod?

  var continuation: AsyncStream<PrimerPaymentMethodSelectionState>.Continuation?
  lazy var stateStream: AsyncStream<PrimerPaymentMethodSelectionState> =
    AsyncStream { self.continuation = $0 }
  var state: AsyncStream<PrimerPaymentMethodSelectionState> { stateStream }

  var dismissalMechanism: [DismissalMechanism] = []
  var requiresCvvInput = false

  var currentState: PrimerPaymentMethodSelectionState { stubbedCurrentState }
  var vaultedPaymentMethods: [PrimerHeadlessUniversalCheckout.VaultedPaymentMethod] { stubbedVaultedPaymentMethods }

  var vaultContinuation: AsyncStream<[PrimerHeadlessUniversalCheckout.VaultedPaymentMethod]>.Continuation?
  lazy var vaultStream: AsyncStream<[PrimerHeadlessUniversalCheckout.VaultedPaymentMethod]> =
    AsyncStream { self.vaultContinuation = $0 }
  var vaultedPaymentMethodsStream: AsyncStream<[PrimerHeadlessUniversalCheckout.VaultedPaymentMethod]> {
    vaultStream
  }
  var vaultedPaymentMethodsError: PrimerError?
  var vaultedPaymentMethodsErrorStream: AsyncStream<PrimerError?> { AsyncStream { $0.finish() } }

  func onPaymentMethodSelected(paymentMethod: CheckoutPaymentMethod) { selectedPaymentMethod = paymentMethod }
  func cancel() { cancelCalled = true }
  func payWithVaultedPaymentMethod() async { paidWithVaulted = true }
  func payWithVaultedPaymentMethodAndCvv(_ cvv: String) async { paidWithVaultedAndCvv = cvv }
  var stubbedCvvValidation: (isValid: Bool, errorMessage: String?) = (false, nil)
  private(set) var validatedCvv: String?
  func validateCvv(_ cvv: String) -> (isValid: Bool, errorMessage: String?) {
    validatedCvv = cvv
    return stubbedCvvValidation
  }
  func showAllVaultedPaymentMethods() { showAllCalled = true }
  func showOtherWaysToPay() { showOtherWaysCalled = true }
  func syncSelectedVaultedPaymentMethod() {}
  func collapsePaymentMethods() {}
  func selectVaultedPaymentMethod(_ method: PrimerHeadlessUniversalCheckout.VaultedPaymentMethod) {
    selectedVaulted = method
  }
  func deleteVaultedPaymentMethod(_ method: PrimerHeadlessUniversalCheckout.VaultedPaymentMethod) async throws {
    deletedVaulted = method
  }
}
