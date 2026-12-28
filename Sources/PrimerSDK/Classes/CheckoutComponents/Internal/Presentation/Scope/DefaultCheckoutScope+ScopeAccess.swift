//
//  DefaultCheckoutScope+ScopeAccess.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
extension DefaultCheckoutScope {

  func getPaymentMethodScope<T: PrimerPaymentMethodScope>(
    for paymentMethodType: String
  ) -> T? {
    paymentMethodScopeCache[paymentMethodType] as? T
  }

  /// Prefers the active payment method, because several cached scopes can share one class.
  func getPaymentMethodScope<T: PrimerPaymentMethodScope>(_ scopeType: T.Type) -> T? {
    if let active = currentPaymentMethodScope as? T { return active }
    return paymentMethodScopeCache.values.first { $0 is T } as? T
  }

  func getPaymentMethodScope<T: PrimerPaymentMethodScope>(
    for methodType: PrimerPaymentMethodType
  ) -> T? {
    getPaymentMethodScope(for: methodType.rawValue)
  }

  // MARK: - Per-protocol scope access (existential metatypes)
  //
  // The metatype parameter is unused at runtime — it exists only as a type discriminator
  // for overload resolution at the call site. `findScope<P>()` infers `P` from the return type.

  func getPaymentMethodScope(_: (any PrimerCardFormScope).Type) -> (any PrimerCardFormScope)? {
    findScope()
  }

  func getPaymentMethodScope(_: (any PrimerKlarnaScope).Type) -> (any PrimerKlarnaScope)? {
    findScope()
  }

  func getPaymentMethodScope(_: (any PrimerAdyenKlarnaScope).Type) -> (any PrimerAdyenKlarnaScope)? {
    findScope()
  }

  func getPaymentMethodScope(_: (any PrimerWebRedirectScope).Type) -> (any PrimerWebRedirectScope)? {
    findScope()
  }

  func getPaymentMethodScope(_: (any PrimerFormRedirectScope).Type) -> (any PrimerFormRedirectScope)? {
    findScope()
  }

  func getPaymentMethodScope(_: (any PrimerBillingAddressRedirectScope).Type) -> (any PrimerBillingAddressRedirectScope)? {
    findScope()
  }

  func getPaymentMethodScope(_: (any PrimerApplePayScope).Type) -> (any PrimerApplePayScope)? {
    findScope()
  }

  func getPaymentMethodScope(_: (any PrimerPayPalScope).Type) -> (any PrimerPayPalScope)? {
    findScope()
  }

  func getPaymentMethodScope(_: (any PrimerQRCodeScope).Type) -> (any PrimerQRCodeScope)? {
    findScope()
  }

  func getPaymentMethodScope(_: (any PrimerAchScope).Type) -> (any PrimerAchScope)? {
    findScope()
  }

  static func validated(from checkoutScope: any PrimerCheckoutScope) throws -> (DefaultCheckoutScope, PresentationContext) {
    guard let scope = checkoutScope as? DefaultCheckoutScope else {
      throw PrimerError.invalidArchitecture(
        description: "Expected DefaultCheckoutScope but received \(type(of: checkoutScope))",
        recoverSuggestion: "Use the SDK-provided checkout scope"
      )
    }
    let context: PresentationContext = scope.hasAlternativeToCurrentMethod ? .fromPaymentSelection : .direct
    return (scope, context)
  }
}
