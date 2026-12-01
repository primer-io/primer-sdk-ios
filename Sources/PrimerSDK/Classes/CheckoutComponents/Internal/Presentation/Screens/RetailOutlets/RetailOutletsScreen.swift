//
//  RetailOutletsScreen.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
struct RetailOutletsScreen: View {

    let scope: any PrimerRetailOutletsScope

    @Environment(\.designTokens) private var tokens
    @Environment(\.bridgeController) private var bridgeController
    @State private var outletsState = PrimerRetailOutletsState()

    var body: some View {
        VStack(spacing: PrimerSpacing.large(tokens: tokens)) {
            makeHeaderSection()
            makeContentSection()
        }
        .padding(.vertical, PrimerSpacing.large(tokens: tokens))
        .frame(maxWidth: .infinity)
        .navigationBarHidden(true)
        .background(CheckoutColors.background(tokens: tokens))
        // Without a container element the identifier propagates to every child and hides theirs.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityIdentifiers.RetailOutlets.container)
        .task {
            for await state in scope.state {
                outletsState = state
                // The UIKit sheet sized itself to the spinner, so it grows once the list arrives.
                if state.status == .outletSelection { bridgeController?.invalidateContentSize() }
            }
        }
    }

    // MARK: - Header

    private func makeHeaderSection() -> some View {
        VStack(spacing: PrimerSpacing.large(tokens: tokens)) {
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
                        identifier: AccessibilityIdentifiers.RetailOutlets.backButton,
                        label: CheckoutComponentsStrings.a11yBack,
                        traits: [.isButton]
                    ))
                }

                Spacer()

                if scope.dismissalMechanism.contains(.closeButton) {
                    CheckoutHeaderButton(
                        config: .closeButton(
                            identifier: AccessibilityIdentifiers.RetailOutlets.cancelButton,
                            action: scope.cancel
                        )
                    )
                }
            }

            VStack(alignment: .leading, spacing: PrimerSpacing.xsmall(tokens: tokens)) {
                Text(CheckoutComponentsStrings.retailLabel)
                    .primerTypography(.titleXLarge, tokens: tokens)
                    .foregroundColor(CheckoutColors.textPrimary(tokens: tokens))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier(AccessibilityIdentifiers.RetailOutlets.title)

                Text(CheckoutComponentsStrings.retailOutletPlaceholder)
                    .primerTypography(.bodyMedium, tokens: tokens)
                    .foregroundColor(CheckoutColors.textSecondary(tokens: tokens))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, PrimerSpacing.large(tokens: tokens))
    }

    // MARK: - Content

    @ViewBuilder
    private func makeContentSection() -> some View {
        switch outletsState.status {
        case .outletSelection:
            makeOutletList()
        case .loading, .submitting:
            makeProgressContent()
        default:
            EmptyView()
        }
    }

    private func makeOutletList() -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(outletsState.outlets, id: \.id, content: makeOutletItem)
            }
            .padding(.horizontal, PrimerSpacing.large(tokens: tokens))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(CheckoutComponentsStrings.retailLabel)
            .accessibilityIdentifier(AccessibilityIdentifiers.RetailOutlets.optionList)
        }
    }

    private func makeOutletItem(_ outlet: RetailOutlet) -> some View {
        Button {
            scope.selectOutlet(outlet)
        } label: {
            HStack(spacing: PrimerSpacing.small(tokens: tokens)) {
                AsyncImage(url: outlet.iconUrl) { image in
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } placeholder: {
                    Color.clear
                }
                .frame(width: PrimerIconSize.paymentMethodWidth, height: PrimerComponentHeight.paymentMethodLogo)

                Text(outlet.name)
                    .primerTypography(.bodyLarge, tokens: tokens)
                    .foregroundColor(
                        outlet.isDisabled ? CheckoutColors.textSecondary(tokens: tokens) : CheckoutColors.textPrimary(tokens: tokens)
                    )

                Spacer()
            }
            .frame(maxWidth: .infinity, minHeight: PrimerComponentHeight.interactive, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibility(config: AccessibilityConfiguration(
            identifier: AccessibilityIdentifiers.RetailOutlets.optionButton(outlet.id),
            label: outlet.name,
            traits: [.isButton]
        ))
        // After the accessibility element, so VoiceOver also reads the outlet as dimmed.
        .disabled(outlet.isDisabled)
    }

    private func makeProgressContent() -> some View {
        ProgressView()
            .progressViewStyle(CircularProgressViewStyle(tint: CheckoutColors.loader(tokens: tokens)))
            .scaleEffect(PrimerScale.small)
            .frame(maxWidth: .infinity, minHeight: PrimerComponentHeight.emptyStateMinHeight)
            .accessibility(config: AccessibilityConfiguration(
                identifier: AccessibilityIdentifiers.Common.loadingIndicator,
                label: CheckoutComponentsStrings.a11yLoading
            ))
    }
}
