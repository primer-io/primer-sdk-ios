//
//  CardPaymentMethod.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
struct CardPaymentMethod: PaymentMethodProtocol {

  static let paymentMethodType: String = PrimerPaymentMethodType.paymentCard.rawValue

  @MainActor
  static func createScope(
    checkoutScope: PrimerCheckoutScope,
    diContainer: any ContainerProtocol
  ) async throws -> any PrimerPaymentMethodScope {

    let (defaultCheckoutScope, paymentMethodContext) = try DefaultCheckoutScope.validated(from: checkoutScope)

    do {
      let processCardInteractor: ProcessCardPaymentInteractor = try await diContainer.resolve(
        ProcessCardPaymentInteractor.self)
      let validateInputInteractor = try? await diContainer.resolve(ValidateInputInteractor.self)
      let cardNetworkDetectionInteractor = try? await diContainer.resolve(
        CardNetworkDetectionInteractor.self)
      let analyticsInteractor = try? await diContainer.resolve(
        CheckoutComponentsAnalyticsInteractorProtocol.self)
      let configurationService: ConfigurationService = try await diContainer.resolve(
        ConfigurationService.self)
      let validationService = (try? await diContainer.resolve(ValidationService.self)) ?? DefaultValidationService()

      if validateInputInteractor == nil {
        PrimerLogging.shared.logger.debug(
          message:
            "[CardPaymentMethod] ValidateInputInteractor not registered - using local validation only"
        )
      }

      if cardNetworkDetectionInteractor == nil {
        PrimerLogging.shared.logger.warn(
          message:
            "[CardPaymentMethod] CardNetworkDetectionInteractor not registered - co-badged detection disabled"
        )
      }

      return DefaultCardFormScope(
        checkoutScope: defaultCheckoutScope,
        presentationContext: paymentMethodContext,
        processCardPaymentInteractor: processCardInteractor,
        validateInputInteractor: validateInputInteractor,
        cardNetworkDetectionInteractor: cardNetworkDetectionInteractor,
        analyticsInteractor: analyticsInteractor,
        configurationService: configurationService,
        validationService: validationService
      )
    } catch let primerError as PrimerError {
      throw primerError
    } catch {
      PrimerLogging.shared.logger.error(
        message: "[CardPaymentMethod] Failed to resolve card payment dependencies: \(error)")
      throw PrimerError.invalidArchitecture(
        description: "Required card payment dependencies could not be resolved",
        recoverSuggestion:
          "Ensure CheckoutComponents DI registration runs before presenting the Card form."
      )
    }
  }

  @MainActor
  static func createView(checkoutScope: any PrimerCheckoutScope) -> AnyView? {
    // CardFormScreen takes `any CardFormFieldScopeInternal` (sub-protocol of PrimerCardFormScope);
    // keep the concrete metatype to avoid a downcast through an internal protocol.
    checkoutScope.getPaymentMethodScope(DefaultCardFormScope.self)
      .map { AnyView(CardFormScreen(scope: $0)) }
  }
}

@available(iOS 15.0, *)
extension CardPaymentMethod {

  @MainActor
  static func register() {
    PaymentMethodRegistry.shared.register(
      forKey: paymentMethodType,
      scopeCreator: createScope,
      viewCreator: createView
    )
  }
}
