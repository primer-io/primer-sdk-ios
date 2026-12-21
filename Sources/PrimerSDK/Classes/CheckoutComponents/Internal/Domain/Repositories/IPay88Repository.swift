//
//  IPay88Repository.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerFoundation

/// The payment exists before the shopper sees the iPay88 page.
struct IPay88Payment: Equatable {
    let request: IPay88PaymentRequest
    let statusUrl: URL
    var checkoutData: PrimerCheckoutData?
}

@available(iOS 15.0, *)
protocol IPay88Repository: PollingCancelling {
    func createPayment() async throws -> CreatedPayment<IPay88Payment>
    /// Returns the resume token once the shopper finished on the iPay88 page and the payment completed.
    func showPaymentPage(for payment: IPay88Payment) async throws -> String
    func resumePayment(resumeToken: String) async throws -> PaymentResult
}
