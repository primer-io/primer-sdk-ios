//
//  MockBankSelectorRepository.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@testable import PrimerSDK

@available(iOS 15.0, *)
final class MockBankSelectorRepository: BankSelectorRepository {

    var fetchBanksResult: Result<[BankSelectorBank], Error> = .success(MockBankSelectorRepository.banks)
    var onFetchBanks: (() async -> Void)?

    private(set) var fetchBanksCallCount = 0
    private(set) var lastPaymentMethodType: String?

    static let banks = [
        BankSelectorBank(id: "66", name: "ING Bank Śląski", iconUrl: URL(string: "https://example.com/66.png")),
        BankSelectorBank(id: "81", name: "Idea Cloud", iconUrl: nil),
        BankSelectorBank(id: "73", name: "Bank PEKAO S.A.", iconUrl: nil)
    ]

    func fetchBanks(paymentMethodType: String) async throws -> [BankSelectorBank] {
        fetchBanksCallCount += 1
        lastPaymentMethodType = paymentMethodType
        await onFetchBanks?()
        return try fetchBanksResult.get()
    }
}
