//
//  AchRepositoryImpl.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
@_spi(PrimerInternal) import PrimerNetworking
import UIKit

#if canImport(PrimerStripeSDK)
import PrimerStripeSDK
#endif

@available(iOS 15.0, *)
@MainActor
final class AchRepositoryImpl: AchRepository, LogReporter {

  private let achClientSessionService: ACHClientSessionService
  private var achTokenizationService: ACHTokenizationService?
  private let tokenizationService: TokenizationServiceProtocol
  private let settings: PrimerSettingsProtocol
  private let createPaymentServiceFactory: (String) -> CreateResumePaymentServiceProtocol
  private let apiConfigurationModule: PrimerAPIConfigurationModuleProtocol

  private var achPaymentMethod: PrimerPaymentMethod? {
    PrimerAPIConfigurationModule.apiConfiguration?.paymentMethods?
      .first(where: { $0.type == PrimerPaymentMethodType.stripeAch.rawValue })
  }

  private weak var bankCollectorDelegate: AchBankCollectorDelegate?

  init(
    achClientSessionService: ACHClientSessionService = ACHClientSessionService(),
    tokenizationService: TokenizationServiceProtocol = TokenizationService(),
    settings: PrimerSettingsProtocol = PrimerSettings.current,
    createPaymentServiceFactory: @escaping (String) -> CreateResumePaymentServiceProtocol = {
      CreateResumePaymentService(paymentMethodType: $0)
    },
    apiConfigurationModule: PrimerAPIConfigurationModuleProtocol = PrimerAPIConfigurationModule()
  ) {
    self.achClientSessionService = achClientSessionService
    self.tokenizationService = tokenizationService
    self.settings = settings
    self.createPaymentServiceFactory = createPaymentServiceFactory
    self.apiConfigurationModule = apiConfigurationModule
  }

  func loadUserDetails() async throws -> AchUserDetailsResult {
    guard let decodedJWTToken = PrimerAPIConfigurationModule.decodedJWTToken,
      decodedJWTToken.isValid
    else {
      throw ACHHelpers.getInvalidTokenError()
    }

    let userDetails = achClientSessionService.getClientSessionUserDetails()

    return AchUserDetailsResult(
      firstName: userDetails.firstName,
      lastName: userDetails.lastName,
      emailAddress: userDetails.emailAddress
    )
  }

  func patchUserDetails(firstName: String, lastName: String, emailAddress: String) async throws {
    let params: [String: Any] = [
      "paymentMethodType": PrimerPaymentMethodType.stripeAch.rawValue
    ]

    let actions = [
      ClientSession.Action.selectPaymentMethodActionWithParameters(params),
      ClientSession.Action.setCustomerFirstName(firstName),
      ClientSession.Action.setCustomerLastName(lastName),
      ClientSession.Action.setCustomerEmailAddress(emailAddress)
    ]

    let updateRequest = ClientSessionUpdateRequest(actions: ClientSessionAction(actions: actions))
    try await achClientSessionService.patchClientSession(with: updateRequest)
  }

  func validate() async throws {
    let tokenizationService = try getOrCreateTokenizationService()
    try tokenizationService.validate()
  }

  func startPaymentAndGetStripeData() async throws -> CreatedPayment<AchStripeData> {
    let tokenizationService = try getOrCreateTokenizationService()
    let tokenData = try await tokenizationService.tokenize()

    guard let token = tokenData.token else {
      throw ACHHelpers.getInvalidTokenError()
    }

    // Tokenization ignores cancellation, so a run stopped while it was out must not create the payment.
    guard !Task.isCancelled else { throw PrimerError.cancelled(paymentMethodType: PrimerPaymentMethodType.stripeAch.rawValue) }
    let paymentService = createPaymentServiceFactory(PrimerPaymentMethodType.stripeAch.rawValue)

    let paymentRequest = Request.Body.Payment.Create(token: token)
    let paymentResponse = try await paymentService.createPayment(paymentRequest: paymentRequest)
    let checkoutData = PrimerCheckoutData(payment: PrimerCheckoutDataPayment(from: paymentResponse))
    return try await PaymentFailure.attaching(checkoutData) { try await stripeData(for: paymentResponse, checkoutData: checkoutData) }
  }

