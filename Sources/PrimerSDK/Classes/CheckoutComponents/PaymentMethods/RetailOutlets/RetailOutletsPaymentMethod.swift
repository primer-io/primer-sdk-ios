//
//  RetailOutletsPaymentMethod.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
struct RetailOutletsPaymentMethod: PaymentMethodProtocol {

  static let paymentMethodType = PrimerPaymentMethodType.xenditRetailOutlets.rawValue

  @MainActor
  static func createScope(
    checkoutScope: PrimerCheckoutScope,
    diContainer: any ContainerProtocol
  ) async throws -> any PrimerPaymentMethodScope {
    let (defaultCheckoutScope, paymentMethodContext) = try DefaultCheckoutScope.validated(from: checkoutScope)

    // Resolved once: the scope keeps the repository that fetched the outlets for the payment.
    return DefaultRetailOutletsScope(
      checkoutScope: defaultCheckoutScope,
      presentationContext: paymentMethodContext,
      repository: try await diContainer.resolve(RetailOutletsRepository.self),
      analyticsInteractor: try? await diContainer.resolve(CheckoutComponentsAnalyticsInteractorProtocol.self)
    )
  }

  @MainActor
  static func createView(checkoutScope: any PrimerCheckoutScope) -> AnyView? {
    checkoutScope.getPaymentMethodScope(DefaultRetailOutletsScope.self).map { AnyView(RetailOutletsScreen(scope: $0)) }
  }

  @MainActor
  static func register() {
    PaymentMethodRegistry.shared.register(
      forKey: paymentMethodType,
      scopeCreator: createScope,
      viewCreator: createView
    )
  }
}
