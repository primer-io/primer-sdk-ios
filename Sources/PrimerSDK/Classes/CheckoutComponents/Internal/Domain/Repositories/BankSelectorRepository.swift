//
//  BankSelectorRepository.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@available(iOS 15.0, *)
protocol BankSelectorRepository {
    func fetchBanks(paymentMethodType: String) async throws -> [BankSelectorBank]
}
