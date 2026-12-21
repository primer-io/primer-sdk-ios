//
//  WebRedirectRepositoryImpl.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
@_spi(PrimerInternal) import PrimerNetworking
import UIKit

@available(iOS 15.0, *)
final class WebRedirectRepositoryImpl: WebRedirectRepository, LogReporter {

  // MARK: - Dependencies

  private let tokenizationService: TokenizationServiceProtocol
  private let webAuthService: WebAuthenticationService
  private let createPaymentService: CreateResumePaymentServiceProtocol
  private let apiConfigurationModule: PrimerAPIConfigurationModuleProtocol
  private let pollingModuleFactory: (URL) -> PollingModule
  private let settings: PrimerSettingsProtocol

  // MARK: - State

  /// Payment ID from tokenization, used during resume phase.
  /// Thread-safe because WebRedirectRepositoryImpl uses transient DI scope -
  /// each payment flow gets a fresh instance with no concurrent access.
  ///
  /// Flow: tokenize() sets this -> resumePayment() reads it (sequential, same instance)
  private var resumePaymentId: String?

  /// Current polling module, stored to support cancellation.
  /// Set when polling starts, cleared when polling completes or is cancelled.
  private var currentPollingModule: PollingModule?

  /// The wait for the bank page. A close ends it, because a cancelled web session may never call back.
  @MainActor private var webAuthenticationWait: CheckedContinuation<URL, Error>?

  // MARK: - Initialization

  init(
    paymentMethodType: String = "WEB_REDIRECT",
    tokenizationService: TokenizationServiceProtocol = TokenizationService(),
    webAuthService: WebAuthenticationService = DefaultWebAuthenticationService(),
    createPaymentServiceFactory: @escaping (String) -> CreateResumePaymentServiceProtocol = {
      CreateResumePaymentService(paymentMethodType: $0)
    },
    apiConfigurationModule: PrimerAPIConfigurationModuleProtocol = PrimerAPIConfigurationModule(),
    pollingModuleFactory: @escaping (URL) -> PollingModule = { PollingModule(url: $0) },
    settings: PrimerSettingsProtocol = PrimerSettings.current
  ) {
    self.tokenizationService = tokenizationService
    self.webAuthService = webAuthService
    createPaymentService = createPaymentServiceFactory(paymentMethodType)
    self.apiConfigurationModule = apiConfigurationModule
    self.pollingModuleFactory = pollingModuleFactory
    self.settings = settings
  }

  // MARK: - WebRedirectRepository Protocol

  func tokenize(
    paymentMethodType: String,
    sessionInfo: WebRedirectSessionInfo
  ) async throws -> CreatedPayment<RedirectPayment> {
    guard let paymentMethodConfig = PrimerAPIConfiguration.current?.paymentMethods?
      .first(where: { $0.type == paymentMethodType }),
      let configId = paymentMethodConfig.id
    else {
      let error = PrimerError.invalidValue(
        key: "paymentMethodType",
        value: paymentMethodType,
        reason: "Payment method not found in configuration or missing config ID"
      )
      ErrorHandler.handle(error: error)
      throw error
    }

    let paymentInstrument = OffSessionPaymentInstrument(
      paymentMethodConfigId: configId,
      paymentMethodType: paymentMethodType,
      sessionInfo: sessionInfo
    )

    let tokenData = try await tokenizationService.tokenize(
      requestBody: Request.Body.Tokenization(paymentInstrument: paymentInstrument)
    )

    guard let token = tokenData.token else {
      let error = PrimerError.invalidValue(key: "paymentMethodTokenData.token")
      ErrorHandler.handle(error: error)
      throw error
    }

    // A checkout closed while the details were tokenized gets no payment.
    guard !Task.isCancelled else { throw PrimerError.cancelled(paymentMethodType: paymentMethodType) }
    let paymentResponse = try await createPaymentService.createPayment(
      paymentRequest: Request.Body.Payment.Create(token: token)
    )

    resumePaymentId = paymentResponse.id
    let checkoutData = PrimerCheckoutData(payment: PrimerCheckoutDataPayment(from: paymentResponse))
    return try await PaymentFailure.attaching(checkoutData) {
      try await redirectPayment(for: paymentResponse, paymentMethodType: paymentMethodType, checkoutData: checkoutData)
    }
  }