  private func stripeData(
    for paymentResponse: Response.Body.Payment,
    checkoutData: PrimerCheckoutData
  ) async throws -> CreatedPayment<AchStripeData> {
    // Without a required action the backend has finished the payment, so it ends here as in Drop-in.
    guard let requiredAction = paymentResponse.requiredAction else {
      return .completed(PaymentResult(
        paymentId: paymentResponse.id ?? "",
        status: PaymentStatus(from: paymentResponse.status),
        paymentMethodType: PrimerPaymentMethodType.stripeAch.rawValue
      ))
    }

    // The payment request cannot be cancelled, so a stopped run must not replace the token of the checkout that follows.
    guard !Task.isCancelled else { throw PrimerError.cancelled(paymentMethodType: PrimerPaymentMethodType.stripeAch.rawValue) }
    try await apiConfigurationModule.storeRequiredActionClientToken(requiredAction.clientToken)

    guard let decodedJWTToken = PrimerAPIConfigurationModule.decodedJWTToken else {
      throw ACHHelpers.getInvalidTokenError()
    }

    guard let stripeClientSecret = decodedJWTToken.stripeClientSecret else {
      let error = PrimerError.invalidValue(
        key: "decodedJWTToken.stripeClientSecret",
        value: nil,
        reason: "stripeClientSecret not found in requiredAction client token"
      )
      ErrorHandler.handle(error: error)
      throw error
    }

    guard let sdkCompleteUrlString = decodedJWTToken.sdkCompleteUrl,
          let sdkCompleteUrl = URL(string: sdkCompleteUrlString) else {
      let error = PrimerError.invalidValue(
        key: "decodedJWTToken.sdkCompleteUrl",
        value: decodedJWTToken.sdkCompleteUrl,
        reason: "sdkCompleteUrl not found or invalid in requiredAction client token"
      )
      ErrorHandler.handle(error: error)
      throw error
    }

    guard let paymentId = paymentResponse.id else {
      let error = PrimerError.invalidValue(
        key: "paymentResponse.id",
        value: nil,
        reason: "Payment ID not found in payment response"
      )
      ErrorHandler.handle(error: error)
      throw error
    }

    return .requiresAction(AchStripeData(
      stripeClientSecret: stripeClientSecret,
      sdkCompleteUrl: sdkCompleteUrl,
      paymentId: paymentId,
      decodedJWTToken: decodedJWTToken,
      paymentStatus: PaymentStatus(from: paymentResponse.status),
      checkoutData: checkoutData
    ))
  }

  func createBankCollector(
    firstName: String,
    lastName: String,
    emailAddress: String,
    clientSecret: String,
    delegate: AchBankCollectorDelegate
  ) async throws -> UIViewController {
    #if canImport(PrimerStripeSDK)
    guard let publishableKey = settings.paymentMethodOptions.stripeOptions?.publishableKey,
      !publishableKey.isEmpty
    else {
      throw ACHHelpers.getInvalidValueError(key: "stripeOptions.publishableKey")
    }

    let urlScheme = try settings.paymentMethodOptions.validUrlForUrlScheme().absoluteString

    bankCollectorDelegate = delegate

    let fullName = "\(firstName) \(lastName)"
    let stripeParams = PrimerStripeParams(
      publishableKey: publishableKey,
      clientSecret: clientSecret,
      returnUrl: urlScheme,
      fullName: fullName,
      emailAddress: emailAddress
    )

    return PrimerStripeCollectorViewController.getCollectorViewController(
      params: stripeParams,
      delegate: self
    )
    #else
    throw ACHHelpers.getMissingSDKError(sdk: "PrimerStripeSDK")
    #endif
  }

