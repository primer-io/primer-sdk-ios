//
//  ProcessQRCodePaymentInteractor.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation

@available(iOS 15.0, *)
protocol ProcessQRCodePaymentInteractor {
  func startPayment() async throws -> CreatedPayment<QRCodePaymentData>
  /// - Parameter onPollingCompleted: Runs between the poll and the resume; throwing stops the resume.
  func pollAndComplete(statusUrl: URL, paymentId: String, onPollingCompleted: @MainActor () throws -> Void) async throws -> PaymentResult
  func cancelPolling()
}

@available(iOS 15.0, *)
final class ProcessQRCodePaymentInteractorImpl: ProcessQRCodePaymentInteractor, LogReporter {

  private let repository: QRCodeRepository
  private let paymentMethodType: String
  private let clientSessionActionsFactory: () -> ClientSessionActionsProtocol

  init(
    repository: QRCodeRepository,
    paymentMethodType: String,
    clientSessionActionsFactory: @escaping () -> ClientSessionActionsProtocol = { ClientSessionActionsModule() }
  ) {
    self.repository = repository
    self.paymentMethodType = paymentMethodType
    self.clientSessionActionsFactory = clientSessionActionsFactory
  }

  func startPayment() async throws -> CreatedPayment<QRCodePaymentData> {
    do {
      try await clientSessionActionsFactory().selectPaymentMethodIfNeeded(paymentMethodType, cardNetwork: nil)
      return try await repository.startPayment(paymentMethodType: paymentMethodType)
    } catch {
      logger.error(message: "QR code start payment failed: \(error)", error: error)
      throw error
    }
  }

  func pollAndComplete(statusUrl: URL, paymentId: String, onPollingCompleted: @MainActor () throws -> Void) async throws -> PaymentResult {
    do {
      let resumeToken = try await repository.pollForCompletion(statusUrl: statusUrl)
      try await onPollingCompleted()
      return try await repository.resumePayment(
        paymentId: paymentId,
        resumeToken: resumeToken,
        paymentMethodType: paymentMethodType
      )
    } catch {
      logger.error(message: "QR code poll/complete failed: \(error)", error: error)
      throw error
    }
  }

  func cancelPolling() {
    repository.cancelPolling(paymentMethodType: paymentMethodType)
  }
}
