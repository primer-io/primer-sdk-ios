//
//  SurchargeFeeRow.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

/// "Surcharge fee  + €1.50": the title of a fee group in the method list, and the fee line of a saved method.
@available(iOS 15.0, *)
struct SurchargeFeeRow: View {
  private let fee: (ConfigurationService?) -> Int?

  @Environment(\.designTokens) private var tokens
  @Environment(\.diContainer) private var container

  init(fee: Int) {
    self.fee = { _ in fee }
  }

  /// Renders nothing when paying with `method` adds no fee.
  init(method: PrimerHeadlessUniversalCheckout.VaultedPaymentMethod) {
    fee = { $0?.surcharge(for: method) }
  }

  var body: some View {
    let configurationService = try? container?.resolveSync(ConfigurationService.self)
    if let fee = fee(configurationService) {
      HStack {
        Text(CheckoutComponentsStrings.surchargeFee)
          .primerTypography(.bodyMedium, tokens: tokens)
          .foregroundColor(CheckoutColors.textSecondary(tokens: tokens))
        Spacer()
        if let formattedFee = configurationService?.formattedAmount(fee) {
          Text("+ \(formattedFee)")
            .primerTypography(.titleLarge, tokens: tokens)
            .foregroundColor(CheckoutColors.textPrimary(tokens: tokens))
        }
      }
      .accessibilityElement(children: .combine)
    }
  }
}
