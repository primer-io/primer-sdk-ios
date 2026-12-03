//
//  NolPayScreen.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
struct NolPayScreen: View {

    let scope: DefaultNolPayScope

    @Environment(\.designTokens) private var tokens
    // Nil until the scope's state arrives, so the first frame never shows a step the scope is not on.
    @State private var nolState: PrimerNolPayState?

    var body: some View {
        VStack(spacing: 0) {
            CheckoutHeaderView(
                showBackButton: scope.presentationContext.shouldShowBackButton,
                onBack: scope.onBack,
                rightButton: scope.dismissalMechanism.contains(.closeButton) ? .closeButton(action: scope.cancel) : nil
            )

            ScrollView {
                VStack(alignment: .leading, spacing: PrimerSpacing.large(tokens: tokens)) {
                    if let nolState {
                        makeContent(nolState)
                    } else {
                        makeProgress()
                    }
                }
                .padding(PrimerSpacing.large(tokens: tokens))
            }
        }
        .background(CheckoutColors.screenBackground(tokens: tokens))
        // Without a container element the identifier propagates to every child and hides theirs.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityIdentifiers.NolPay.container)
        .onAppear(perform: scope.start)
        .task {
            for await state in scope.state {
                nolState = state
            }
        }
    }

    @ViewBuilder
    private func makeContent(_ state: PrimerNolPayState) -> some View {
        switch state.step {
        case .nfcUnavailable:
            makeMessage(CheckoutComponentsStrings.nolPayNfcUnavailable)
        case .phoneNumber:
            makeTitle(CheckoutComponentsStrings.nolPayPhoneTitle)
            NolPayInputField(
                label: CheckoutComponentsStrings.phoneNumberLabel,
                text: state.phoneNumber,
                errorMessage: state.errorMessage,
                identifier: AccessibilityIdentifiers.NolPay.phoneField,
                keyboardType: .phonePad,
                contentType: .telephoneNumber,
                onChange: scope.updatePhoneNumber,
                onSubmit: scope.submit
            )
            makeSubmitButton(isEnabled: !state.phoneNumber.isEmpty, isLoading: state.isLoading)
        case .cards:
            makeCards(state)
        case .otp:
            makeTitle(CheckoutComponentsStrings.nolPayOtpTitle(state.phoneNumber))
            NolPayInputField(
                label: CheckoutComponentsStrings.otpLabel,
                text: state.otpCode,
                errorMessage: state.errorMessage,
                identifier: AccessibilityIdentifiers.NolPay.otpField,
                keyboardType: .numberPad,
                contentType: .oneTimeCode,
                onChange: scope.updateOtpCode,
                onSubmit: scope.submit
            )
            makeSubmitButton(isEnabled: !state.otpCode.isEmpty, isLoading: state.isLoading)
        default:
            makeProgress()
        }
    }

