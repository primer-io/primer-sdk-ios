//
//  ProcessWebRedirectPaymentInteractor.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import UIKit

@available(iOS 15.0, *)
protocol ProcessWebRedirectPaymentInteractor {
  func execute(paymentMethodType: String, issuer: String?) async throws -> PaymentResult
}

@available(iOS 15.0, *)
extension ProcessWebRedirectPaymentInteractor {
  func execute(paymentMethodType: String) async throws -> PaymentResult {
    try await execute(paymentMethodType: paymentMethodType, issuer: nil)
  }
}

@available(iOS 15.0, *)
final class ProcessWebRedirectPaymentInteractorImpl: ProcessWebRedirectPaymentInteractor, LogReporter {

  // See: https://developer.vippsmobilepay.com/docs/knowledge-base/user-flow/#deep-link-flow
  // If changing these values, they must also be updated in `Info.plist` `LSApplicationQueriesSchemes` of the host app.
  #if DEBUG
  private static let adyenVippsDeeplinkUrl = "vippsmt://"
  #else
  private static let adyenVippsDeeplinkUrl = "vipps://"
  #endif

  private let repository: WebRedirectRepository
  private let clientSessionActionsFactory: () -> ClientSessionActionsProtocol
  private let deeplinkAbilityProvider: DeeplinkAbilityProviding
  private let analytics: CheckoutComponentsAnalyticsInteractorProtocol?

  init(
    repository: WebRedirectRepository,
    clientSessionActionsFactory: @escaping () -> ClientSessionActionsProtocol = { ClientSessionActionsModule() },
    deeplinkAbilityProvider: DeeplinkAbilityProviding = UIApplication.shared,
    analytics: CheckoutComponentsAnalyticsInteractorProtocol? = nil
  ) {
    self.repository = repository
    self.clientSessionActionsFactory = clientSessionActionsFactory
    self.deeplinkAbilityProvider = deeplinkAbilityProvider
    self.analytics = analytics
  }

  func execute(paymentMethodType: String, issuer: String?) async throws -> PaymentResult {
    do {
      logger.debug(message: "[WebRedirect] Starting payment for: \(paymentMethodType)")

      let clientSessionActions = clientSessionActionsFactory()
      try await clientSessionActions.selectPaymentMethodIfNeeded(paymentMethodType, cardNetwork: nil)

      try await handlePrimerWillCreatePaymentEvent(paymentMethodType: paymentMethodType)

      // Fail fast on a missing/invalid urlScheme before tokenizing, so a misconfigured redirect
      // doesn't fire a /payment-instruments call only to throw the same error afterwards.
      do {
        _ = try PrimerSettings.current.paymentMethodOptions.validSchemeForUrlScheme()
      } catch {
        await analytics?.trackRedirectReturnUrlNotConfigured(paymentMethodType)
        throw error
      }

      let sessionInfo = createSessionInfo(for: paymentMethodType, issuer: issuer)

      try stopIfCancelled(paymentMethodType)
      let payment: RedirectPayment
      switch try await repository.tokenize(paymentMethodType: paymentMethodType, sessionInfo: sessionInfo) {
      case let .requiresAction(redirect):
        payment = redirect
      case let .completed(result):
        return result
      }

      let result = try await PaymentFailure.attaching(payment.checkoutData) {
        try stopIfCancelled(paymentMethodType)
        await analytics?.trackRedirectToThirdParty(paymentMethodType, destination: payment.redirectUrl, paymentId: payment.paymentId)
        _ = try await repository.openWebAuthentication(
          paymentMethodType: paymentMethodType,
          url: payment.redirectUrl
        )
        // Opening another app returns at once, so that shopper is back only when the result arrives.
        let opensApp = !payment.redirectUrl.hasWebBasedScheme
        if !opensApp { await analytics?.trackReturned(paymentMethodType, paymentId: payment.paymentId) }

        try stopIfCancelled(paymentMethodType)
        let resumeToken = try await repository.pollForCompletion(statusUrl: payment.statusUrl)
        // A poll sent before the checkout closed does not resume the payment.
        try stopIfCancelled(paymentMethodType)
        if opensApp { await analytics?.trackReturned(paymentMethodType, paymentId: payment.paymentId) }

        return try await repository.resumePayment(
          paymentMethodType: paymentMethodType,
          resumeToken: resumeToken
        )
      }

      logger.debug(message: "[WebRedirect] Payment completed: \(result.status)")
      return result
    } catch {
      logger.error(message: "[WebRedirect] Payment failed: \(error)", error: error)
      throw error
    }
  }

  /// A closed checkout cancels the run, which stops before its next step, as the Drop-in checks between its steps.
  private func stopIfCancelled(_ paymentMethodType: String) throws {
    if Task.isCancelled { throw PrimerError.cancelled(paymentMethodType: paymentMethodType) }
  }

  private func createSessionInfo(for paymentMethodType: String, issuer: String?) -> WebRedirectSessionInfo {
    let localeCode = PrimerSettings.current.localeData.localeCode

    if paymentMethodType == PrimerPaymentMethodType.adyenVipps.rawValue {
      let vippsAppInstalled = isVippsAppInstalled()
      if !vippsAppInstalled {
        return WebRedirectSessionInfo(locale: localeCode, platform: "WEB")
      }
    }

    return WebRedirectSessionInfo(locale: localeCode, issuer: issuer)
  }

  private func isVippsAppInstalled() -> Bool {
    guard let url = URL(string: Self.adyenVippsDeeplinkUrl) else {
      return false
    }
    return deeplinkAbilityProvider.canOpenURL(url)
  }

  private func handlePrimerWillCreatePaymentEvent(paymentMethodType: String) async throws {
    guard PrimerInternal.shared.intent != .vault else { return }

    let checkoutPaymentMethodType = PrimerCheckoutPaymentMethodType(type: paymentMethodType)
    let checkoutPaymentMethodData = PrimerCheckoutPaymentMethodData(type: checkoutPaymentMethodType)

    let decision = await PrimerDelegateProxy.primerWillCreatePaymentWithData(checkoutPaymentMethodData)

    switch decision.type {
    case let .abort(errorMessage):
      throw PrimerError.merchantError(message: errorMessage ?? "Payment creation aborted")
    case .continue:
      return
    }
  }
}
