//
//  PaymentResult.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation

public struct PaymentResult: Sendable, Equatable {
  public let paymentId: String
  public let status: PaymentStatus
  public let token: String?
  public let redirectUrl: String?
  public let errorMessage: String?
  public let amount: Int?
  public let currencyCode: String?
  public let paymentMethodType: String?
  /// The voucher the shopper pays later: `XenditCheckoutVoucherAdditionalInfo` or `MultibancoCheckoutAdditionalInfo`. `nil` when the payment has no voucher.
  public let additionalInfo: PrimerCheckoutVoucherAdditionalInfo?

  public init(
    paymentId: String,
    status: PaymentStatus,
    token: String? = nil,
    redirectUrl: String? = nil,
    errorMessage: String? = nil,
    amount: Int? = nil,
    currencyCode: String? = nil,
    paymentMethodType: String? = nil,
    additionalInfo: PrimerCheckoutVoucherAdditionalInfo? = nil
  ) {
    self.paymentId = paymentId
    self.status = status
    self.token = token
    self.redirectUrl = redirectUrl
    self.errorMessage = errorMessage
    self.amount = amount
    self.currencyCode = currencyCode
    self.paymentMethodType = paymentMethodType
    self.additionalInfo = additionalInfo
  }
}

/// When switching on this enum, always include a `default` case to handle future additions.
public enum PaymentStatus: Sendable {
  case pending
  case success
  case failed

  init(from apiStatus: Response.Body.Payment.Status) {
    switch apiStatus {
    case .success: self = .success
    case .pending: self = .pending
    case .failed: self = .failed
    }
  }

  init(checkoutDataStatus status: String?) {
    switch status {
    case "PENDING": self = .pending
    case "FAILED", "DECLINED": self = .failed
    default: self = .success
    }
  }
}

/// The backend can finish a payment at creation, for example a decline under "Checkout complete".
enum CreatedPayment<Action> {
  case requiresAction(Action)
  case completed(PaymentResult)
}
