//
//  DefaultCardFormScope+Validation.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation

@available(iOS 15.0, *)
extension DefaultCardFormScope {

  /// Updates the validation state for a specific field using a KeyPath.
  ///
  /// The SDK uses this to track which fields are valid and determine overall form validity.
  ///
  /// ```swift
  /// scope.updateValidationState(\.cvv, isValid: true)
  /// scope.updateValidationState(\.cardNumber, isValid: false)
  /// ```
  func updateValidationState(_ keyPath: WritableKeyPath<FieldValidationStates, Bool>, isValid: Bool) {
    fieldValidationStates[keyPath: keyPath] = isValid
    updateFieldValidationState()
  }

  func updateValidationStateIfNeeded(for field: PrimerInputElementType, isValid: Bool) {
    guard let keyPath = field.validationKeyPath else { return }
    updateValidationState(keyPath, isValid: isValid)
  }

  private static let optionalBillingAddressFields: Set<PrimerInputElementType> = [.addressLine2]

  var hasValidBillingAddress: Bool {
    let fields = structuredState.configuration.billingFields
    let requiredFieldsFilled = fields
      .filter { !Self.optionalBillingAddressFields.contains($0) }
      .allSatisfy { !structuredState.data[$0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    return requiredFieldsFilled && !fields.contains(where: structuredState.hasError(for:))
  }

  func updateBillingField(_ field: PrimerInputElementType, _ value: String) {
    structuredState.data[field] = value
    updateFieldValidationState()
  }

  /// Validity always follows the value; the error is published only for fields no SDK view shows, as those report their own.
  func validateSetterInput(_ field: PrimerInputElementType) {
    guard structuredState.configuration.cardFields.contains(field) else { return }
    setterFields.insert(field)
    revalidateSetterField(field)
    // The CVV length depends on the card number's network.
    if field == .cardNumber { revalidateSetterFields([.cvv]) }
  }

  /// Re-checks setter-written fields when their networks change, skipping fields an SDK view shows to keep its timing.
  func revalidateSetterFields(_ fields: [PrimerInputElementType]) {
    for field in fields where setterFields.contains(field) && !renderedFields.contains(field) {
      revalidateSetterField(field)
    }
  }

  /// Kept for the scope's lifetime, so a prefill ends the same before or after the field appears.
  func markFieldRendered(_ field: PrimerInputElementType) {
    renderedFields.insert(field)
    if setterErrorFields.remove(field) != nil { structuredState.clearError(for: field) }
  }

  private func revalidateSetterField(_ field: PrimerInputElementType) {
    let value = structuredState.data[field]
    let result = switch field {
    case .cardNumber:
      validationService.validateCardNumber(value, detectedNetworks: structuredState.availableNetworks.map(\.network))
    case .cvv:
      validationService.validateCVV(value, cardNetwork: getCardNetworkForCvv())
    default:
      validationService.validateField(type: field, value: value)
    }
    updateValidationStateIfNeeded(for: field, isValid: result.isValid)

    guard !renderedFields.contains(field) else { return }
    // Not setFieldError, which announces to VoiceOver: the shopper did not type into an SDK field.
    if !result.isValid, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let message = result.errorMessage {
      structuredState.setError(message, for: field, errorCode: result.errorCode)
      setterErrorFields.insert(field)
    } else if setterErrorFields.remove(field) != nil {
      structuredState.clearError(for: field)
    }
  }
}

// MARK: - PrimerInputElementType to FieldValidationStates KeyPath Mapping

private extension PrimerInputElementType {
  var validationKeyPath: WritableKeyPath<FieldValidationStates, Bool>? {
    switch self {
    case .cardNumber: \.cardNumber
    case .cvv: \.cvv
    case .expiryDate: \.expiry
    case .cardholderName: \.cardholderName
    case .email: \.email
    case .firstName: \.firstName
    case .lastName: \.lastName
    case .addressLine1: \.addressLine1
    case .addressLine2: \.addressLine2
    case .city: \.city
    case .state: \.state
    case .postalCode: \.postalCode
    case .countryCode: \.countryCode
    case .otp: \.otp
    case .phoneNumber, .retailer, .unknown, .all: nil
    }
  }
}
