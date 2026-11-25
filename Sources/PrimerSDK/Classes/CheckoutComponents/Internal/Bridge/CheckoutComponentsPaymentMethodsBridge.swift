//
//  CheckoutComponentsPaymentMethodsBridge.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation

/// Bridge to connect CheckoutComponents to the existing SDK payment methods
@available(iOS 15.0, *)
final class CheckoutComponentsPaymentMethodsBridge: GetPaymentMethodsInteractor, LogReporter {

  private let configurationService: ConfigurationService
  private let canPayWithApplePay: () -> Bool
  private(set) var hidApplePay = false

  init(
    configurationService: ConfigurationService,
    canPayWithApplePay: @escaping () -> Bool = { ApplePayUtils.canMakeApplePayPayments() }
  ) {
    self.configurationService = configurationService
    self.canPayWithApplePay = canPayWithApplePay
  }

  func execute() async throws -> [InternalPaymentMethod] {
    logger.info(message: "[PaymentMethodsBridge] Starting payment methods bridge...")

    guard let configuration = configurationService.apiConfiguration else {
      logger.error(message: "[PaymentMethodsBridge] No configuration available")
      throw PrimerError.missingPrimerConfiguration()
    }

    logger.info(message: "[PaymentMethodsBridge] Configuration found")

    guard let paymentMethods = configuration.paymentMethods, !paymentMethods.isEmpty else {
      logger.error(message: "[PaymentMethodsBridge] No payment methods in configuration")
      throw PrimerError.misconfiguredPaymentMethods()
    }

    logger.info(
      message:
        "[PaymentMethodsBridge] Found \(paymentMethods.count) payment methods in configuration")

    // Filter payment methods based on CheckoutComponents support (only show implemented payment methods)
    let filteredMethods = await filterPaymentMethodsBySupport(paymentMethods)
    logger.info(
      message:
        "[PaymentMethodsBridge] Filtered to \(filteredMethods.count) payment methods based on CheckoutComponents support"
    )

    let convertedMethods = filteredMethods.map { primerMethod -> InternalPaymentMethod in
      let type = primerMethod.type

      logger.debug(message: "[PaymentMethodsBridge] Converting payment method: \(type)")

      let networkSurcharges = NetworkSurchargeExtractor.extractNetworkSurcharges(
        for: type, from: configurationService)

      let displayButton = primerMethod.displayMetadata?.button
      let backgroundColor = displayButton?.backgroundColor?.uiColor
      let textColor = displayButton?.textColor?.uiColor
      let borderColor = displayButton?.borderColor?.uiColor
      let borderWidth = displayButton?.borderWidth?.resolvedValue
      let cornerRadius = displayButton?.cornerRadius.map(CGFloat.init)
      let buttonText = displayButton?.text

      return InternalPaymentMethod(
        id: type,
        type: type,
        name: primerMethod.name,
        icon: primerMethod.logo,
        configId: primerMethod.processorConfigId,
        isEnabled: true,
        supportedCurrencies: nil,
        requiredInputElements: NetworkSurchargeExtractor.getRequiredInputElements(for: type),
        surcharge: primerMethod.surcharge,
        hasUnknownSurcharge: primerMethod.hasUnknownSurcharge,
        networkSurcharges: networkSurcharges,
        backgroundColor: backgroundColor,
        buttonText: buttonText,
        textColor: textColor,
        borderColor: borderColor,
        borderWidth: borderWidth,
        cornerRadius: cornerRadius,
        logoVariants: primerMethod.baseLogoImage,
        backgroundColorVariants: displayButton?.backgroundColor,
        textColorVariants: displayButton?.textColor
      )
    }

    logger.info(
      message:
        "[PaymentMethodsBridge] Successfully converted \(convertedMethods.count) payment methods")

    for (index, method) in convertedMethods.enumerated() {
      logger.debug(
        message: "[PaymentMethodsBridge] Method \(index + 1): \(method.type) - \(method.name)")
    }

    return convertedMethods
  }

  private func withoutUnusableApplePay(_ methods: [PrimerPaymentMethod]) -> [PrimerPaymentMethod] {
    let others = methods.filter { $0.type != PrimerPaymentMethodType.applePay.rawValue }
    // Alone it stays, so its screen tells the shopper why rather than the checkout failing.
    hidApplePay = others.count < methods.count && !others.isEmpty && !canPayWithApplePay()
    guard hidApplePay else { return methods }
    logger.debug(message: "[PaymentMethodsBridge] Filtering out APPLE_PAY: the device cannot pay with it")
    return others
  }

  private func filterPaymentMethodsBySupport(_ paymentMethods: [PrimerPaymentMethod]) async
    -> [PrimerPaymentMethod] {
      let registeredTypes = Set(await PaymentMethodRegistry.shared.registeredTypes)

      logger.debug(message: "[PaymentMethodsBridge] Registered payment method types: \(registeredTypes)")
      OptionalSDKModule.missingWarnings(for: paymentMethods.map(\.type)).forEach { logger.warn(message: $0) }

      let filtered = paymentMethods.filter { method in
        let isRegistered = registeredTypes.contains(method.type)
        if !isRegistered {
          logger.debug(message: "[PaymentMethodsBridge] Filtering out unregistered payment method: \(method.type)")
        }
        return isRegistered && canPresent(method)
      }

      logger.debug(
        message:
          "[PaymentMethodsBridge] Filtered \(paymentMethods.count) payment methods to \(filtered.count) registered types"
      )

      return withoutUnusableApplePay(filtered)
  }

  private func canPresent(_ method: PrimerPaymentMethod) -> Bool {
    guard method.type == IPay88PaymentMethod.paymentMethodType else { return true }
    let missing = IPay88PaymentMethod.missingValues(
      for: method, in: configurationService.apiConfiguration?.clientSession, amount: configurationService.amount)
    guard !missing.isEmpty else { return true }
    logger.warn(message: """
    \(method.type) configuration has been found, but it cannot be presented. \
    Missing or invalid values: \(missing.joined(separator: ", ")).
    """)
    return false
  }
}
