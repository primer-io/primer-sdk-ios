//
//  BankSelectorRepositoryImpl.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
@_spi(PrimerInternal) import PrimerNetworking

@available(iOS 15.0, *)
final class BankSelectorRepositoryImpl: BankSelectorRepository {

  private let apiClient: PrimerAPIClientBanksProtocol

  init(apiClient: PrimerAPIClientBanksProtocol? = nil) {
    self.apiClient = apiClient ?? PrimerAPIConfigurationModule.apiClient ?? PrimerAPIClient()
  }

  func fetchBanks(paymentMethodType: String) async throws -> [BankSelectorBank] {
    guard let decodedJWTToken = PrimerAPIConfigurationModule.decodedJWTToken else {
      let error = PrimerError.invalidClientToken()
      ErrorHandler.handle(error: error)
      throw error
    }

    // The request takes the method's own config id, not its processor config id.
    guard let configId = PrimerAPIConfiguration.current?.paymentMethods?.first(where: { $0.type == paymentMethodType })?.id else {
      let error = PrimerError.invalidValue(
        key: "paymentMethodConfigId",
        reason: "Payment method configuration not found for \(paymentMethodType)"
      )
      ErrorHandler.handle(error: error)
      throw error
    }

    let response = try await apiClient.listAdyenBanks(
      clientToken: decodedJWTToken,
      request: Request.Body.Adyen.BanksList(
        paymentMethodConfigId: configId,
        parameters: BankTokenizationSessionRequestParameters(paymentMethod: "dotpay")
      )
    )
    return response.result.map {
      BankSelectorBank(id: $0.id, name: $0.name, iconUrl: $0.iconUrlStr.flatMap(URL.init(string:)))
    }
  }
}
