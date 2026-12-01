//
//  PaymentMethodStartCheck.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation

/// Finds why a payment method cannot start before any of its UI shows, as the Headless `NativeUIManager` did.
@available(iOS 15.0, *)
enum PaymentMethodStartCheck {

  /// - Parameters:
  ///   - offered: the session's methods, which leave out Apple Pay on a device that cannot pay unless it is the only one.
  ///   - deviceCannotPayWithApplePay: true when Apple Pay must fail rather than open its "Apple Pay Unavailable" screen.
  /// - Returns: nil when the method can start.
  static func error(
    starting type: String,
    offered: [InternalPaymentMethod],
    deviceCannotPayWithApplePay: @autoclosure () -> Bool
  ) -> PrimerError? {
    guard offered.contains(where: { $0.type == type }) else {
      return .unableToPresentPaymentMethod(
        paymentMethodType: type,
        reason: "The session does not offer it. Select a method from PrimerSelectionSession.state.paymentMethods"
      )
    }
    // The payment reads the same settings, so the check cannot disagree with it.
    let options = PrimerSettings.current.paymentMethodOptions
    switch type {
    // Before the options check, so a sole Apple Pay fails as it does beside another method, where the list drops it.
    case PrimerPaymentMethodType.applePay.rawValue where deviceCannotPayWithApplePay():
      return .unableToPresentPaymentMethod(paymentMethodType: type, reason: "The device cannot pay with Apple Pay")
    case PrimerPaymentMethodType.applePay.rawValue where options.applePayOptions == nil:
      return .invalidMerchantIdentifier()
    // The same test as validSchemeForUrlScheme(), without its error log and legacy SDK error event.
    case PrimerPaymentMethodType.payPal.rawValue where options.urlScheme.flatMap({ URL(string: $0) })?.scheme == nil:
      return .invalidValue(key: "urlScheme")
    default:
      return nil
    }
  }
}