    @ViewBuilder
    private func makeCards(_ state: PrimerNolPayState) -> some View {
        makeTitle(CheckoutComponentsStrings.nolPayCardsTitle)
        if let errorMessage = state.errorMessage {
            Text(errorMessage)
                .primerTypography(.body, tokens: tokens)
                .foregroundColor(CheckoutColors.textNegative(tokens: tokens))
                .accessibilityIdentifier(AccessibilityIdentifiers.NolPay.errorMessage)
        }
        if state.cards.isEmpty {
            makeMessage(CheckoutComponentsStrings.nolPayNoCards)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(state.cards.enumerated()), id: \.offset) { index, card in
                    makeCardRow(card, index: index)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AccessibilityIdentifiers.NolPay.cardList)
        }
        PrimerCheckoutButton(
            CheckoutComponentsStrings.nolPayLinkCard,
            style: .outlined,
            accessibilityConfiguration: AccessibilityConfiguration(
                identifier: AccessibilityIdentifiers.NolPay.linkCardButton,
                label: CheckoutComponentsStrings.nolPayLinkCard,
                traits: [.isButton]
            ),
            action: scope.linkNewCard
        )
    }

    private func makeCardRow(_ card: String, index: Int) -> some View {
        let lastDigits = String(card.suffix(4))
        return Button {
            scope.selectCard(card)
        } label: {
            HStack {
                Text("nol •••• \(lastDigits)")
                    .primerTypography(.bodyLarge, tokens: tokens)
                    .foregroundColor(CheckoutColors.textPrimary(tokens: tokens))
                Spacer()
                Image(systemName: RTLIcon.forwardChevron)
                    .foregroundColor(CheckoutColors.iconPrimary(tokens: tokens))
            }
            .frame(maxWidth: .infinity, minHeight: PrimerComponentHeight.interactive, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .accessibility(config: AccessibilityConfiguration(
            identifier: AccessibilityIdentifiers.NolPay.cardButton(index),
            label: CheckoutComponentsStrings.a11yNolPayCardRow(lastDigits),
            traits: [.isButton]
        ))
    }

    private func makeTitle(_ title: String) -> some View {
        Text(title)
            .primerTypography(.titleLarge, tokens: tokens)
            .foregroundColor(CheckoutColors.textPrimary(tokens: tokens))
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier(AccessibilityIdentifiers.NolPay.title)
    }

    private func makeMessage(_ message: String) -> some View {
        Text(message)
            .primerTypography(.body, tokens: tokens)
            .foregroundColor(CheckoutColors.textSecondary(tokens: tokens))
            .frame(maxWidth: .infinity, minHeight: PrimerComponentHeight.emptyStateMinHeight)
            .multilineTextAlignment(.center)
            .accessibilityIdentifier(AccessibilityIdentifiers.NolPay.message)
    }

    private func makeSubmitButton(isEnabled: Bool, isLoading: Bool) -> some View {
        PrimerCheckoutButton(
            CheckoutComponentsStrings.nolPayContinueButton,
            isEnabled: isEnabled,
            isLoading: isLoading,
            accessibilityConfiguration: .submitButton(
                identifier: AccessibilityIdentifiers.NolPay.submitButton,
                title: CheckoutComponentsStrings.nolPayContinueButton,
                isEnabled: isEnabled,
                isLoading: isLoading
            ),
            action: scope.submit
        )
    }

    private func makeProgress() -> some View {
        ProgressView()
            .progressViewStyle(CircularProgressViewStyle(tint: CheckoutColors.loader(tokens: tokens)))
            .frame(maxWidth: .infinity, minHeight: PrimerComponentHeight.emptyStateMinHeight)
            .accessibility(config: AccessibilityConfiguration(
                identifier: AccessibilityIdentifiers.Common.loadingIndicator,
                label: CheckoutComponentsStrings.a11yLoading
            ))
    }
}

@available(iOS 15.0, *)
private struct NolPayInputField: View {

    let label: String
    let text: String
    let errorMessage: String?
    let identifier: String
    let keyboardType: UIKeyboardType
    let contentType: UITextContentType
    let onChange: (String) -> Void
    let onSubmit: () -> Void

    @Environment(\.designTokens) private var tokens
    @FocusState private var hasKeyboardFocus: Bool
    @State private var isFocused = false

    var body: some View {
        PrimerInputFieldContainer(
            label: label,
            text: Binding(get: { text }, set: onChange),
            isValid: .constant(errorMessage == nil),
            errorMessage: .constant(errorMessage),
            isFocused: $isFocused,
            textFieldBuilder: makeTextField
        )
        .accessibility(
            config: AccessibilityConfiguration(identifier: identifier, label: label, value: errorMessage, traits: []),
            combinesChildren: false
        )
    }

    private func makeTextField() -> some View {
        TextField("", text: Binding(get: { text }, set: onChange))
            .primerFieldTypography(.bodyLarge, tokens: tokens)
            .foregroundColor(CheckoutColors.inputText(tokens: tokens, isEnabled: true))
            .tint(CheckoutColors.borderFocus(tokens: tokens))
            .keyboardType(keyboardType)
            .textContentType(contentType)
            .focused($hasKeyboardFocus)
            .onSubmit(onSubmit)
            .onChange(of: hasKeyboardFocus) { isFocused = $0 }
            .accessibilityIdentifier(AccessibilityIdentifiers.inputField(within: identifier))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .focusesFieldOnTap { hasKeyboardFocus = true }
    }
}
