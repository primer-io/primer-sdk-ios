//
//  CardFormFieldScopeInternal.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation

struct FieldValidationStates: Equatable {
  var cardNumber: Bool = false
  var cvv: Bool = false
  var expiry: Bool = false
  var cardholderName: Bool = false
  var postalCode: Bool = false
  var countryCode: Bool = false
  var city: Bool = false
  var state: Bool = false
  var addressLine1: Bool = false
  var addressLine2: Bool = false
  var firstName: Bool = false
  var lastName: Bool = false
  var email: Bool = false
  var otp: Bool = false
}

@available(iOS 15.0, *)
@MainActor
protocol CardFormFieldScopeInternal: PrimerCardFormScope {
  var currentState: PrimerCardFormState { get }

  /// Nested country-selection scope (internal).
  var selectCountry: PrimerSelectCountryScope { get }

  func updateValidationState(_ keyPath: WritableKeyPath<FieldValidationStates, Bool>, isValid: Bool)
  func updateValidationStateIfNeeded(for field: PrimerInputElementType, isValid: Bool)
  func performSubmit() async

  /// Raw value of `fieldType` for the SDK's own input views to display. Unlike `getFieldValue(_:)`,
  /// which masks the PAN and blanks the CVV before anything reaches merchant code, this accessor is
  /// internal-only: the value lands in an SDK-rendered text field on the cardholder's screen and
  /// never crosses the SDK boundary. Never route it into merchant-facing state.
  func fieldDisplayValue(_ fieldType: PrimerInputElementType) -> String

  /// Auto-detected network from the card number (keystroke/BIN prefix); ignored while the user has
  /// pinned a still-available co-badge network.
  func autoSelectDetectedNetwork(_ network: String)

  func formattedPayAmount(surchargeAmount: Int?) -> String?

  /// Validates a card field a merchant setter just wrote; only merchant code calls the session setters.
  func validateSetterInput(_ field: PrimerInputElementType)

  /// An SDK input view now shows `field`, so it reports that field's errors from here on.
  func markFieldRendered(_ field: PrimerInputElementType)
}

@available(iOS 15.0, *)
extension CardFormFieldScopeInternal {
  func formattedPayAmount(surchargeAmount: Int?) -> String? { nil }

  func validateSetterInput(_: PrimerInputElementType) {
    // Previews and test doubles keep no validation state.
  }

  func markFieldRendered(_: PrimerInputElementType) {
    // Previews and test doubles keep no validation state.
  }
}
