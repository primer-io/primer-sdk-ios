//
//  BankSelectorScreen.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
struct BankSelectorScreen: View {

    let scope: any PrimerBankSelectorScope

    @Environment(\.designTokens) private var tokens
    @State private var bankState = PrimerBankSelectorState()
    @FocusState private var isSearchFocused: Bool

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
        .accessibilityIdentifier(AccessibilityIdentifiers.BankSelector.container)
        .task {
            for await state in scope.state {
                bankState = state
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
                        identifier: AccessibilityIdentifiers.BankSelector.backButton,
                        label: CheckoutComponentsStrings.a11yBack,
                        traits: [.isButton]
                    ))
                }

                Spacer()

                if scope.dismissalMechanism.contains(.closeButton) {
                    CheckoutHeaderButton(
                        config: .closeButton(
                            identifier: AccessibilityIdentifiers.BankSelector.cancelButton,
                            action: scope.cancel
                        )
                    )
                }
            }

            Text(CheckoutComponentsStrings.bankSelectorTitle)
                .primerTypography(.titleXLarge, tokens: tokens)
                .foregroundColor(CheckoutColors.textPrimary(tokens: tokens))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(AccessibilityIdentifiers.BankSelector.title)
        }
        .padding(.horizontal, PrimerSpacing.large(tokens: tokens))
    }

    // MARK: - Content

    @ViewBuilder
    private func makeContentSection() -> some View {
        switch bankState.status {
        case .bankSelection:
            makeSearchBar()
            if bankState.filteredBanks.isEmpty {
                makeEmptyState()
            } else {
                makeBankList()
            }
        case .loading, .submitting, .redirecting:
            makeProgressContent()
        default:
            EmptyView()
        }
    }

    private func makeSearchBar() -> some View {
        HStack {
            Image(systemName: "magnifyingglass")
                .foregroundColor(CheckoutColors.iconPrimary(tokens: tokens))
                // Lets a tap on the icon reach the tap target behind it.
                .allowsHitTesting(false)

            TextField(
                CheckoutComponentsStrings.bankSelectorSearchPlaceholder,
                text: Binding(
                    get: { bankState.searchQuery },
                    set: { scope.onSearch(query: $0) }
                ),
                prompt: Text(CheckoutComponentsStrings.bankSelectorSearchPlaceholder)
                    .font(PrimerFont.bodyLarge(tokens: tokens))
                    .foregroundColor(CheckoutColors.textPlaceholder(tokens: tokens))
            )
            .textFieldStyle(PlainTextFieldStyle())
            // Autocorrect rewrites bank names, and its suggestion bubble blocks taps on the first row.
            .autocorrectionDisabled()
            .primerFieldTypography(.bodyLarge, tokens: tokens)
            .foregroundColor(CheckoutColors.textPrimary(tokens: tokens))
            .tint(CheckoutColors.borderFocus(tokens: tokens))
            .focused($isSearchFocused)
            .accessibilityIdentifier(AccessibilityIdentifiers.BankSelector.searchField)

            if !bankState.searchQuery.isEmpty {
                Button {
                    scope.onSearch(query: "")
                } label: {
                    Image(systemName: "xmark")
                        .foregroundColor(CheckoutColors.iconPrimary(tokens: tokens))
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
        .padding(.horizontal, PrimerSpacing.medium(tokens: tokens))
        // A minimum, as the field's font can outgrow the box at the largest text sizes.
        .frame(minHeight: PrimerComponentHeight.inputField(tokens: tokens))
        .focusesFieldOnTap { isSearchFocused = true }
        .background(CheckoutColors.inputBackground(tokens: tokens))
        .cornerRadius(PrimerRadius.small(tokens: tokens))
        .overlay(
            RoundedRectangle(cornerRadius: PrimerRadius.small(tokens: tokens))
                .strokeBorder(
                    isSearchFocused ? CheckoutColors.borderFocus(tokens: tokens) : CheckoutColors.borderDefault(tokens: tokens),
                    lineWidth: isSearchFocused ? PrimerBorderWidth.focused(tokens: tokens) : PrimerBorderWidth.standard(tokens: tokens)
                )
        )
        .padding(.horizontal, PrimerSpacing.large(tokens: tokens))
    }

    private func makeBankList() -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(bankState.filteredBanks, id: \.id, content: makeBankItem)
            }
            .padding(.horizontal, PrimerSpacing.large(tokens: tokens))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(CheckoutComponentsStrings.a11yBankSelectorList)
            .accessibilityIdentifier(AccessibilityIdentifiers.BankSelector.bankList)
        }
    }

    private func makeBankItem(_ bank: BankSelectorBank) -> some View {
        Button {
            scope.selectBank(bank)
        } label: {
            HStack(spacing: PrimerSpacing.small(tokens: tokens)) {
                AsyncImage(url: bank.iconUrl) { image in
                    image
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } placeholder: {
                    Color.clear
                }
                .frame(width: PrimerIconSize.paymentMethodWidth, height: PrimerComponentHeight.paymentMethodLogo)

                Text(bank.name)
                    .primerTypography(.bodyLarge, tokens: tokens)
                    .foregroundColor(CheckoutColors.textPrimary(tokens: tokens))

                Spacer()
            }
            .frame(maxWidth: .infinity, minHeight: PrimerComponentHeight.interactive, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibility(config: AccessibilityConfiguration(
            identifier: AccessibilityIdentifiers.BankSelector.bankButton(bank.id),
            label: CheckoutComponentsStrings.a11yBankSelectorBankButton(bank.name),
            traits: [.isButton]
        ))
    }

    private func makeEmptyState() -> some View {
        Text(CheckoutComponentsStrings.bankSelectorNoResults)
            .primerTypography(.body, tokens: tokens)
            .foregroundColor(CheckoutColors.textSecondary(tokens: tokens))
            .frame(maxWidth: .infinity, minHeight: PrimerComponentHeight.emptyStateMinHeight)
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
