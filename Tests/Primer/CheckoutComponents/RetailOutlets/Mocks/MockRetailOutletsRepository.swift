//
//  MockRetailOutletsRepository.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK

@available(iOS 15.0, *)
@MainActor
final class MockRetailOutletsRepository: RetailOutletsRepository {

    static let outlets = [
        RetailOutlet(id: "ALFAMART", name: "Alfamart", iconUrl: nil, isDisabled: false),
        RetailOutlet(id: "INDOMARET", name: "Indomaret", iconUrl: nil, isDisabled: true)
    ]

    static let voucher = XenditCheckoutVoucherAdditionalInfo(expiresAt: "Jan 1, 2050 at 10:00", couponCode: "ABC123", retailerName: "Alfamart")

    static let voucherResult = PaymentResult(
        paymentId: "pay_1",
        status: .pending,
        token: "pay_1",
        paymentMethodType: "XENDIT_RETAIL_OUTLETS",
        additionalInfo: voucher
    )

    var fetchResult: Result<[RetailOutlet], Error> = .success(outlets)
    var payResults: [Result<PaymentResult, Error>] = [.success(voucherResult)]

    private(set) var fetchCallCount = 0
    private(set) var paidOutletIds: [String] = []

    func fetchOutlets() async throws -> [RetailOutlet] {
        fetchCallCount += 1
        return try fetchResult.get()
    }

    func pay(outletId: String) async throws -> PaymentResult {
        paidOutletIds.append(outletId)
        let result = payResults.count > 1 ? payResults.removeFirst() : payResults[0]
        return try result.get()
    }
}