  private func redirectPayment(
    for paymentResponse: Response.Body.Payment,
    paymentMethodType: String,
    checkoutData: PrimerCheckoutData
  ) async throws -> CreatedPayment<RedirectPayment> {
    // Without a required action the backend has finished the payment, so there is no redirect, as in Drop-in.
    guard let requiredAction = paymentResponse.requiredAction else {
      return .completed(PaymentResult(
        paymentId: paymentResponse.id ?? "",
        status: PaymentStatus(from: paymentResponse.status),
        amount: paymentResponse.amount,
        currencyCode: paymentResponse.currencyCode,
        paymentMethodType: paymentMethodType
      ))
    }

    // The create request answers after a close too, and its token must not replace the next checkout's.
    guard !Task.isCancelled else { throw PrimerError.cancelled(paymentMethodType: paymentMethodType) }
    try await apiConfigurationModule.storeRequiredActionClientToken(requiredAction.clientToken)

    guard let decodedJWTToken = PrimerAPIConfigurationModule.decodedJWTToken else {
      let error = PrimerError.invalidClientToken()
      ErrorHandler.handle(error: error)
      throw error
    }

    guard let redirectUrlStr = decodedJWTToken.redirectUrl,
      let redirectUrl = URL(string: redirectUrlStr),
      let statusUrlStr = decodedJWTToken.statusUrl,
      let statusUrl = URL(string: statusUrlStr)
    else {
      let error = PrimerError.invalidValue(
        key: "decodedJWTToken.redirectUrl/statusUrl",
        value: nil,
        reason: "Missing redirect or status URL in client token"
      )
      ErrorHandler.handle(error: error)
      throw error
    }

    return .requiresAction(
      RedirectPayment(redirectUrl: redirectUrl, statusUrl: statusUrl, paymentId: paymentResponse.id, checkoutData: checkoutData)
    )
  }

  func openWebAuthentication(paymentMethodType: String, url: URL) async throws -> URL {
    // A close during the awaits before this call must not open a page or an app for a payment that already exists.
    guard !Task.isCancelled else { throw PrimerError.cancelled(paymentMethodType: paymentMethodType) }
    guard url.hasWebBasedScheme else {
      try await openDeepLink(url: url)
      return url
    }

    let scheme = try settings.paymentMethodOptions.validSchemeForUrlScheme()
    return try await waitForWebAuthentication(paymentMethodType: paymentMethodType, url: url, scheme: scheme)
  }

  @MainActor
  private func waitForWebAuthentication(paymentMethodType: String, url: URL, scheme: String) async throws -> URL {
    try await withCheckedThrowingContinuation { continuation in
      webAuthenticationWait = continuation
      Task { [weak self, webAuthService] in
        do {
          let callback = try await webAuthService.connect(paymentMethodType: paymentMethodType, url: url, scheme: scheme)
          self?.endWebAuthenticationWait(with: .success(callback))
        } catch {
          self?.endWebAuthenticationWait(with: .failure(error))
        }
      }
    }
  }

  /// Resumes the wait once, whether the page or a close answers first.
  @MainActor
  private func endWebAuthenticationWait(with result: Result<URL, Error>) {
    webAuthenticationWait?.resume(with: result)
    webAuthenticationWait = nil
  }

  private func openDeepLink(url: URL) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      DispatchQueue.main.async {
        UIApplication.shared.open(url) { success in
          if success {
            continuation.resume()
          } else {
            let error = PrimerError.failedToRedirect(url: url.schemeAndHost)
            ErrorHandler.handle(error: error)
            continuation.resume(throwing: error)
          }
        }
      }
    }
  }

  func pollForCompletion(statusUrl: URL) async throws -> String {
    let pollingModule = pollingModuleFactory(statusUrl)
    currentPollingModule = pollingModule
    defer { currentPollingModule = nil }
    return try await pollingModule.start()
  }

  func cancelPolling(paymentMethodType: String) {
    let cancelled = PrimerError.cancelled(paymentMethodType: paymentMethodType)
    currentPollingModule?.cancel(withError: cancelled)
    // Closes the bank page too, so the shopper cannot approve a payment nobody waits for.
    Task { @MainActor [self] in
      webAuthService.session?.cancel()
      endWebAuthenticationWait(with: .failure(cancelled))
    }
  }

  func resumePayment(paymentMethodType: String, resumeToken: String) async throws -> PaymentResult {
    guard let paymentId = resumePaymentId else {
      let error = PrimerError.invalidValue(
        key: "resumePaymentId",
        value: nil,
        reason: "Resume payment ID not available. Tokenization must be called first."
      )
      ErrorHandler.handle(error: error)
      throw error
    }

    let paymentResponse = try await createPaymentService.resumePaymentWithPaymentId(
      paymentId,
      paymentResumeRequest: Request.Body.Payment.Resume(token: resumeToken)
    )

    return PaymentResult(
      paymentId: paymentResponse.id ?? "",
      status: PaymentStatus(from: paymentResponse.status),
      amount: paymentResponse.amount,
      currencyCode: paymentResponse.currencyCode,
      paymentMethodType: paymentMethodType
    )
  }
}
