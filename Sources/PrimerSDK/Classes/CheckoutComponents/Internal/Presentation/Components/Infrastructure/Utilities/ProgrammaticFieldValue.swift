//
//  ProgrammaticFieldValue.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

/// Mirrors a programmatic field write back into the input view the customer sees.
///
/// Each input view keeps its own `@State` copy of the text so the UIKit text fields can format and
/// validate keystroke by keystroke, which leaves the binding to the scope one-way. A merchant calling
/// `PrimerCardFormSession.updateCardholderName(_:)` changed the form data but never the visible field.
///
/// The adopted value is re-validated too, otherwise a prefilled field would leave the submit button
/// disabled until the customer focused and left it.
///
/// The merchant-facing stream serves only as the change signal — its PAN is masked and its CVV blank.
/// The mirrored value comes from the internal `fieldDisplayValue(_:)` accessor instead, so every
/// setter, `.cardNumber` and `.cvv` included, drives the field the customer reads while merchant
/// reads stay redacted.
@available(iOS 15.0, *)
struct ProgrammaticFieldValue: ViewModifier {
  let field: PrimerInputElementType
  let scope: (any CardFormFieldScopeInternal)?

  @Binding var text: String
  @Binding var isFocused: Bool

  @Environment(\.diContainer) private var container
  @State private var observationTask: Task<Void, Never>?

  func body(content: Content) -> some View {
    content
      .onAppear {
        // Never unregistered on disappear, so a prefill ends the same whether it lands before or after this.
        scope?.markFieldRendered(field)
        observeScopeValue()
      }
      .onDisappear {
        observationTask?.cancel()
        observationTask = nil
      }
  }

  private func observeScopeValue() {
    guard let scope else { return }

    observationTask?.cancel()
    observationTask = Task { @MainActor in
      // The stream replays the current state on subscription, so a write that landed before the field
      // appeared arrives with the first element rather than needing separate seeding.
      for await _ in scope.state {
        let value = scope.fieldDisplayValue(field)
        // Never fight the keyboard: while the field holds focus, its own text is the source of truth.
        guard !isFocused, value != text else { continue }
        text = value
        revalidate(value, in: scope)
      }
    }
  }

  /// Marks the adopted value valid or not, without surfacing an error message — the customer has not
  /// typed anything they could be told off about.
  private func revalidate(_ value: String, in scope: any CardFormFieldScopeInternal) {
    guard let container,
      let validationService = try? container.resolveSync(ValidationService.self)
    else { return }

    // The generic path assumes a 3-digit CVV and ignores BIN networks, so both fields need their network-aware rule.
    let isValid = switch field {
    case .cvv:
      validationService.validateCVV(value, cardNetwork: scope.currentState.selectedNetwork?.network ?? .unknown).isValid
    case .cardNumber:
      validationService.validateCardNumber(value, detectedNetworks: scope.currentState.availableNetworks.map(\.network)).isValid
    default:
      validationService.validateField(type: field, value: value).isValid
    }

    scope.updateValidationStateIfNeeded(for: field, isValid: isValid)
  }
}

@available(iOS 15.0, *)
extension View {
  /// Keeps `text` in step with programmatic writes to `field`. See ``ProgrammaticFieldValue``.
  func programmaticValue(
    _ field: PrimerInputElementType,
    from scope: (any CardFormFieldScopeInternal)?,
    text: Binding<String>,
    isFocused: Binding<Bool>
  ) -> some View {
    modifier(
      ProgrammaticFieldValue(field: field, scope: scope, text: text, isFocused: isFocused)
    )
  }
}
