//
//  MultibancoRepositoryImpl.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
@_spi(PrimerInternal) import PrimerNetworking

/// Creates the payment itself, as the Drop-in path completes only after a tap on its own voucher screen.
@available(iOS 15.0, *)
final class MultibancoRepositoryImpl: MultibancoRepository {

  private let paymentMethodType = PrimerPaymentMethodType.adyenMultibanco.rawValue
  private let tokenizationService: TokenizationServiceProtocol
  private let createPaymentService: CreateResumePaymentServiceProtocol
  private let apiConfigurationModule: PrimerAPIConfigurationModuleProtocol
  private let clientSessionActionsFactory: () -> ClientSessionActionsProtocol
  private let settings: PrimerSettingsProtocol

  init(
    tokenizationService: TokenizationServiceProtocol = TokenizationService(),
    createPaymentService: CreateResumePaymentServiceProtocol = CreateResumePaymentService(
      paymentMethodType: PrimerPaymentMethodType.adyenMultibanco.rawValue
    ),
    apiConfigurationModule: PrimerAPIConfigurationModuleProtocol = PrimerAPIConfigurationModule(),
    clientSessionActionsFactory: @escaping () -> ClientSessionActionsProtocol = { ClientSessionActionsModule() },
    settings: PrimerSettingsProtocol = PrimerSettings.current
  ) {
    self.tokenizationService = tokenizationService
    self.createPaymentService = createPaymentService
    self.apiConfigurationModule = apiConfigurationModule
    self.clientSessionActionsFactory = clientSessionActionsFactory
    self.settings = settings
  }

  func pay() async throws -> CreatedPayment<PaymentResult> {
    guard let configId = PrimerAPIConfigurationModule.apiConfiguration?.paymentMethods?
      .first(where: { $0.type == paymentMethodType })?.id
    else {
      throw handled(primerError: .invalidValue(key: "configuration.id"))
    }

    try await clientSessionActionsFactory().selectPaymentMethodIfNeeded(paymentMethodType, cardNetwork: nil)

    let paymentInstrument = OffSessionPaymentInstrument(
      paymentMethodConfigId: configId,
      paymentMethodType: paymentMethodType,
      sessionInfo: WebRedirectSessionInfo(locale: settings.localeData.localeCode)
    )
    let tokenData = try await tokenizationService.tokenize(requestBody: Request.Body.Tokenization(paymentInstrument: paymentInstrument))
    guard let token = tokenData.token else {
      throw handled(primerError: .invalidValue(key: "paymentMethodTokenData.token"))
    }

    let payment = try await createPaymentService.createPayment(paymentRequest: Request.Body.Payment.Create(token: token))
    guard let paymentId = payment.id else {
      throw handled(primerError: .invalidValue(key: "payment.id"))
    }
    // Without a required action the backend has finished the payment, so there is no voucher, as in Drop-in.
    guard let requiredAction = payment.requiredAction else {
      return .completed(PaymentResult(
        paymentId: paymentId,
        status: PaymentStatus(from: payment.status),
        token: token,
        amount: payment.amount,
        currencyCode: payment.currencyCode,
        paymentMethodType: paymentMethodType
      ))
    }

    // From here the payment exists, so every failure must carry it.
    let checkoutData = PrimerCheckoutData(payment: PrimerCheckoutDataPayment(from: payment))
    do {
      try await apiConfigurationModule.storeRequiredActionClientToken(requiredAction.clientToken)
    } catch {
      throw PaymentFailure(error: PaymentFailure(unwrapping: error).error, checkoutData: checkoutData)
    }
    guard let voucher = PrimerAPIConfigurationModule.decodedJWTToken,
          voucher.intent == RequiredActionName.paymentMethodVoucher.rawValue
    else {
      throw PaymentFailure(error: handled(primerError: .invalidValue(key: "decodedJWTToken.intent")), checkoutData: checkoutData)
    }

    return .requiresAction(PaymentResult(
      paymentId: paymentId,
      status: .pending,
      token: token,
      amount: payment.amount,
      currencyCode: payment.currencyCode,
      paymentMethodType: paymentMethodType,
      additionalInfo: MultibancoCheckoutAdditionalInfo(
        expiresAt: voucher.expiresAt.map(DateFormatter().withExpirationDisplayDateFormat().string(from:)),
        entity: voucher.entity,
        reference: voucher.reference
      )
    ))
  }
}
