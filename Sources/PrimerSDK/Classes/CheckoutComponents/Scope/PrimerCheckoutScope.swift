//
//  PrimerCheckoutScope.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

/// Closure type for the `onBeforePaymentCreate` callback.
/// Provides payment method data and a decision handler to continue or abort payment creation.
@available(iOS 15.0, *)
public typealias BeforePaymentCreateHandler = @Sendable (_ data: PrimerCheckoutPaymentMethodData,
                                                        _ decisionHandler: @escaping (PrimerPaymentCreationDecision) -> Void) -> Void

/// Supplies the shipping options for an address while the wallet sheet is open. Called on sheet open
/// and on every address change, and must return within 20 seconds. With `onShippingOptionChange` also
/// set, an empty list shows the wallet's "cannot deliver to this address" message. Without it, the SDK
/// ignores the list and only refreshes the total. `nil` unregisters the handler.
@available(iOS 15.0, *)
public typealias ShippingAddressChangeHandler =
  @Sendable (_ change: PrimerShippingAddressChange) async throws -> [PrimerShippingOption]

/// The shopper selected an option, or the default is being committed. Have your backend `PATCH`
/// `order.shipping` to the option, then return. The SDK re-reads the session, checks it matches,
/// refreshes the total and only then allows authorization. Must return within 20 seconds. `nil`
/// unregisters the handler.
@available(iOS 15.0, *)
public typealias ShippingOptionChangeHandler =
  @Sendable (_ change: PrimerShippingOptionChange) async throws -> Void

/// The main scope interface for PrimerCheckout, providing lifecycle control and customizable UI components.
@available(iOS 15.0, *)
@MainActor
protocol PrimerCheckoutScope: AnyObject {

  /// The current state of the checkout flow as an async stream.
  var state: AsyncStream<PrimerCheckoutState> { get }

  // MARK: - Nested Scopes

  var paymentMethodSelection: PrimerPaymentMethodSelectionScope { get }

  // MARK: - Dynamic Payment Method Scope Access

  /// Gets a payment method scope using type-safe metatype (recommended approach).
  /// This is the preferred method for static type-safe access to payment method scopes.
  /// - Parameter scopeType: The scope type to create (e.g., PrimerCardFormScope.self)
  /// - Returns: A configured scope instance for the payment method, or nil if not registered
  ///
  /// Example usage:
  /// ```swift
  /// let cardFormScope = checkoutScope.getPaymentMethodScope(PrimerCardFormScope.self)
  /// ```
  func getPaymentMethodScope<T: PrimerPaymentMethodScope>(_ scopeType: T.Type) -> T?

  /// Gets a payment method scope using enum-based type specification.
  /// This method provides discoverable access to payment method scopes via enum cases.
  /// - Parameter methodType: The payment method type enum case
  /// - Returns: A configured scope instance for the payment method, or nil if not registered
  ///
  /// Example usage:
  /// ```swift
  /// let cardFormScope: PrimerCardFormScope = checkoutScope.getPaymentMethodScope(for: .paymentCard)
  /// ```
  func getPaymentMethodScope<T: PrimerPaymentMethodScope>(for methodType: PrimerPaymentMethodType)
    -> T?

  /// Gets a payment method scope for the specified payment method string identifier.
  /// This method provides dynamic access for runtime-determined payment methods.
  /// - Parameter paymentMethodType: The payment method type identifier (e.g., "PAYMENT_CARD", "PAYPAL")
  /// - Returns: A configured scope instance for the payment method, or nil if not registered
  ///
  /// Example usage:
  /// ```swift
  /// let cardFormScope: PrimerCardFormScope = checkoutScope.getPaymentMethodScope(for: "PAYMENT_CARD")
  /// ```
  func getPaymentMethodScope<T: PrimerPaymentMethodScope>(for paymentMethodType: String) -> T?

  // MARK: - Per-protocol scope access (existential metatypes)

  /// Gets a payment method scope as its protocol existential, resolved from the metatype.
  func getPaymentMethodScope(_ scopeType: (any PrimerCardFormScope).Type) -> (any PrimerCardFormScope)?
  func getPaymentMethodScope(_ scopeType: (any PrimerKlarnaScope).Type) -> (any PrimerKlarnaScope)?
  func getPaymentMethodScope(_ scopeType: (any PrimerAdyenKlarnaScope).Type) -> (any PrimerAdyenKlarnaScope)?
  func getPaymentMethodScope(_ scopeType: (any PrimerWebRedirectScope).Type) -> (any PrimerWebRedirectScope)?
  func getPaymentMethodScope(_ scopeType: (any PrimerFormRedirectScope).Type) -> (any PrimerFormRedirectScope)?
  func getPaymentMethodScope(_ scopeType: (any PrimerBillingAddressRedirectScope).Type)
    -> (any PrimerBillingAddressRedirectScope)?
  func getPaymentMethodScope(_ scopeType: (any PrimerApplePayScope).Type) -> (any PrimerApplePayScope)?
  func getPaymentMethodScope(_ scopeType: (any PrimerPayPalScope).Type) -> (any PrimerPayPalScope)?
  func getPaymentMethodScope(_ scopeType: (any PrimerQRCodeScope).Type) -> (any PrimerQRCodeScope)?
  func getPaymentMethodScope(_ scopeType: (any PrimerAchScope).Type) -> (any PrimerAchScope)?

  // MARK: - Payment Callbacks

  /// Called before a payment is created. Use the decision handler to provide an idempotency key
  /// or abort payment creation. If not set, payments proceed without an idempotency key.
  var onBeforePaymentCreate: BeforePaymentCreateHandler? { get set }

