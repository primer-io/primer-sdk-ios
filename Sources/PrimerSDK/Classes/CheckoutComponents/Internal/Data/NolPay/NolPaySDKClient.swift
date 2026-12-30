//
//  NolPaySDKClient.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

#if canImport(PrimerNolPaySDK)
    import CoreNFC
    @_spi(PrimerInternal) import PrimerFoundation
    @_spi(PrimerInternal) import PrimerNetworking
    import PrimerNolPaySDK
    import UIKit
#endif

@available(iOS 15.0, *)
extension NolPayPaymentMethod {
    /// `nil` when the app does not link PrimerNolPaySDK.
    static func makeClient() -> NolPayClient? {
        #if canImport(PrimerNolPaySDK)
            NolPaySDKClient()
        #else
            nil
        #endif
    }
}

#if canImport(PrimerNolPaySDK)
    typealias NolPaySDKFactory = (_ appId: String, _ isSandbox: Bool, _ appSecretHandler: @escaping (String, String) async throws -> String)
        -> PrimerNolPayProtocol

    @available(iOS 15.0, *)
    final class NolPaySDKClient: NolPayClient {

        private let apiClient: PrimerAPIClientProtocol
        private let makeSDK: NolPaySDKFactory
        private var sdk: PrimerNolPayProtocol?

        var isNFCAvailable: Bool { NFCTagReaderSession.readingAvailable }

        init(
            apiClient: PrimerAPIClientProtocol = PrimerAPIClient(),
            makeSDK: @escaping NolPaySDKFactory = { appId, isSandbox, appSecretHandler in
                #if DEBUG
                    let isDebug = PrimerLogging.shared.logger.logLevel == .debug
                #else
                    let isDebug = false
                #endif
                return PrimerNolPay(appId: appId, isDebug: isDebug, isSandbox: isSandbox, appSecretHandler: appSecretHandler)
            }
        ) {
            self.apiClient = apiClient
            self.makeSDK = makeSDK
        }

        func linkedCards(mobileNumber: String, countryCode: String) async throws -> [String] {
            let cards = try await call { sdk, done in
                sdk.getAvailableCards(for: mobileNumber, with: countryCode, completion: done)
            }
            return cards.map(\.cardNumber)
        }

        func scanCard() async throws -> String {
            try await call { sdk, done in sdk.scanNFCCard(completion: done) }
        }

        func linkToken(for cardNumber: String) async throws -> String {
            try await call { sdk, done in sdk.makeLinkingToken(for: cardNumber, completion: done) }
        }

        func sendLinkOTP(mobileNumber: String, countryCode: String, linkToken: String) async throws {
            try await confirm("Sending the linking code failed") { sdk, done in
                sdk.sendLinkOTP(to: mobileNumber, with: countryCode, and: linkToken, completion: done)
            }
        }

        func linkCard(otp: String, linkToken: String) async throws {
            try await confirm("Linking the card failed") { sdk, done in sdk.linkCard(for: otp, and: linkToken, completion: done) }
        }

        func requestPayment(cardNumber: String, transactionNo: String) async throws {
            try await confirm("The payment request failed") { sdk, done in
                sdk.requestPayment(for: cardNumber, and: transactionNo, completion: done)
            }
        }

        private func confirm(
            _ failure: String,
            _ body: (PrimerNolPayProtocol, @escaping (Result<Bool, PrimerNolPayError>) -> Void) -> Void
        ) async throws {
            guard try await call(body) else { throw handled(primerError: .nolError(code: "unknown", message: failure)) }
        }

        private func call<T>(_ body: (PrimerNolPayProtocol, @escaping (Result<T, PrimerNolPayError>) -> Void) -> Void) async throws -> T {
            let sdk = try nolPay()
            return try await withCheckedThrowingContinuation { continuation in
                body(sdk) { result in
                    continuation.resume(with: result.mapError { handled(primerError: .nolError(code: $0.errorCode, message: $0.description)) })
                }
            }
        }

        /// One SDK for the session, made on first use, as the legacy components each made their own.
        private func nolPay() throws -> PrimerNolPayProtocol {
            if let sdk { return sdk }
            guard let appId = (PrimerAPIConfiguration.current?.paymentMethods?
                .first { $0.type == NolPayPaymentMethod.paymentMethodType }?.options as? MerchantOptions)?.appId
            else { throw handled(primerError: .invalidValue(key: "nolPayAppId")) }
            guard let clientToken = PrimerAPIConfigurationModule.decodedJWTToken else { throw handled(primerError: .invalidClientToken()) }

            let sdk = makeSDK(appId, clientToken.env != "PRODUCTION") { [apiClient] sdkId, deviceId in
                let body = await Request.Body.NolPay.NolPaySecretDataRequest(
                    nolSdkId: deviceId,
                    nolAppId: sdkId,
                    phoneVendor: "Apple",
                    phoneModel: UIDevice.modelIdentifier ?? "iPhone"
                )
                return try await apiClient.fetchNolSdkSecret(clientToken: clientToken, paymentRequestBody: body).sdkSecret
            }
            self.sdk = sdk
            return sdk
        }
    }
#endif
