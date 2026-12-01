//
//  RetailOutletsRepositoryImpl.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation

/// Pays through the headless raw-data retail path, which fetches the outlets and builds the voucher.
@available(iOS 15.0, *)
@MainActor
final class RetailOutletsRepositoryImpl: RetailOutletsRepository {

  private let paymentMethodType = PrimerPaymentMethodType.xenditRetailOutlets.rawValue
  private let rawDataManagerFactory: RawDataManagerFactoryProtocol
  private let clientSessionActionsFactory: () -> ClientSessionActionsProtocol

  // The voucher step names the outlet from the list its own manager fetched.
  private var unusedManager: RawDataManagerProtocol?
  // The headless delegates are weak, so the handler lives here until the payment ends.
  private var paymentHandler: PaymentCompletionHandler?

  init(
    rawDataManagerFactory: RawDataManagerFactoryProtocol = DefaultRawDataManagerFactory(),
    clientSessionActionsFactory: @escaping () -> ClientSessionActionsProtocol = { ClientSessionActionsModule() }
  ) {
    self.rawDataManagerFactory = rawDataManagerFactory
    self.clientSessionActionsFactory = clientSessionActionsFactory
  }

  func fetchOutlets() async throws -> [RetailOutlet] {
    let (manager, outlets) = try await makeConfiguredManager()
    unusedManager = manager
    return outlets
  }

  func pay(outletId: String) async throws -> PaymentResult {
    let manager = try await takeUnusedManager()
    // The factory turns off the core's own select, so the session learns the method here.
    try await clientSessionActionsFactory().selectPaymentMethodIfNeeded(paymentMethodType, cardNetwork: nil)

    return try await withCheckedThrowingContinuation { continuation in
      let oneShot = OneShotContinuation(continuation)
      let handler = PaymentCompletionHandler(paymentMethodType: paymentMethodType) { [weak self] result in
        self?.paymentHandler = nil
        oneShot.resume(with: result)
      }
      paymentHandler = handler
      PrimerHeadlessUniversalCheckout.current.delegate = handler
      manager.delegate = handler
      manager.rawData = PrimerRetailerData(id: outletId)
      manager.submit()
    }
  }

  /// A manager pays once: after a submit it has no delegate and still holds that attempt's payment.
  private func takeUnusedManager() async throws -> RawDataManagerProtocol {
    if let unusedManager {
      self.unusedManager = nil
      return unusedManager
    }
    return try await makeConfiguredManager().manager
  }

  private func makeConfiguredManager() async throws -> (manager: RawDataManagerProtocol, outlets: [RetailOutlet]) {
    let manager = try rawDataManagerFactory.createRawDataManager(paymentMethodType: paymentMethodType, delegate: nil)
    let data: PrimerInitializationData? = try await withCheckedThrowingContinuation { continuation in
      manager.configure { data, error in
        continuation.resume(with: error.map { .failure($0) } ?? .success(data))
      }
    }
    let outlets = (data as? RetailOutletsList)?.result.map {
      RetailOutlet(id: $0.id, name: $0.name, iconUrl: $0.iconUrl, isDisabled: $0.disabled)
    } ?? []
    return (manager, outlets)
  }
}
