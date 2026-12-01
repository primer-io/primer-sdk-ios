//
//  MultibancoPaymentMethod.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
struct MultibancoPaymentMethod: PaymentMethodProtocol {

  static let paymentMethodType = PrimerPaymentMethodType.adyenMultibanco.rawValue

  @MainActor
  static func createScope(
    checkoutScope: PrimerCheckoutScope,
    diContainer: any ContainerProtocol
  ) async throws -> any PrimerPaymentMethodScope {
    let (defaultCheckoutScope, paymentMethodContext) = try DefaultCheckoutScope.validated(from: checkoutScope)

    return DefaultMultibancoScope(
      checkoutScope: defaultCheckoutScope,
      presentationContext: paymentMethodContext,
      repository: try await diContainer.resolve(MultibancoRepository.self),
      analyticsInteractor: try? await diContainer.resolve(CheckoutComponentsAnalyticsInteractorProtocol.self)
    )
  }

  @MainActor
  static func createView(checkoutScope: any PrimerCheckoutScope) -> AnyView? {
    checkoutScope.getPaymentMethodScope(DefaultMultibancoScope.self).map { AnyView(MultibancoScreen(scope: $0)) }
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
