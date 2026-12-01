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

  func formattedAmount(_ amount: Int) -> String? {
    currency.map { amount.toCurrencyString(currency: $0, locale: locale) }
  }

  func formattedOrderAmount(surcharge: Int? = nil) -> String? {
    guard let amount else { return nil }
    let order = apiConfiguration?.clientSession?.order
    let sessionSurcharge = order?.fees?.filter { $0.type == .surcharge }.reduce(0) { $0 + $1.amount } ?? 0
    return formattedAmount(order?.merchantAmount == nil ? amount - sessionSurcharge + (surcharge ?? 0) : amount)
  }

  /// `nil` under a merchant amount, as in the card form: that amount is what gets charged.
  /// `nil` for a backend-driven method too: its payment skips the select action that applies the fee.
  func surcharge(for method: PrimerHeadlessUniversalCheckout.VaultedPaymentMethod) -> Int? {
    let configs = apiConfiguration?.paymentMethods?.filter { $0.type == method.paymentMethodType } ?? []
    guard apiConfiguration?.clientSession?.order?.merchantAmount == nil, !configs.contains(where: \.isBackendDriven) else { return nil }
    let surcharge = if method.paymentMethodType == PrimerPaymentMethodType.paymentCard.rawValue {
      NetworkSurchargeExtractor.extractNetworkSurcharges(for: method.paymentMethodType, from: self)?[method.surchargeNetwork]
    } else {
      configs.first?.surcharge
    }
    return surcharge.flatMap { $0 > 0 ? $0 : nil }
  }
}

@available(iOS 15.0, *)
private extension PrimerHeadlessUniversalCheckout.VaultedPaymentMethod {
  /// The network the select action sends and the backend charges for, not the one the row shows.
  var surchargeNetwork: String {
    guard let network = paymentInstrumentData.binData?.network?.uppercased(), network != "UNKNOWN" else { return "OTHER" }
    return network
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
