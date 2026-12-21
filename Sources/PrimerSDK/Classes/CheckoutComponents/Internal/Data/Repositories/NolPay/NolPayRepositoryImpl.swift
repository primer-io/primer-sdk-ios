//
//  NolPayRepositoryImpl.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
@_spi(PrimerInternal) import PrimerNetworking
import UIKit

@available(iOS 15.0, *)
final class NolPayRepositoryImpl: NolPayRepository, LogReporter {

    private static let paymentMethodType = PrimerPaymentMethodType.nolPay.rawValue
    private static let redirectionIntent = "NOL_PAY_REDIRECTION"

    private let createPaymentService: CreateResumePaymentServiceProtocol
    private let client: NolPayClient?
    private let apiClient: PrimerAPIClientProtocol
    private let tokenizationService: TokenizationServiceProtocol
    private let apiConfigurationModule: PrimerAPIConfigurationModuleProtocol
    private let clientSessionActionsFactory: () -> ClientSessionActionsProtocol
    private let pollingModuleFactory: (URL) -> PollingModule
    private var pollingModule: PollingModule?

    var isNFCAvailable: Bool { client?.isNFCAvailable ?? false }

    init(
        client: NolPayClient?,
        apiClient: PrimerAPIClientProtocol = PrimerAPIClient(),
        tokenizationService: TokenizationServiceProtocol = TokenizationService(),
        createPaymentService: CreateResumePaymentServiceProtocol = CreateResumePaymentService(
            paymentMethodType: PrimerPaymentMethodType.nolPay.rawValue
        ),
        apiConfigurationModule: PrimerAPIConfigurationModuleProtocol = PrimerAPIConfigurationModule(),
        clientSessionActionsFactory: @escaping () -> ClientSessionActionsProtocol = { ClientSessionActionsModule() },
        pollingModuleFactory: @escaping (URL) -> PollingModule = { PollingModule(url: $0) }
    ) {
        self.client = client
        self.apiClient = apiClient
        self.tokenizationService = tokenizationService
        self.createPaymentService = createPaymentService
        self.apiConfigurationModule = apiConfigurationModule
        self.clientSessionActionsFactory = clientSessionActionsFactory
        self.pollingModuleFactory = pollingModuleFactory
    }

    func validatePhoneNumber(_ phoneNumber: String) async throws -> NolPayPhoneNumber? {
        let response = try await apiClient.getPhoneMetadata(
            clientToken: try clientToken(),
            paymentRequestBody: Request.Body.PhoneMetadata.PhoneMetadataDataRequest(phoneNumber: phoneNumber)
        )
        guard response.isValid, let countryCode = response.countryCode, let nationalNumber = response.nationalNumber else { return nil }
        return NolPayPhoneNumber(countryCode: countryCode, nationalNumber: nationalNumber)
    }

    func linkedCards(for phoneNumber: NolPayPhoneNumber) async throws -> [String] {
        try await sdk().linkedCards(mobileNumber: phoneNumber.nationalNumber, countryCode: phoneNumber.countryCode)
    }

    func startLinking(for phoneNumber: NolPayPhoneNumber) async throws -> String {
        let sdk = try sdk()
        let linkToken = try await sdk.linkToken(for: sdk.scanCard())
        try await sdk.sendLinkOTP(mobileNumber: phoneNumber.nationalNumber, countryCode: phoneNumber.countryCode, linkToken: linkToken)
        return linkToken
    }

    func linkCard(otp: String, linkToken: String) async throws {
        try await sdk().linkCard(otp: otp, linkToken: linkToken)
    }

