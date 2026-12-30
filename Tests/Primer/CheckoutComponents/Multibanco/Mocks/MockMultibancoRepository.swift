//
//  MockMultibancoRepository.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK

@available(iOS 15.0, *)
@MainActor
final class MockMultibancoRepository: MultibancoRepository {

    static let voucher = MultibancoCheckoutAdditionalInfo(expiresAt: "Jan 1, 2050 at 10:00", entity: "12345", reference: "123 456 789")

    static let voucherResult = PaymentResult(
        paymentId: "pay_1",
        status: .pending,
        token: "token",
        amount: 1000,
        currencyCode: "EUR",
        paymentMethodType: "ADYEN_MULTIBANCO",
        additionalInfo: voucher
    )

    static let completedResult = PaymentResult(
        paymentId: "pay_2",
        status: .success,
        token: "token",
        amount: 1000,
        currencyCode: "EUR",
        paymentMethodType: "ADYEN_MULTIBANCO"
    )

    var payResults: [Result<CreatedPayment<PaymentResult>, Error>] = [.success(.requiresAction(voucherResult))]

    private(set) var payCallCount = 0

    func pay() async throws -> CreatedPayment<PaymentResult> {
        payCallCount += 1
        let result = payResults.count > 1 ? payResults.removeFirst() : payResults[0]
        return try result.get()
    }
}
