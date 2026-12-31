//
//  AchRepository.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
@_spi(PrimerInternal) import PrimerNetworking
import UIKit

@available(iOS 15.0, *)
struct AchUserDetailsResult {
  let firstName: String
  let lastName: String
  let emailAddress: String
}

@available(iOS 15.0, *)
struct AchMandateResult {
  let fullMandateText: String?
  let templateMandateText: String?
}

@available(iOS 15.0, *)
struct AchStripeData {
  let stripeClientSecret: String
  let sdkCompleteUrl: URL
  let paymentId: String
  let decodedJWTToken: DecodedJWTToken
  /// The complete call returns no payment, so the created payment's status is the result.
  let paymentStatus: PaymentStatus
  var checkoutData: PrimerCheckoutData?
}

@available(iOS 15.0, *)
extension AchStripeData: CustomStringConvertible, CustomDebugStringConvertible {
  var description: String {
    "AchStripeData(stripeClientSecret: <redacted>, sdkCompleteUrl: \(sdkCompleteUrl), paymentId: \(paymentId), decodedJWTToken: <redacted>)"
  }

  var debugDescription: String { description }
}

@available(iOS 15.0, *)
@MainActor
protocol AchRepository {
  func loadUserDetails() async throws -> AchUserDetailsResult
  func patchUserDetails(firstName: String, lastName: String, emailAddress: String) async throws
  func validate() async throws
  func startPaymentAndGetStripeData() async throws -> CreatedPayment<AchStripeData>
  func createBankCollector(
    firstName: String,
    lastName: String,
    emailAddress: String,
    clientSecret: String,
    delegate: AchBankCollectorDelegate
  ) async throws -> UIViewController
  func getMandateData() async throws -> AchMandateResult
  func tokenize() async throws -> PrimerPaymentMethodTokenData
  func createPayment(tokenData: PrimerPaymentMethodTokenData) async throws -> PaymentResult
  func completePayment(stripeData: AchStripeData) async throws -> PaymentResult
}

@available(iOS 15.0, *)
@MainActor
protocol AchBankCollectorDelegate: AnyObject {
  func achBankCollectorDidSucceed(paymentId: String)
  func achBankCollectorDidCancel()
  func achBankCollectorDidFail(error: PrimerError)
}
