//
//  ConfigurationService.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation

@available(iOS 15.0, *)
protocol ConfigurationService {
  var apiConfiguration: PrimerAPIConfiguration? { get }
  var checkoutModules: [PrimerAPIConfiguration.CheckoutModule]? { get }
  var billingAddressOptions: PrimerAPIConfiguration.CheckoutModule.PostalCodeOptions? { get }
  var currency: Currency? { get }
  var amount: Int? { get }
  var captureVaultedCardCvv: Bool { get }
  /// The locale every printed amount is formatted in.
  var locale: Locale { get }
}

@available(iOS 15.0, *)
extension ConfigurationService {
  /// Merchant-facing read model of the current client session.
  ///
  /// A protocol extension rather than a requirement, so the mapping is exercised for real in tests
  /// instead of being stubbed out by `MockConfigurationService`.
  var clientSession: PrimerClientSession? {
    apiConfiguration.map(PrimerClientSession.init(from:))
  }

  /// Only an explicit `false` in the dashboard turns the name off, the same rule the payment validator applies.
  var isCardholderNameEnabled: Bool {
    let options = checkoutModules?.first { $0.type == "CARD_INFORMATION" }?.options
      as? PrimerAPIConfiguration.CheckoutModule.CardInformationOptions
    return options?.cardHolderName != false
  }

  func formattedAmount(_ amount: Int) -> String? {
    currency.map { amount.toCurrencyString(currency: $0, locale: locale) }
  }

  func formattedOrderAmount(surcharge: Int? = nil) -> String? {
    guard let amount else { return nil }
    let order = apiConfiguration?.clientSession?.order
    let sessionSurcharge = order?.fees?.filter { $0.type == .surcharge }.reduce(0) { $0 + $1.amount } ?? 0
    return formattedAmount(order?.merchantAmount == nil ? amount - sessionSurcharge + (surcharge ?? 0) : amount)
  }
}

@available(iOS 15.0, *)
final class DefaultConfigurationService: ConfigurationService {
  private let settings: PrimerSettings

  init(settings: PrimerSettings = PrimerSettings.current) {
    self.settings = settings
  }

  var apiConfiguration: PrimerAPIConfiguration? {
    PrimerAPIConfigurationModule.apiConfiguration
  }

  var locale: Locale { settings.localeData.locale }

  var checkoutModules: [PrimerAPIConfiguration.CheckoutModule]? {
    apiConfiguration?.checkoutModules
  }

  var billingAddressOptions: PrimerAPIConfiguration.CheckoutModule.PostalCodeOptions? {
    checkoutModules?
      .first(where: { $0.type == "BILLING_ADDRESS" })?
      .options as? PrimerAPIConfiguration.CheckoutModule.PostalCodeOptions
  }

  var currency: Currency? {
    apiConfiguration?.clientSession?.order?.currencyCode
  }

  var amount: Int? {
    apiConfiguration?.clientSession?.order?.merchantAmount
      ?? apiConfiguration?.clientSession?.order?.totalOrderAmount
  }

  var captureVaultedCardCvv: Bool {
    let cardPaymentMethod = apiConfiguration?.paymentMethods?
      .first { $0.type == PrimerPaymentMethodType.paymentCard.rawValue }
    return (cardPaymentMethod?.options as? CardOptions)?.captureVaultedCardCvv == true
  }
}
