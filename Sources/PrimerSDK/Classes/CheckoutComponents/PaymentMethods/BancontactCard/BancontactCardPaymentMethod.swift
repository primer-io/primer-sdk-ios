//
//  BancontactCardPaymentMethod.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

/// Adyen's Bancontact card, paid through the card form without a CVV, as in the Drop-in.
@available(iOS 15.0, *)
struct BancontactCardPaymentMethod: PaymentMethodProtocol {

  static let paymentMethodType = PrimerPaymentMethodType.adyenBancontactCard.rawValue

  /// Every registered type gets a preloaded scope, so a second card form only where it is configured.
  @MainActor
  static func registerIfConfigured() {
    guard PrimerPaymentMethod.getPaymentMethod(withType: paymentMethodType) != nil else { return }
    PaymentMethodRegistry.shared.register(forKey: paymentMethodType, scopeCreator: createScope, viewCreator: createView)
  }

  @MainActor
  static func createScope(
    checkoutScope: PrimerCheckoutScope,
    diContainer: any ContainerProtocol
  ) async throws -> any PrimerPaymentMethodScope {
    let (defaultCheckoutScope, paymentMethodContext) = try DefaultCheckoutScope.validated(from: checkoutScope)
    // No network detection: the repository has one network stream, and the card form already reads it.
    return try await DefaultCardFormScope(
      checkoutScope: defaultCheckoutScope,
      presentationContext: paymentMethodContext,
      paymentMethodType: paymentMethodType,
      processCardPaymentInteractor: diContainer.resolve(ProcessCardPaymentInteractor.self),
      validateInputInteractor: try? await diContainer.resolve(ValidateInputInteractor.self),
      analyticsInteractor: try? await diContainer.resolve(CheckoutComponentsAnalyticsInteractorProtocol.self),
      configurationService: diContainer.resolve(ConfigurationService.self)
    )
  }

  @MainActor
  static func createView(checkoutScope: any PrimerCheckoutScope) -> AnyView? {
    let scope: DefaultCardFormScope? = checkoutScope.getPaymentMethodScope(for: paymentMethodType)
    return scope.map { AnyView(CardFormScreen(scope: $0)) }
  }
}
