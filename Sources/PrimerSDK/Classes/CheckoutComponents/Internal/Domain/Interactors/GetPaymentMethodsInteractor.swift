//
//  GetPaymentMethodsInteractor.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation

protocol GetPaymentMethodsInteractor {
  func execute() async throws -> [InternalPaymentMethod]
  /// Whether the last `execute()` left Apple Pay out because the device cannot pay with it.
  var hidApplePay: Bool { get }
}

extension GetPaymentMethodsInteractor {
  var hidApplePay: Bool { false }
}

@available(iOS 15.0, *)
final class GetPaymentMethodsInteractorImpl: GetPaymentMethodsInteractor, LogReporter {

  private let repository: HeadlessRepository

  init(repository: HeadlessRepository) {
    self.repository = repository
  }

  func execute() async throws -> [InternalPaymentMethod] {
    let startTime = CFAbsoluteTimeGetCurrent()
    do {
      let paymentMethods = try await repository.getPaymentMethods()
      let duration = (CFAbsoluteTimeGetCurrent() - startTime) * 1000
      logger.info(
        message: "[PERF] Retrieved \(paymentMethods.count) payment methods in \(String(format: "%.0f", duration))ms"
      )
      return paymentMethods
    } catch {
      logger.error(message: "Failed to fetch payment methods: \(error)", error: error)
      throw error
    }
  }
}
