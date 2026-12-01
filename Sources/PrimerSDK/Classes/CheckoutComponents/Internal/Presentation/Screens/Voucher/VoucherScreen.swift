//
//  VoucherScreen.swift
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
struct VoucherScreen: View {
  let content: VoucherContent
  let onDone: () -> Void

  @Environment(\.designTokens) private var tokens
  @Environment(\.bridgeController) private var bridgeController
  @State private var isCopied = false
  @State private var isDone = false

  var body: some View {
    VStack(spacing: PrimerSpacing.large(tokens: tokens)) {
      Text(content.title)
        .primerTypography(.titleXLarge, tokens: tokens)
        .foregroundColor(CheckoutColors.textPrimary(tokens: tokens))
        .multilineTextAlignment(.center)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier(content.identifiers.title)

      ForEach(content.fields, id: \.identifier, content: makeField)

      PrimerCheckoutButton(
        isCopied ? content.copiedTitle : content.copyTitle,
        style: .outlined,
        accessibilityConfiguration: AccessibilityConfiguration(
          identifier: content.identifiers.copyButton,
          label: content.copyTitle,
          traits: [.isButton]
        ),
        action: copy
      )

      VStack(spacing: PrimerSpacing.xsmall(tokens: tokens)) {
        if let expiry = content.expiry {
          Text(expiry)
            .primerTypography(.bodyLarge, tokens: tokens)
            .foregroundColor(CheckoutColors.textPrimary(tokens: tokens))
            .accessibilityIdentifier(content.identifiers.expiry)
        }
        Text(content.instructions)
          .primerTypography(.bodyMedium, tokens: tokens)
          .foregroundColor(CheckoutColors.textSecondary(tokens: tokens))
      }
      .multilineTextAlignment(.center)

      PrimerCheckoutButton(
        CheckoutComponentsStrings.doneButton,
        accessibilityConfiguration: AccessibilityConfiguration(
          identifier: content.identifiers.doneButton,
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
    .accessibilityIdentifier(content.identifiers.container)
    .onAppear {
      bridgeController?.invalidateContentSize()
    }
    // A swipe on the merchant's sheet skips Done, and the success screen still reports then.
    .onDisappear(perform: finish)
  }

  private func makeField(_ field: VoucherContent.Field) -> some View {
    VStack(spacing: PrimerSpacing.xsmall(tokens: tokens)) {
      Text(field.label)
        .primerTypography(.bodyMedium, tokens: tokens)
        .foregroundColor(CheckoutColors.textSecondary(tokens: tokens))
      Text(field.value)
        .primerTypography(.titleXLarge, tokens: tokens)
        .foregroundColor(CheckoutColors.textPrimary(tokens: tokens))
        .textSelection(.enabled)
        .accessibilityIdentifier(field.identifier)
    }
  }

  private func finish() {
    guard !isDone else { return }
    isDone = true
    onDone()
  }

  private func copy() {
    UIPasteboard.general.string = content.copyText
    isCopied = true
    UIAccessibility.post(notification: .announcement, argument: content.copiedTitle)
  }
}