  func getMandateData() async throws -> AchMandateResult {
    guard let mandateData = settings.paymentMethodOptions.stripeOptions?.mandateData else {
      throw PrimerError.merchantError(
        message: "Required value for settings.paymentMethodOptions.stripeOptions?.mandateData was nil or empty."
      )
    }

    switch mandateData {
    case let .fullMandate(text):
      return AchMandateResult(fullMandateText: text, templateMandateText: nil)
    case let .templateMandate(merchantName):
      return AchMandateResult(fullMandateText: nil, templateMandateText: merchantName)
    }
  }

  func tokenize() async throws -> PrimerPaymentMethodTokenData {
    let tokenizationService = try getOrCreateTokenizationService()
    return try await tokenizationService.tokenize()
  }

  func createPayment(tokenData: PrimerPaymentMethodTokenData) async throws -> PaymentResult {
    guard let token = tokenData.token else {
      throw ACHHelpers.getInvalidTokenError()
    }

    let paymentService = createPaymentServiceFactory(PrimerPaymentMethodType.stripeAch.rawValue)

    let paymentRequest = Request.Body.Payment.Create(token: token)
    let paymentResponse = try await paymentService.createPayment(paymentRequest: paymentRequest)

    return PaymentResult(
      paymentId: paymentResponse.id ?? UUID().uuidString,
      status: PaymentStatus(from: paymentResponse.status),
      token: tokenData.token,
      amount: paymentResponse.amount,
      paymentMethodType: PrimerPaymentMethodType.stripeAch.rawValue
    )
  }

  func completePayment(stripeData: AchStripeData) async throws -> PaymentResult {
    let paymentService = createPaymentServiceFactory(PrimerPaymentMethodType.stripeAch.rawValue)

    // Create mandate timestamp in UTC format
    let timeZone = TimeZone(abbreviation: "UTC")
    let timeStamp = Date().toString(timeZone: timeZone)
    let completeBody = Request.Body.Payment.Complete(mandateSignatureTimestamp: timeStamp)

    try await paymentService.completePayment(
      clientToken: stripeData.decodedJWTToken,
      completeUrl: stripeData.sdkCompleteUrl,
      body: completeBody
    )

    return PaymentResult(
      paymentId: stripeData.paymentId,
      status: stripeData.paymentStatus,
      token: nil,
      amount: nil,
      paymentMethodType: PrimerPaymentMethodType.stripeAch.rawValue
    )
  }

  // MARK: - Private Helpers

  private func getOrCreateTokenizationService() throws -> ACHTokenizationService {
    if let achTokenizationService { return achTokenizationService }

    guard let paymentMethod = achPaymentMethod else {
      throw ACHHelpers.getInvalidValueError(key: "paymentMethod", value: nil)
    }

    let service = ACHTokenizationService(paymentMethod: paymentMethod, tokenizationService: tokenizationService)
    achTokenizationService = service
    return service
  }

}

// MARK: - PrimerStripeCollectorViewControllerDelegate

#if canImport(PrimerStripeSDK)
@available(iOS 15.0, *)
extension AchRepositoryImpl: PrimerStripeCollectorViewControllerDelegate {

  nonisolated func primerStripeCollected(_ stripeStatus: PrimerStripeStatus) {
    Task { @MainActor in
      guard let delegate = bankCollectorDelegate else {
        logger.warn(message: "ACH bank collector delegate was deallocated, Stripe event dropped: \(stripeStatus)")
        return
      }
      switch stripeStatus {
      case let .succeeded(paymentId):
        delegate.achBankCollectorDidSucceed(paymentId: paymentId)
      case .canceled:
        delegate.achBankCollectorDidCancel()
      case let .failed(error):
        let primerError = PrimerError.stripeError(
          key: error.errorId,
          message: error.errorDescription,
          diagnosticsId: error.diagnosticsId
        )
        delegate.achBankCollectorDidFail(error: primerError)
      @unknown default:
        let primerError = PrimerError.unknown(message: "Unknown Stripe status received")
        delegate.achBankCollectorDidFail(error: primerError)
      }
    }
  }
}
#endif
