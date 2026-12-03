//
//  PaymentMethodsSection.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
struct PaymentMethodsSection: View {
  let state: PrimerPaymentMethodSelectionState
  let scope: PrimerPaymentMethodSelectionScope

  @Environment(\.designTokens) private var tokens

  var body: some View {
    VStack(alignment: .leading, spacing: PrimerSpacing.medium(tokens: tokens)) {
      Text(CheckoutComponentsStrings.choosePaymentMethod)
        .primerTypography(.titleLarge, tokens: tokens)
        .foregroundColor(CheckoutColors.textPrimary(tokens: tokens))
        .accessibilityIdentifier(AccessibilityIdentifiers.PaymentSelection.header)
        .accessibilityAddTraits(.isHeader)

      if state.isLaunchingPaymentMethod {
        makeLoadingView()
      } else if state.paymentMethods.isEmpty {
        makeEmptyStateView()
      } else {
        makePaymentMethodsList()
      }

      if let error = state.error {
        Text(error)
          .primerTypography(.caption, tokens: tokens)
          .foregroundColor(CheckoutColors.borderError(tokens: tokens))
      }
    }
  }

  // MARK: - Loading

  private func makeLoadingView() -> some View {
    ProgressView()
      .progressViewStyle(
        CircularProgressViewStyle(tint: CheckoutColors.loader(tokens: tokens))
      )
      .scaleEffect(PrimerScale.large)
      .frame(maxWidth: .infinity, minHeight: PrimerComponentHeight.emptyStateMinHeight)
      .accessibilityLabel(CheckoutComponentsStrings.a11yLoading)
  }

  // MARK: - Empty State

  private func makeEmptyStateView() -> some View {
    VStack(spacing: PrimerSpacing.large(tokens: tokens)) {
      Image(systemName: "creditcard.and.123")
        .font(PrimerFont.largeIcon(tokens: tokens))
        .foregroundColor(CheckoutColors.textSecondary(tokens: tokens))
        .accessibilityHidden(true)
      Text(CheckoutComponentsStrings.noPaymentMethodsAvailable)
        .primerTypography(.body, tokens: tokens)
        .foregroundColor(CheckoutColors.textSecondary(tokens: tokens))
    }
    .frame(maxWidth: .infinity)
    .padding(.top, PrimerComponentHeight.emptyStateTopPadding)
  }

  // MARK: - Payment Methods List

  private func makePaymentMethodsList() -> some View {
    LazyVStack(spacing: PrimerSpacing.small(tokens: tokens)) {
      ForEach(SurchargeGroup.groups(of: state.paymentMethods), id: \.title) { group in
        SurchargeGroupCard(group: group) { method in
          PaymentMethodButton(
            method: method,
            onSelect: { scope.onPaymentMethodSelected(paymentMethod: method) }
          )
        }
      }
    }
  }
}
