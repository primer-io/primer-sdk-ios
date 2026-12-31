//
//  PrimerBankSelectorScope.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

/// Fetches the banks of a bank-list method and pays with the one the shopper picks.
@available(iOS 15.0, *)
@MainActor
protocol PrimerBankSelectorScope: PrimerPaymentMethodScope where State == PrimerBankSelectorState {
  func onSearch(query: String)
  func selectBank(_ bank: BankSelectorBank)
}
