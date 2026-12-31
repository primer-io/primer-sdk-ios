//
//  BankSelectorPaymentMethod.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
struct BankSelectorPaymentMethod: PaymentMethodProtocol {

  static let paymentMethodType = PrimerPaymentMethodType.adyenDotPay.rawValue

  @MainActor
  static func createScope(
    checkoutScope: PrimerCheckoutScope,
    diContainer: any ContainerProtocol
  ) async throws -> any PrimerPaymentMethodScope {
    let (defaultCheckoutScope, paymentMethodContext) = try DefaultCheckoutScope.validated(from: checkoutScope)
    let analyticsInteractor = try? await diContainer.resolve(CheckoutComponentsAnalyticsInteractorProtocol.self)
    // One instance for the payment and the scope, so a close reaches the bank page and the polling.
    let redirectRepository = try await diContainer.resolve(WebRedirectRepository.self)

    return DefaultBankSelectorScope(
      checkoutScope: defaultCheckoutScope,
      presentationContext: paymentMethodContext,
      interactor: ProcessWebRedirectPaymentInteractorImpl(repository: redirectRepository, analytics: analyticsInteractor),
      repository: try await diContainer.resolve(BankSelectorRepository.self),
      redirectRepository: redirectRepository,
      analyticsInteractor: analyticsInteractor
    )
  }

  @MainActor
  static func createView(checkoutScope: any PrimerCheckoutScope) -> AnyView? {
    checkoutScope.getPaymentMethodScope(DefaultBankSelectorScope.self).map { AnyView(BankSelectorScreen(scope: $0)) }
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
