//
//  PaymentFailure.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerFoundation

/// A failed payment together with the payment the headless layer created before failing.
struct PaymentFailure: LocalizedError {
  let error: PrimerError
  let checkoutData: PrimerCheckoutData?
  /// The original error when it was not a `PrimerError`, for UI text that should not show the wrapped form.
  var cause: Error?

  var errorDescription: String? { error.errorDescription }
}

extension PaymentFailure: RemoteLogErrorWrapping {
  var wrappedError: Error { error }
}

extension PaymentFailure {
  /// Splits a thrown error into the `PrimerError` and any payment carried alongside it.
  init(unwrapping error: Error) {
    self = error as? PaymentFailure
      ?? PaymentFailure(error: error as? PrimerError ?? .unknown(message: error.localizedDescription), checkoutData: nil)
  }
}

extension PrimerError {
  /// The payment a `.paymentFailed` decline was raised for, when the Payments API returned an id.
  var failedPaymentCheckoutData: PrimerCheckoutData? {
    guard case let .paymentFailed(_, paymentId, orderId, status, _) = self,
          !paymentId.isEmpty, paymentId != "unknown" else { return nil }
    return PrimerCheckoutData(
      payment: PrimerCheckoutDataPayment(id: paymentId, orderId: orderId, paymentFailureReason: .failed, status: status)
    )
  }
}

extension PaymentFailure {
  /// Runs the steps after `created` exists, so their failure reports it. A cancel stays a cancel.
  static func attaching<T>(_ created: PrimerCheckoutData?, _ body: () async throws -> T) async throws -> T {
    do {
      return try await body()
    } catch {
      let failure = PaymentFailure(unwrapping: error)
      if case .cancelled = failure.error { throw error }
      guard !(error is PaymentFailure), created?.payment?.id != nil else { throw error }
      throw PaymentFailure(error: failure.error, checkoutData: created, cause: error is PrimerError ? nil : error)
    }
  }
}
