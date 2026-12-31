//
//  SuccessScreen.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
struct SuccessScreen: View {
  let result: PaymentResult
  let onDismiss: (() -> Void)?

  @Environment(\.designTokens) private var tokens
  @State private var iconScale: CGFloat = 0.3

  init(result: PaymentResult, onDismiss: (() -> Void)? = nil) {
    self.result = result
    self.onDismiss = onDismiss
  }

  var body: some View {
    ZStack {
      CheckoutColors.background(tokens: tokens)
        .ignoresSafeArea()

      VStack(spacing: PrimerSpacing.small(tokens: tokens)) {
        Image(systemName: "checkmark.circle.fill")
          .font(PrimerFont.extraLargeIcon(tokens: tokens))
          .foregroundColor(CheckoutColors.iconPositive(tokens: tokens))
          .scaleEffect(iconScale)
          .accessibilityIdentifier(AccessibilityIdentifiers.Success.icon)
          .accessibilityHidden(true)

        VStack(spacing: PrimerSpacing.xsmall(tokens: tokens)) {
          // Primary success message
          Text(CheckoutComponentsStrings.paymentSuccessful)
            .primerTypography(.bodyLarge, tokens: tokens)
            .foregroundColor(CheckoutColors.textPrimary(tokens: tokens))
            .multilineTextAlignment(.center)
            .accessibilityIdentifier(AccessibilityIdentifiers.Success.title)
            .accessibilityAddTraits(.isHeader)

          // Secondary message: the debit authorization for ACH, the redirect for the rest
          Text(CheckoutComponentsStrings.successSubtitle(for: result.paymentMethodType))
            .primerTypography(.bodyMedium, tokens: tokens)
            .foregroundColor(CheckoutColors.textSecondary(tokens: tokens))
            .multilineTextAlignment(.center)
            .accessibilityIdentifier(AccessibilityIdentifiers.Success.description)
        }
      }
      .padding(.horizontal, PrimerSpacing.xxlarge(tokens: tokens))
      // Without a container element the identifier propagates to every child and hides theirs.
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier(AccessibilityIdentifiers.Success.container)
    }
    .task {
      withAnimation(AnimationConstants.successSpringAnimation) {
        iconScale = 1.0
      }
      try? await Task.sleep(nanoseconds: UInt64(AnimationConstants.autoDismissDelay * 1_000_000_000))
      onDismiss?()
    }
  }
}
