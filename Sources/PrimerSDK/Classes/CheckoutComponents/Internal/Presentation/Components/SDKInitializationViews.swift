//
//  SDKInitializationViews.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

// MARK: - SDK Initialization UI Components

@available(iOS 15.0, *)
struct SDKInitializationErrorView: View {
  let error: PrimerError
  let onClose: (() -> Void)?
  let onRetry: () -> Void
  @Environment(\.designTokens) private var tokens

  var body: some View {
    VStack(spacing: 20) {
      Image(systemName: "exclamationmark.triangle")
        .font(PrimerFont.largeIcon(tokens: tokens))
        .foregroundColor(CheckoutColors.orange(tokens: tokens))

      Text(CheckoutComponentsStrings.paymentSystemError)
        .primerTypography(.headline, tokens: tokens)
        .foregroundColor(CheckoutColors.textPrimary(tokens: tokens))

      Text(error.plainDescription ?? CheckoutComponentsStrings.unexpectedError)
        .primerTypography(.subheadline, tokens: tokens)
        .foregroundColor(CheckoutColors.textSecondary(tokens: tokens))
        .multilineTextAlignment(.center)
        .padding(.horizontal, PrimerSpacing.large(tokens: tokens))

      Button(CheckoutComponentsStrings.retryButton, action: onRetry)
      .buttonStyle(.borderedProminent)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding(PrimerSpacing.large(tokens: tokens))
    .overlay(alignment: .topTrailing) {
      if let onClose {
        CheckoutHeaderButton(config: .closeButton(action: onClose))
          .padding(PrimerSpacing.large(tokens: tokens))
      }
    }
  }
}
