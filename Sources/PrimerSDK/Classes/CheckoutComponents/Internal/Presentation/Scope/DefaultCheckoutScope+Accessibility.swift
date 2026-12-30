//
//  DefaultCheckoutScope+Accessibility.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
extension DefaultCheckoutScope {

  func announceScreenChange(for state: CheckoutNavigationState) {
    guard let message = announcement(for: state) else { return }
    accessibilityAnnouncementService?.announceScreenChange(message)
  }

  private func announcement(for state: CheckoutNavigationState) -> String? {
    switch state {
    case .loading: CheckoutComponentsStrings.a11yScreenLoadingPaymentMethods
    case .paymentMethodSelection: CheckoutComponentsStrings.choosePaymentMethod
    case .vaultedPaymentMethods: CheckoutComponentsStrings.allSavedPaymentMethods
    case .deleteVaultedPaymentMethodConfirmation: CheckoutComponentsStrings.deletePaymentMethodConfirmation
    case .cvvRecapture: CheckoutComponentsStrings.vaultCvvTitle
    case let .paymentMethod(type): CheckoutComponentsStrings.a11yScreenPaymentMethod(paymentMethodDisplayName(for: type))
    case .processing: CheckoutComponentsStrings.a11yScreenProcessingPayment
    case .success: CheckoutComponentsStrings.a11yScreenSuccess
    case .failure: CheckoutComponentsStrings.a11yScreenError
    case .dismissed: nil
    }
  }

  /// The raw type is only tidied up when the API supplies no display name.
  private func paymentMethodDisplayName(for type: String) -> String {
    selectedPaymentMethodName ?? type.replacingOccurrences(of: "_", with: " ").capitalized
  }
}
