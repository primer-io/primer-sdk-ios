//
//  PrimerRetailOutletsScope.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

/// Fetches the retail outlets and pays with the one the shopper picks; the voucher shows on the success screen.
@available(iOS 15.0, *)
@MainActor
protocol PrimerRetailOutletsScope: PrimerPaymentMethodScope where State == PrimerRetailOutletsState {
  func selectOutlet(_ outlet: RetailOutlet)
}
