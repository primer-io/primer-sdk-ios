//
//  CheckoutHandlers.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

/// The merchant handlers that `PrimerCheckout` and `PrimerCheckoutPresenter` hand to the checkout scope.
@available(iOS 15.0, *)
struct CheckoutHandlers {
  let onBeforePaymentCreate: BeforePaymentCreateHandler?
  let onShippingAddressChange: ShippingAddressChangeHandler?
  let onShippingOptionChange: ShippingOptionChangeHandler?

  @MainActor
  func apply(to scope: DefaultCheckoutScope) {
    scope.onBeforePaymentCreate = onBeforePaymentCreate
    scope.onShippingAddressChange = onShippingAddressChange
    scope.onShippingOptionChange = onShippingOptionChange
  }
}
