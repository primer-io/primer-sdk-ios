//
//  RetailOutletsVoucherScreen.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI
import UIKit

/// Shown on the success route instead of the success screen: the payment is still unpaid, so the
/// screen stays until the shopper taps Done or the sheet closes.
@available(iOS 15.0, *)
struct RetailOutletsVoucherScreen: View {
  let voucher: XenditCheckoutVoucherAdditionalInfo
  let onDone: () -> Void

  @Environment(\.designTokens) private var tokens
  @Environment(\.bridgeController) private var bridgeController
  @State private var isCopied = false
  @State private var isDone = false

  var body: some View {
    VStack(spacing: PrimerSpacing.large(tokens: tokens)) {
      Text(CheckoutComponentsStrings.retailOutletsVoucherTitle(voucher.retailerName))
        .primerTypography(.titleXLarge, tokens: tokens)
        .foregroundColor(CheckoutColors.textPrimary(tokens: tokens))
        .multilineTextAlignment(.center)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier(AccessibilityIdentifiers.RetailOutlets.voucherTitle)

      VStack(spacing: PrimerSpacing.xsmall(tokens: tokens)) {
        Text(CheckoutComponentsStrings.retailOutletsVoucherCodeLabel)
          .primerTypography(.bodyMedium, tokens: tokens)
          .foregroundColor(CheckoutColors.textSecondary(tokens: tokens))
        Text(voucher.couponCode)
          .primerTypography(.titleXLarge, tokens: tokens)
          .foregroundColor(CheckoutColors.textPrimary(tokens: tokens))
          .textSelection(.enabled)
          .accessibilityIdentifier(AccessibilityIdentifiers.RetailOutlets.voucherCode)
      }

      PrimerCheckoutButton(
        isCopied ? CheckoutComponentsStrings.retailOutletsVoucherCopied : CheckoutComponentsStrings.retailOutletsVoucherCopy,
        style: .outlined,
        accessibilityConfiguration: AccessibilityConfiguration(
          identifier: AccessibilityIdentifiers.RetailOutlets.copyButton,
          label: CheckoutComponentsStrings.retailOutletsVoucherCopy,
          traits: [.isButton]
        ),
        action: copyCode
      )

      VStack(spacing: PrimerSpacing.xsmall(tokens: tokens)) {
        Text(CheckoutComponentsStrings.retailOutletsVoucherExpires(voucher.expiresAt))
          .primerTypography(.bodyLarge, tokens: tokens)
          .foregroundColor(CheckoutColors.textPrimary(tokens: tokens))
          .accessibilityIdentifier(AccessibilityIdentifiers.RetailOutlets.voucherExpiry)
        Text(CheckoutComponentsStrings.retailOutletsVoucherInstructions)
          .primerTypography(.bodyMedium, tokens: tokens)
          .foregroundColor(CheckoutColors.textSecondary(tokens: tokens))
      }
      .multilineTextAlignment(.center)

      PrimerCheckoutButton(
        CheckoutComponentsStrings.doneButton,
        accessibilityConfiguration: AccessibilityConfiguration(
          identifier: AccessibilityIdentifiers.RetailOutlets.doneButton,
          label: CheckoutComponentsStrings.doneButton,
          traits: [.isButton]
        ),
        action: finish
      )
    }
    .padding(PrimerSpacing.large(tokens: tokens))
    .frame(maxWidth: .infinity)
    .background(CheckoutColors.background(tokens: tokens))
    // Without a container element the identifier propagates to every child and hides theirs.
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier(AccessibilityIdentifiers.RetailOutlets.voucherContainer)
    .onAppear {
      bridgeController?.invalidateContentSize()
    }
    // A swipe on the merchant's sheet skips Done, and the success screen still reports then.
    .onDisappear(perform: finish)
  }

  private func finish() {
    guard !isDone else { return }
    isDone = true
    onDone()
  }

  private func copyCode() {
    UIPasteboard.general.string = voucher.couponCode
    isCopied = true
    UIAccessibility.post(notification: .announcement, argument: CheckoutComponentsStrings.retailOutletsVoucherCopied)
  }
}
