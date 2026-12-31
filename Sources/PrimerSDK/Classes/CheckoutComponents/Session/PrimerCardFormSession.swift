//
//  PrimerCardFormSession.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

/// Observable wrapper around a card-form scope.
///
/// Bridges the scope's `AsyncStream<PrimerCardFormState>` into a `@Published` property exactly once,
/// so SwiftUI views observe via `@ObservedObject` without each opening its own stream. Slot closures
/// receive this session: read `state` for rendering, call into `scope` for mutations and submission.
@available(iOS 15.0, *)
@MainActor
public final class PrimerCardFormSession: ObservableObject {

  /// The latest card-form state, bridged from `scope.state`.
  @Published public private(set) var state: PrimerCardFormState

  /// The full card-form behavior surface (field updates, submit, network selection).
  let scope: any PrimerCardFormScope

  private let fieldScope: (any CardFormFieldScopeInternal)?
  private let clientSessionActions: any ClientSessionActionsProtocol
  private var observationTask: Task<Void, Never>?

  init(scope: any PrimerCardFormScope, clientSessionActions: any ClientSessionActionsProtocol = ClientSessionActionsModule()) {
    self.scope = scope
    self.clientSessionActions = clientSessionActions
    fieldScope = scope as? any CardFormFieldScopeInternal
    state = fieldScope?.currentState ?? PrimerCardFormState()
    if fieldScope == nil {
      PrimerLogging.shared.logger.warn(
        message: "[PrimerCardFormSession] scope does not conform to CardFormFieldScopeInternal; "
          + "field updates and network selection will be inert."
      )
    }
    scope.start()
    observationTask = Task { @MainActor [weak self] in
      for await newState in scope.state {
        self?.state = newState
      }
    }
  }

  deinit {
    observationTask?.cancel()
  }

  var payButtonTitle: String {
    PrimerCardFormUIOptions.payButtonTitle(
      scope.cardFormUIOptions,
      formattedAmount: fieldScope?.formattedPayAmount(surchargeAmount: state.surchargeAmountRaw),
      defaultTitle: CheckoutComponentsStrings.payButton
    )
  }

  // MARK: - Field Updates

  /// Sets the card number and validates it. `state.isValid` follows the value. A non-empty invalid value adds a
  /// `FieldError` to `state.fieldErrors`, unless an SDK field view has shown the card number.
  public func updateCardNumber(_ value: String) {
    fieldScope?.updateCardNumber(value)
    fieldScope?.validateSetterInput(.cardNumber)
  }

  /// Sets the CVV and validates it against the card's network, like ``updateCardNumber(_:)``.
  public func updateCvv(_ value: String) {
    fieldScope?.updateCvv(value)
    fieldScope?.validateSetterInput(.cvv)
  }

  /// Sets the expiry date (`MM/YY`) and validates it, like ``updateCardNumber(_:)``.
  public func updateExpiryDate(_ value: String) {
    fieldScope?.updateExpiryDate(value)
    fieldScope?.validateSetterInput(.expiryDate)
  }

  /// Sets the cardholder name and validates it, like ``updateCardNumber(_:)``, while the form collects it.
  public func updateCardholderName(_ value: String) {
    fieldScope?.updateCardholderName(value)
    fieldScope?.validateSetterInput(.cardholderName)
  }

  public func updatePostalCode(_ value: String) { fieldScope?.updatePostalCode(value) }
  public func updateCountryCode(_ value: String) { fieldScope?.updateCountryCode(value) }
  public func updateCity(_ value: String) { fieldScope?.updateCity(value) }
  public func updateState(_ value: String) { fieldScope?.updateState(value) }
  public func updateAddressLine1(_ value: String) { fieldScope?.updateAddressLine1(value) }
  public func updateAddressLine2(_ value: String) { fieldScope?.updateAddressLine2(value) }
  public func updateFirstName(_ value: String) { fieldScope?.updateFirstName(value) }
  public func updateLastName(_ value: String) { fieldScope?.updateLastName(value) }

  /// Selects a co-badged card network.
  public func selectCardNetwork(_ network: PrimerCardNetwork) {
    fieldScope?.updateSelectedCardNetwork(network.network.rawValue)
  }

  /// Saves the card on a successful payment, or stops saving it, by updating the client session.
  /// Use it for a shopper-facing "save card" control. The client session must have a customer id.
  public func setVaultOnSuccess(_ enabled: Bool) async throws {
    try await clientSessionActions.dispatch(actions: [.setVaultOnSuccess(enabled)])
  }

  // MARK: - Lifecycle

  public func submit() { scope.submit() }
  /// Leaves the card form. Ignored while a payment runs, because the payment cannot be stopped.
  public func cancel() { scope.cancel() }
}
