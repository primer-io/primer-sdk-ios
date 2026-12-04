//
//  ProcessFormRedirectPaymentInteractor.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation

@available(iOS 15.0, *)
protocol ProcessFormRedirectPaymentInteractor {

  /// - Parameter onPollingStarted: Invoked when polling begins, signaling the user needs to complete payment in an external app
  /// - Parameter onPollingCompleted: Awaited when polling ends, before the payment resumes. A throw ends the payment without the resume.
  func execute(
    paymentMethodType: String,
    sessionInfo: any OffSessionPaymentSessionInfo,
    onPollingStarted: (() -> Void)?,
    onPollingCompleted: (@MainActor () async throws -> Void)?
  ) async throws -> PaymentResult

  func cancelPolling(paymentMethodType: String)
}

@available(iOS 15.0, *)
final class ProcessFormRedirectPaymentInteractorImpl: ProcessFormRedirectPaymentInteractor, LogReporter {

  private let formRedirectRepository: FormRedirectRepository
  private let clientSessionActionsFactory: () -> ClientSessionActionsProtocol

  init(
    formRedirectRepository: FormRedirectRepository,
    clientSessionActionsFactory: @escaping () -> ClientSessionActionsProtocol = { ClientSessionActionsModule() }
  ) {
    self.formRedirectRepository = formRedirectRepository
    self.clientSessionActionsFactory = clientSessionActionsFactory
  }

  func execute(
    paymentMethodType: String,
    sessionInfo: any OffSessionPaymentSessionInfo,
    onPollingStarted: (() -> Void)? = nil,
    onPollingCompleted: (@MainActor () async throws -> Void)? = nil
  ) async throws -> PaymentResult {
    logger.debug(message: "Executing form redirect payment for \(paymentMethodType)")

    // A checkout closed before the payment exists gets none.
    try stopIfCancelled(paymentMethodType)
    try await clientSessionActionsFactory().selectPaymentMethodIfNeeded(paymentMethodType, cardNetwork: nil)
    try stopIfCancelled(paymentMethodType)

    let tokenizationResponse = try await formRedirectRepository.tokenize(
      paymentMethodType: paymentMethodType,
      sessionInfo: sessionInfo
    )

    guard let token = tokenizationResponse.tokenData.token else {
      let error = PrimerError.invalidValue(key: "token", reason: "Missing token from tokenization")
      ErrorHandler.handle(error: error)
      throw error
    }

    logger.debug(message: "Tokenization completed for \(paymentMethodType)")

    try stopIfCancelled(paymentMethodType)
    var paymentResponse = try await formRedirectRepository.createPayment(
      token: token,
      paymentMethodType: paymentMethodType
    )

    logger.debug(message: "Payment created with status: \(paymentResponse.status.rawValue)")

    // CreateResumePaymentService has already thrown for every status the backend did not allow.
    switch paymentResponse.status {
    case .pending:
      paymentResponse = try await PaymentFailure.attaching(paymentResponse.checkoutData) { [paymentResponse] in
        guard let statusUrl = paymentResponse.statusUrl else {
          let error = PrimerError.invalidValue(key: "statusUrl", reason: "Missing status URL for pending payment - cannot start polling")
          ErrorHandler.handle(error: error)
          throw error
        }
        // A checkout closed while the payment was created does not wait for the bank app.
        guard !Task.isCancelled else { throw PrimerError.cancelled(paymentMethodType: paymentMethodType) }
        onPollingStarted?()

        logger.debug(message: "Polling for payment completion at \(statusUrl.absoluteString)")
        let resumeToken = try await formRedirectRepository.pollForCompletion(statusUrl: statusUrl)
        logger.debug(message: "Polling completed for \(paymentMethodType)")
        try await onPollingCompleted?()

        return try await formRedirectRepository.resumePayment(
          paymentId: paymentResponse.paymentId,
          resumeToken: resumeToken,
          paymentMethodType: paymentMethodType
        )
      }
      logger.debug(message: "Payment resumed with status: \(paymentResponse.status.rawValue)")

    case .success, .failed:
      break
    }

    return PaymentResult(
      paymentId: paymentResponse.paymentId,
      status: PaymentStatus(from: paymentResponse.status),
      token: token,
      paymentMethodType: paymentMethodType
    )
  }

  func cancelPolling(paymentMethodType: String) {
    let error = PrimerError.cancelled(paymentMethodType: paymentMethodType)
    formRedirectRepository.cancelPolling(error: error)
  }

  private func stopIfCancelled(_ paymentMethodType: String) throws {
    if Task.isCancelled { throw PrimerError.cancelled(paymentMethodType: paymentMethodType) }
  }
}
