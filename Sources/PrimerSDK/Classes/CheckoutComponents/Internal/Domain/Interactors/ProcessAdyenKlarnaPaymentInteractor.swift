//
//  ProcessAdyenKlarnaPaymentInteractor.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation

@available(iOS 15.0, *)
protocol ProcessAdyenKlarnaPaymentInteractor {
  func fetchPaymentOptions() async throws -> [AdyenKlarnaPaymentOption]
  func execute(selectedOption: AdyenKlarnaPaymentOption) async throws -> PaymentResult
}

@available(iOS 15.0, *)
final class ProcessAdyenKlarnaPaymentInteractorImpl: ProcessAdyenKlarnaPaymentInteractor, LogReporter {

  private let repository: AdyenKlarnaRepository
  private let clientSessionActionsFactory: () -> ClientSessionActionsProtocol
  private let analytics: CheckoutComponentsAnalyticsInteractorProtocol?

  init(
    repository: AdyenKlarnaRepository,
    clientSessionActionsFactory: @escaping () -> ClientSessionActionsProtocol = { ClientSessionActionsModule() },
    analytics: CheckoutComponentsAnalyticsInteractorProtocol? = nil
  ) {
    self.repository = repository
    self.clientSessionActionsFactory = clientSessionActionsFactory
    self.analytics = analytics
  }

  func fetchPaymentOptions() async throws -> [AdyenKlarnaPaymentOption] {
    let paymentMethodType = PrimerPaymentMethodType.adyenKlarna.rawValue

    guard let configId = PrimerAPIConfigurationModule.apiConfiguration?.paymentMethods?
      .first(where: { $0.type == paymentMethodType })?.id
    else {
      let error = PrimerError.invalidValue(
        key: "paymentMethodConfigId",
        reason: "Payment method configuration not found for \(paymentMethodType)"
      )
      ErrorHandler.handle(error: error)
      throw error
    }

    let options = try await repository.fetchPaymentOptions(configId: configId)
    logger.debug(message: "[AdyenKlarna] Fetched \(options.count) payment options")
    return options
  }

  func execute(selectedOption: AdyenKlarnaPaymentOption) async throws -> PaymentResult {
    let paymentMethodType = PrimerPaymentMethodType.adyenKlarna.rawValue

    do {
      logger.debug(message: "[AdyenKlarna] Starting payment with option: \(selectedOption.name)")

      // A checkout closed before the payment exists gets none.
      try stopIfCancelled(paymentMethodType)
      let clientSessionActions = clientSessionActionsFactory()
      try await clientSessionActions.selectPaymentMethodIfNeeded(paymentMethodType, cardNetwork: nil)

      try await handlePrimerWillCreatePaymentEvent(paymentMethodType: paymentMethodType)

      let sessionInfo = AdyenKlarnaSessionInfo(
        locale: PrimerSettings.current.localeData.localeCode,
        paymentMethodType: selectedOption.name
      )

      try stopIfCancelled(paymentMethodType)
      let payment: RedirectPayment
      switch try await repository.tokenize(paymentMethodType: paymentMethodType, sessionInfo: sessionInfo) {
      case let .requiresAction(redirect):
        payment = redirect
      case let .completed(result):
        return result
      }

      let result = try await PaymentFailure.attaching(payment.checkoutData) {
        try stopIfCancelled(paymentMethodType)
        await analytics?.trackRedirectToThirdParty(paymentMethodType, destination: payment.redirectUrl, paymentId: payment.paymentId)
        _ = try await repository.openWebAuthentication(
          paymentMethodType: paymentMethodType,
          url: payment.redirectUrl
        )
        // Opening another app returns at once, so that shopper is back only when the result arrives.
        let opensApp = !payment.redirectUrl.hasWebBasedScheme
        if !opensApp { await analytics?.trackReturned(paymentMethodType, paymentId: payment.paymentId) }

        try stopIfCancelled(paymentMethodType)
        let resumeToken = try await repository.pollForCompletion(statusUrl: payment.statusUrl)
        // A poll sent before the checkout closed does not resume the payment.
        try stopIfCancelled(paymentMethodType)
        if opensApp { await analytics?.trackReturned(paymentMethodType, paymentId: payment.paymentId) }

        return try await repository.resumePayment(
          paymentMethodType: paymentMethodType,
          resumeToken: resumeToken
        )
      }

      logger.debug(message: "[AdyenKlarna] Payment completed: \(result.status)")
      return result
    } catch {
      logger.error(message: "[AdyenKlarna] Payment failed: \(error)", error: error)
      throw error
    }
  }

  private func stopIfCancelled(_ paymentMethodType: String) throws {
    if Task.isCancelled { throw PrimerError.cancelled(paymentMethodType: paymentMethodType) }
  }

  private func handlePrimerWillCreatePaymentEvent(paymentMethodType: String) async throws {
    guard PrimerInternal.shared.intent != .vault else { return }

    let checkoutPaymentMethodType = PrimerCheckoutPaymentMethodType(type: paymentMethodType)
    let checkoutPaymentMethodData = PrimerCheckoutPaymentMethodData(type: checkoutPaymentMethodType)

    let decision = await PrimerDelegateProxy.primerWillCreatePaymentWithData(checkoutPaymentMethodData)

    switch decision.type {
    case let .abort(errorMessage):
      throw PrimerError.merchantError(message: errorMessage ?? "Payment creation aborted")
    case .continue:
      return
    }
  }
}