  /// Express Checkout: supplies the shipping options while the Apple Pay sheet is open. If not set,
  /// the sheet falls back to the options baked into the client session.
  var onShippingAddressChange: ShippingAddressChangeHandler? { get set }

  /// Express Checkout: commits the option the shopper picked. If not set, the shipping amount is
  /// never committed and a warning is logged.
  var onShippingOptionChange: ShippingOptionChangeHandler? { get set }

  // MARK: - Payment Settings

  /// Payment handling mode (auto vs manual).
  /// - `.auto`: Payments are automatically processed after tokenization (default)
  /// - `.manual`: Payments require explicit confirmation from your backend
  var paymentHandling: PrimerPaymentHandling { get }

  // MARK: - Navigation

  /// Dismisses the checkout flow.
  func onDismiss()
}

// MARK: - Default no-op implementations
//
// Each per-protocol overload defaults to nil so SDK test-mock conformers don't have to stub all
// ten. The SDK's `DefaultCheckoutScope` overrides every one with the real cache-backed lookup.

@available(iOS 15.0, *)
extension PrimerCheckoutScope {
  func getPaymentMethodScope(_: (any PrimerCardFormScope).Type) -> (any PrimerCardFormScope)? { nil }
  func getPaymentMethodScope(_: (any PrimerKlarnaScope).Type) -> (any PrimerKlarnaScope)? { nil }
  func getPaymentMethodScope(_: (any PrimerAdyenKlarnaScope).Type) -> (any PrimerAdyenKlarnaScope)? { nil }
  func getPaymentMethodScope(_: (any PrimerWebRedirectScope).Type) -> (any PrimerWebRedirectScope)? { nil }
  func getPaymentMethodScope(_: (any PrimerFormRedirectScope).Type) -> (any PrimerFormRedirectScope)? { nil }
  func getPaymentMethodScope(_: (any PrimerBillingAddressRedirectScope).Type)
    -> (any PrimerBillingAddressRedirectScope)? { nil }
  func getPaymentMethodScope(_: (any PrimerApplePayScope).Type) -> (any PrimerApplePayScope)? { nil }
  func getPaymentMethodScope(_: (any PrimerPayPalScope).Type) -> (any PrimerPayPalScope)? { nil }
  func getPaymentMethodScope(_: (any PrimerQRCodeScope).Type) -> (any PrimerQRCodeScope)? { nil }
  func getPaymentMethodScope(_: (any PrimerAchScope).Type) -> (any PrimerAchScope)? { nil }
}

// MARK: - State Definition

/// Represents the current state of the checkout flow.
///
/// `onCompletion` on ``PrimerCheckout`` and on `.primerCheckoutSession(_:theme:onCompletion:)`
/// delivers `.failure` once per failed attempt, then `.success` or `.dismissed` at most once per
/// checkout. A view that closes before the payment finishes may report neither. The lifecycle
/// (`.initializing`, `.ready`) is ``PrimerCheckoutSession/phase``, not `onCompletion`.
///
/// Example usage:
/// ```swift
/// PrimerCheckout(clientToken: token) { state in
///     switch state {
///     case .success(let result):
///         showResult(paymentId: result.paymentId, status: result.status) // Can be pending or failed.
///     case let .failure(error, checkoutData):
///         log(error, paymentId: checkoutData?.payment?.id) // The SDK error screen stays up for a retry.
///     case .dismissed:
///         closeCheckout()
///     default:
///         break
///     }
/// }
/// ```
/// When switching on this enum, always include a `default` case to handle future additions.
@available(iOS 15.0, *)
public enum PrimerCheckoutState: Equatable {
  /// Initial state while loading configuration and payment methods.
  /// The SDK is fetching the client session and preparing available payment methods.
  case initializing

  /// Ready state with payment methods loaded and checkout available.
  ///
  /// The payload is a snapshot taken when the checkout initializes, and again after `refresh()`.
  /// A client-session update triggered mid-checkout (surcharge, billing address) does not re-emit
  /// `.ready`, so the snapshot can go stale.
  /// - Parameter clientSession: Amount, currency, order, line items, fees and customer for the
  ///   current session.
  case ready(clientSession: PrimerClientSession)

  /// The checkout finished with a payment. Check the result's `status`, because the payment can be pending or failed.
  /// Contains the full payment result with payment ID, status, and other details.
  case success(PaymentResult)

  /// Checkout has been dismissed by user action or programmatically.
  /// This is a terminal state indicating the checkout flow has ended without payment.
  case dismissed

  /// Payment or checkout failed with an error.
  /// Contains the specific error with diagnostics information for debugging.
  ///
  /// `checkoutData` carries the payment id and order id when the payment was created before failing
  /// (e.g. a decline), so it can be looked up on the merchant backend. Its payment status comes from the
  /// last Payments API response the SDK received. `checkoutData` is `nil` when the failure happened
  /// before a payment existed (initialization, tokenization, connectivity).
  case failure(PrimerError, checkoutData: PrimerCheckoutData? = nil)

  public static func == (lhs: PrimerCheckoutState, rhs: PrimerCheckoutState) -> Bool {
    switch (lhs, rhs) {
    case (.initializing, .initializing),
      (.dismissed, .dismissed):
      true
    case let (.ready(lhsSession), .ready(rhsSession)):
      lhsSession.isValueEqual(to: rhsSession)
    case let (.success(lhsResult), .success(rhsResult)):
      lhsResult.paymentId == rhsResult.paymentId
    case let (.failure(lhsError, lhsData), .failure(rhsError, rhsData)):
      lhsError.errorId == rhsError.errorId && lhsData?.payment?.id == rhsData?.payment?.id
    default:
      false
    }
  }
}
