//
//  QRCodeRepositoryImpl.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
@_spi(PrimerInternal) import PrimerNetworking
import UIKit

@available(iOS 15.0, *)
final class QRCodeRepositoryImpl: QRCodeRepository, LogReporter {

  private let tokenizationService: TokenizationServiceProtocol
  private let createPaymentServiceFactory: (String) -> CreateResumePaymentServiceProtocol
  private let apiConfigurationModule: PrimerAPIConfigurationModuleProtocol
  private let pollingModuleFactory: (URL) -> PollingModule
  private let settings: PrimerSettingsProtocol
  private var pollingModule: PollingModule?

  init(
    tokenizationService: TokenizationServiceProtocol = TokenizationService(),
    createPaymentServiceFactory: @escaping (String) -> CreateResumePaymentServiceProtocol = {
      CreateResumePaymentService(paymentMethodType: $0)
    },
    apiConfigurationModule: PrimerAPIConfigurationModuleProtocol = PrimerAPIConfigurationModule(),
    pollingModuleFactory: @escaping (URL) -> PollingModule = { PollingModule(url: $0) },
    settings: PrimerSettingsProtocol = PrimerSettings.current
  ) {
    self.tokenizationService = tokenizationService
    self.createPaymentServiceFactory = createPaymentServiceFactory
    self.apiConfigurationModule = apiConfigurationModule
    self.pollingModuleFactory = pollingModuleFactory
    self.settings = settings
  }

  func startPayment(paymentMethodType: String) async throws -> CreatedPayment<QRCodePaymentData> {
    guard let paymentMethodConfig = findPaymentMethodConfig(for: paymentMethodType),
      let configId = paymentMethodConfig.id
    else {
      let error = PrimerError.invalidValue(
        key: "configuration.id",
        value: nil,
        reason: "Payment method configuration not found for \(paymentMethodType)"
      )
      ErrorHandler.handle(error: error)
      throw error
    }

    let sessionInfo = WebRedirectSessionInfo(locale: settings.localeData.localeCode)
    let paymentInstrument = OffSessionPaymentInstrument(
      paymentMethodConfigId: configId,
      paymentMethodType: paymentMethodType,
      sessionInfo: sessionInfo
    )
    let requestBody = Request.Body.Tokenization(paymentInstrument: paymentInstrument)
    let tokenData = try await tokenizationService.tokenize(requestBody: requestBody)

    guard let token = tokenData.token else {
      let error = PrimerError.invalidValue(
        key: "paymentMethodToken",
        value: nil,
        reason: "Tokenization returned nil token"
      )
      ErrorHandler.handle(error: error)
      throw error
    }

    let paymentService = createPaymentServiceFactory(paymentMethodType)
    let paymentRequest = Request.Body.Payment.Create(token: token)
    // Tokenization cannot be cancelled, so a run stopped during it must not create the payment.
    guard !Task.isCancelled else { throw PrimerError.cancelled(paymentMethodType: paymentMethodType) }
    let paymentResponse = try await paymentService.createPayment(paymentRequest: paymentRequest)
    let checkoutData = PrimerCheckoutData(payment: PrimerCheckoutDataPayment(from: paymentResponse))
    return try await PaymentFailure.attaching(checkoutData) {
      try await paymentData(for: paymentResponse, paymentMethodType: paymentMethodType, checkoutData: checkoutData)
    }
  }

