//
//  MultibancoRepository.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@available(iOS 15.0, *)
protocol MultibancoRepository {
  /// `.requiresAction` ends in `.pending` with the voucher in `additionalInfo`, as the shopper pays at an ATM or online later.
  /// `.completed` is a payment the backend finished at creation, without a voucher.
  func pay() async throws -> CreatedPayment<PaymentResult>
}
