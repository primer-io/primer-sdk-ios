//
//  MultibancoScreen.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

/// The Drop-in confirm step: what happens next, then the button that creates the voucher.
@available(iOS 15.0, *)
struct MultibancoScreen: View {

    let scope: DefaultMultibancoScope

    @Environment(\.designTokens) private var tokens
    @State private var multibancoState = PrimerMultibancoState()

    private var isSubmitting: Bool { multibancoState.status == .submitting }

    var body: some View {
        VStack(alignment: .leading, spacing: PrimerSpacing.large(tokens: tokens)) {
            makeHeaderSection()
            makeStepsSection()
            makeSubmitButton()
        }
        .padding(PrimerSpacing.large(tokens: tokens))
        .frame(maxWidth: .infinity)
        .navigationBarHidden(true)
        .background(CheckoutColors.background(tokens: tokens))
        // Without a container element the identifier propagates to every child and hides theirs.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityIdentifiers.Multibanco.container)
        .task {
            for await state in scope.state {
                multibancoState = state
            }
        }
    }

    private func makeHeaderSection() -> some View {
        VStack(alignment: .leading, spacing: PrimerSpacing.large(tokens: tokens)) {
            HStack {
                if scope.presentationContext.shouldShowBackButton {
                    Button(action: scope.onBack) {
                        HStack(spacing: PrimerSpacing.xsmall(tokens: tokens)) {
                            Image(systemName: RTLIcon.backChevron)
                                .font(PrimerFont.titleLarge(tokens: tokens))
                                .foregroundColor(CheckoutColors.iconPrimary(tokens: tokens))
                            Text(CheckoutComponentsStrings.backButton)
                                .primerTypography(.titleLarge, tokens: tokens)
                        }
                        .foregroundColor(CheckoutColors.textPrimary(tokens: tokens))
                    }
                    .buttonStyle(PlainButtonStyle())
                    .accessibility(config: AccessibilityConfiguration(
                        identifier: AccessibilityIdentifiers.Multibanco.backButton,
                        label: CheckoutComponentsStrings.a11yBack,
                        traits: [.isButton]
                    ))
                }

                Spacer()

                if scope.dismissalMechanism.contains(.closeButton) {
                    CheckoutHeaderButton(
                        config: .closeButton(
                            identifier: AccessibilityIdentifiers.Multibanco.cancelButton,
                            action: scope.cancel
                        )
                    )
                }
            }

            Text(CheckoutComponentsStrings.multibancoTitle)
                .primerTypography(.titleXLarge, tokens: tokens)
                .foregroundColor(CheckoutColors.textPrimary(tokens: tokens))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(AccessibilityIdentifiers.Multibanco.title)
        }
    }

    private func makeStepsSection() -> some View {
        VStack(alignment: .leading, spacing: PrimerSpacing.medium(tokens: tokens)) {
            ForEach(
                [CheckoutComponentsStrings.multibancoStep1, CheckoutComponentsStrings.multibancoStep2, CheckoutComponentsStrings.multibancoStep3],
                id: \.self
            ) { step in
                Text(step)
                    .primerTypography(.bodyMedium, tokens: tokens)
                    .foregroundColor(CheckoutColors.textSecondary(tokens: tokens))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func makeSubmitButton() -> some View {
        PrimerCheckoutButton(
            CheckoutComponentsStrings.multibancoConfirmButton,
            isLoading: isSubmitting,
            accessibilityConfiguration: .submitButton(
                identifier: AccessibilityIdentifiers.Multibanco.submitButton,
                title: CheckoutComponentsStrings.multibancoConfirmButton,
                isEnabled: true,
                isLoading: isSubmitting
            ),
            action: scope.submit
        )
    }
}