    func createPayment(cardNumber: String, phoneNumber: NolPayPhoneNumber) async throws -> NolPayPayment {
        guard let configId = PrimerAPIConfigurationModule.apiConfiguration?.paymentMethods?
            .first(where: { $0.type == Self.paymentMethodType })?.id
        else { throw handled(primerError: .invalidValue(key: "configuration.id")) }

        try await clientSessionActionsFactory().selectPaymentMethodIfNeeded(Self.paymentMethodType, cardNetwork: nil)
        let sessionInfo = await NolPaySessionInfo(
            platform: "IOS",
            mobileCountryCode: phoneNumber.countryCode,
            mobileNumber: phoneNumber.nationalNumber,
            nolPayCardNumber: cardNumber,
            phoneVendor: "Apple",
            phoneModel: UIDevice.modelIdentifier ?? "iPhone"
        )
        let tokenData = try await tokenizationService.tokenize(
            requestBody: Request.Body.Tokenization(
                paymentInstrument: OffSessionPaymentInstrument(
                    paymentMethodConfigId: configId,
                    paymentMethodType: Self.paymentMethodType,
                    sessionInfo: sessionInfo
                )
            )
        )
        guard let token = tokenData.token else { throw handled(primerError: .invalidValue(key: "paymentMethodTokenData.token")) }
        try checkNotCancelled()

        let paymentResponse = try await createPaymentService.createPayment(paymentRequest: Request.Body.Payment.Create(token: token))
        let checkoutData = PrimerCheckoutData(payment: PrimerCheckoutDataPayment(from: paymentResponse))
        return try await PaymentFailure.attaching(checkoutData) { try await payment(for: paymentResponse, checkoutData: checkoutData) }
    }

    func requestPayment(_ payment: NolPayPayment, cardNumber: String) async throws {
        try checkNotCancelled()
        try await sdk().requestPayment(cardNumber: cardNumber, transactionNo: payment.transactionNo)
    }

    func completePayment(_ payment: NolPayPayment) async throws -> PaymentResult {
        // Reports the tap to the backend, as the legacy flow does, before the outcome is polled.
        _ = try await apiClient.genericAPICall(clientToken: try clientToken(), url: payment.redirectUrl)
        try checkNotCancelled()
        let polling = pollingModuleFactory(payment.statusUrl)
        pollingModule = polling
        defer { pollingModule = nil }
        let resumeToken = try await polling.start()

        let paymentResponse = try await createPaymentService.resumePaymentWithPaymentId(
            payment.paymentId,
            paymentResumeRequest: Request.Body.Payment.Resume(token: resumeToken)
        )
        return PaymentResult(
            paymentId: paymentResponse.id ?? payment.paymentId,
            status: PaymentStatus(from: paymentResponse.status),
            amount: paymentResponse.amount,
            currencyCode: paymentResponse.currencyCode,
            paymentMethodType: Self.paymentMethodType
        )
    }

    func cancelPolling() {
        pollingModule?.cancel(withError: .cancelled(paymentMethodType: Self.paymentMethodType))
        pollingModule = nil
    }

    private func payment(for paymentResponse: Response.Body.Payment, checkoutData: PrimerCheckoutData) async throws -> NolPayPayment {
        guard let paymentId = paymentResponse.id else { throw handled(primerError: .invalidValue(key: "payment.id")) }
        guard let requiredAction = paymentResponse.requiredAction else {
            throw handled(primerError: .invalidValue(key: "paymentResponse.requiredAction"))
        }
        // A closed checkout must not replace the token of the one that follows it.
        try checkNotCancelled()
        try await apiConfigurationModule.storeRequiredActionClientToken(requiredAction.clientToken)

        guard let token = PrimerAPIConfigurationModule.decodedJWTToken,
              token.intent?.contains(Self.redirectionIntent) == true,
              let transactionNo = token.nolPayTransactionNo,
              let redirectUrl = token.redirectUrl.flatMap(URL.init(string:)),
              let statusUrl = token.statusUrl.flatMap(URL.init(string:))
        else { throw handled(primerError: .invalidClientToken()) }

        return NolPayPayment(
            paymentId: paymentId,
            transactionNo: transactionNo,
            redirectUrl: redirectUrl,
            statusUrl: statusUrl,
            checkoutData: checkoutData
        )
    }

    private func sdk() throws -> NolPayClient {
        guard let client else {
            throw handled(primerError: .missingSDK(paymentMethodType: Self.paymentMethodType, sdkName: "PrimerNolPaySDK"))
        }
        return client
    }

    private func clientToken() throws -> DecodedJWTToken {
        guard let token = PrimerAPIConfigurationModule.decodedJWTToken else { throw handled(primerError: .invalidClientToken()) }
        return token
    }

    // A closed checkout cancels the task that pays, so nothing new starts for a shopper who left.
    private func checkNotCancelled() throws {
        guard !Task.isCancelled else { throw PrimerError.cancelled(paymentMethodType: Self.paymentMethodType) }
    }
}
