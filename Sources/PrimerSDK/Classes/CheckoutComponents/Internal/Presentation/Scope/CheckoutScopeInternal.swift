//
//  CheckoutScopeInternal.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
@MainActor
protocol CheckoutScopeInternal: PrimerCheckoutScope {
  var paymentMethodSelectionInternal: any PaymentMethodSelectionScopeInternal { get }
  var checkoutNavigator: CheckoutNavigator { get }

  var navigationStateStream: AsyncStream<CheckoutNavigationState> { get }
  /// True while the merchant's `onBeforePaymentCreate` handler has not answered.
  var isAwaitingPaymentDecisionStream: AsyncStream<Bool> { get }
  /// True while a picked method that pays once opened waits for the merchant before it opens.
  var isLaunchingPaymentMethodStream: AsyncStream<Bool> { get }
  var isAwaitingPaymentDecision: Bool { get }
  var isLaunchingPaymentMethod: Bool { get }
  var currentNavigationState: CheckoutNavigationState { get }
  var currentState: PrimerCheckoutState { get }
  var isPaymentInProgress: Bool { get }

  var availablePaymentMethods: [InternalPaymentMethod] { get }
  var hasAlternativeToCurrentMethod: Bool { get }
  var vaultedPaymentMethods: [PrimerHeadlessUniversalCheckout.VaultedPaymentMethod] { get }
  var selectedVaultedPaymentMethod: PrimerHeadlessUniversalCheckout.VaultedPaymentMethod? { get }
  var isVaultEditing: Bool { get }

  var isInitScreenEnabled: Bool { get }
  var isSuccessScreenEnabled: Bool { get }
  var isErrorScreenEnabled: Bool { get }
  var dismissalMechanism: [DismissalMechanism] { get }

  func updateNavigationState(_ newState: CheckoutNavigationState)
  func cancelActivePaymentMethod(returnToSelection: Bool, abandonsMethod: Bool)
  /// The sheet that shows the checkout started to close; it drops the merchant's pending decision.
  func checkoutWillClose()
  /// The shopper dragged that sheet back.
  func checkoutDidStay()
  func setSelectedVaultedPaymentMethod(_ method: PrimerHeadlessUniversalCheckout.VaultedPaymentMethod?)
  func setVaultEditing(_ editing: Bool)
  /// The message of the merchant's `onBeforePaymentCreate` abort that raised `error`, for the error screen.
  func merchantAbortMessage(for error: PrimerError) -> String?
  /// The payment method whose payment the processing route runs, `nil` for a saved one.
  var processingScope: (any PrimerPaymentMethodScope)? { get }
  /// Stops a wait for the shopper's app whose screen went away. True when one was running.
  func endExternalCompletionWait() -> Bool
  /// Holds the resume of that wait while a close of the checkout is under way.
  func holdExternalCompletionWait(_ isHeld: Bool)
  /// False when the failure came before any payment attempt, so a retry has nothing to repeat.
  var canRetryPayment: Bool { get }
  func retryPayment()
  func reload() async
}
