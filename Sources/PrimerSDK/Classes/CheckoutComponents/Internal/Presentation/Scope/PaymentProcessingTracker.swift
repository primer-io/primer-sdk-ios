//
//  PaymentProcessingTracker.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

/// The method of the payment that runs from the merchant's go-ahead to its outcome or the shopper leaving it.
@available(iOS 15.0, *)
@MainActor
final class PaymentProcessingTracker {

  /// Synchronous, so the session reads `nil` before its state loop delivers the outcome.
  var onChange: ((String?) -> Void)?

  private(set) var paymentMethodType: String? {
    didSet { if paymentMethodType != oldValue { onChange?(paymentMethodType) } }
  }

  func start(_ paymentMethodType: String) {
    self.paymentMethodType = paymentMethodType
  }

  func end() {
    paymentMethodType = nil
  }
}