  private func paymentData(
    for paymentResponse: Response.Body.Payment,
    paymentMethodType: String,
    checkoutData: PrimerCheckoutData
  ) async throws -> CreatedPayment<QRCodePaymentData> {
    guard let paymentId = paymentResponse.id else {
      let error = PrimerError.invalidValue(
        key: "payment.id",
        value: nil,
        reason: "Payment creation returned nil payment ID"
      )
      ErrorHandler.handle(error: error)
      throw error
    }

    // Without a required action the backend has finished the payment, so there is no QR code, as in Drop-in.
    guard let requiredAction = paymentResponse.requiredAction else {
      return .completed(PaymentResult(
        paymentId: paymentId,
        status: PaymentStatus(from: paymentResponse.status),
        amount: paymentResponse.amount,
        currencyCode: paymentResponse.currencyCode,
        paymentMethodType: paymentMethodType
      ))
    }

    // The payment request cannot be cancelled, so a stopped run must not replace the token of the checkout that follows.
    guard !Task.isCancelled else { throw PrimerError.cancelled(paymentMethodType: paymentMethodType) }
    try await apiConfigurationModule.storeRequiredActionClientToken(requiredAction.clientToken)

    guard let decodedJWT = PrimerAPIConfigurationModule.decodedJWTToken else {
      let error = PrimerError.invalidClientToken()
      ErrorHandler.handle(error: error)
      throw error
    }

    guard let statusUrlStr = decodedJWT.statusUrl, let statusUrl = URL(string: statusUrlStr) else {
      let error = PrimerError.invalidValue(
        key: "statusUrl",
        value: decodedJWT.statusUrl,
        reason: "JWT missing or invalid statusUrl"
      )
      ErrorHandler.handle(error: error)
      throw error
    }

    guard let qrCodeString = decodedJWT.qrCode, !qrCodeString.isEmpty else {
      let error = PrimerError.invalidValue(
        key: "qrCode",
        value: nil,
        reason: "JWT missing qrCode field"
      )
      ErrorHandler.handle(error: error)
      throw error
    }

    let qrCodeImageData = try await convertQRCodeToImageData(qrCodeString)

    return .requiresAction(QRCodePaymentData(
      qrCodeImageData: qrCodeImageData,
      statusUrl: statusUrl,
      paymentId: paymentId,
      checkoutData: checkoutData
    ))
  }

  func pollForCompletion(statusUrl: URL) async throws -> String {
    let polling = pollingModuleFactory(statusUrl)
    pollingModule = polling
    // A newer run may hold the slot by now, and clearing it would leave that poll uncancellable.
    defer { if pollingModule === polling { pollingModule = nil } }
    return try await polling.start()
  }

  func resumePayment(
    paymentId: String,
    resumeToken: String,
    paymentMethodType: String
  ) async throws -> PaymentResult {
    let paymentService = createPaymentServiceFactory(paymentMethodType)
    let resumeRequest = Request.Body.Payment.Resume(token: resumeToken)
    let paymentResponse = try await paymentService.resumePaymentWithPaymentId(
      paymentId, paymentResumeRequest: resumeRequest)

    return PaymentResult(
      paymentId: paymentResponse.id ?? paymentId,
      status: PaymentStatus(from: paymentResponse.status),
      amount: paymentResponse.amount,
      currencyCode: paymentResponse.currencyCode,
      paymentMethodType: paymentMethodType
    )
  }

  func cancelPolling(paymentMethodType: String) {
    pollingModule?.cancel(
      withError: PrimerError.cancelled(paymentMethodType: paymentMethodType))
    pollingModule = nil
  }

  // MARK: - Private Helpers

  private func findPaymentMethodConfig(for paymentMethodType: String) -> PrimerPaymentMethod? {
    PrimerAPIConfigurationModule.apiConfiguration?.paymentMethods?
      .first(where: { $0.type == paymentMethodType })
  }

  private func convertQRCodeToImageData(_ qrCodeString: String) async throws -> Data {
    if qrCodeString.isHttpOrHttpsURL, let url = URL(string: qrCodeString) {
      try await fetchImageData(from: url)
    } else {
      try decodeBase64ImageData(qrCodeString)
    }
  }

  private func fetchImageData(from url: URL) async throws -> Data {
    let (data, _) = try await URLSession.shared.data(from: url)
    guard UIImage(data: data) != nil else {
      let error = PrimerError.invalidValue(
        key: "qrCodeUrl",
        value: url.absoluteString,
        reason: "Failed to create image from URL data"
      )
      ErrorHandler.handle(error: error)
      throw error
    }
    return data
  }

  private func decodeBase64ImageData(_ base64String: String) throws -> Data {
    guard let data = Data(base64Encoded: base64String),
      UIImage(data: data) != nil
    else {
      let error = PrimerError.invalidValue(
        key: "qrCode",
        value: nil,
        reason: "Failed to decode Base64 QR code image"
      )
      ErrorHandler.handle(error: error)
      throw error
    }
    return data
  }
}
