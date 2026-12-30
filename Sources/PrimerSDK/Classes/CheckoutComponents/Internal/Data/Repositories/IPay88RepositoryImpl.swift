//
//  IPay88RepositoryImpl.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
@_spi(PrimerInternal) import PrimerNetworking
import UIKit

@available(iOS 15.0, *)
final class IPay88RepositoryImpl: IPay88Repository, LogReporter {

    private static let paymentMethodType = PrimerPaymentMethodType.iPay88Card.rawValue
    private static let redirectionIntent = "IPAY88_CARD_REDIRECTION"
    private static let recurringActionType = "BT"

    private let presenter: IPay88Presenting?
    private let tokenizationService: TokenizationServiceProtocol
    private let createPaymentService: CreateResumePaymentServiceProtocol
    private let apiConfigurationModule: PrimerAPIConfigurationModuleProtocol
    private let pollingModuleFactory: (URL) -> PollingModule
    private var resumePaymentId: String?
    private var pollingModule: PollingModule?
    private var isCancelled = false

    private let amountFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.decimalSeparator = "."
        formatter.groupingSeparator = ","
        formatter.maximumFractionDigits = 2
        formatter.minimumFractionDigits = 2
        return formatter
    }()

    init(
        presenter: IPay88Presenting?,
        tokenizationService: TokenizationServiceProtocol = TokenizationService(),
        createPaymentService: CreateResumePaymentServiceProtocol = CreateResumePaymentService(
            paymentMethodType: PrimerPaymentMethodType.iPay88Card.rawValue
        ),
        apiConfigurationModule: PrimerAPIConfigurationModuleProtocol = PrimerAPIConfigurationModule(),
        pollingModuleFactory: @escaping (URL) -> PollingModule = { PollingModule(url: $0) }
    ) {
        self.presenter = presenter
        self.tokenizationService = tokenizationService
        self.createPaymentService = createPaymentService
        self.apiConfigurationModule = apiConfigurationModule
        self.pollingModuleFactory = pollingModuleFactory
    }

    func createPayment() async throws -> CreatedPayment<IPay88Payment> {
        // A checkout closed while the payment was starting must not get one.
        guard !isCancelled else { throw PrimerError.cancelled(paymentMethodType: Self.paymentMethodType) }
        guard let config = PrimerAPIConfiguration.current?.paymentMethods?.first(where: { $0.type == Self.paymentMethodType }),
              let configId = config.id
        else { throw handled(primerError: .invalidValue(key: "configuration.id")) }
        guard let merchantId = (config.options as? MerchantOptions)?.merchantId else {
            throw handled(primerError: .invalidValue(key: "configuration.merchantId"))
        }

        let tokenData = try await tokenizationService.tokenize(
            requestBody: Request.Body.Tokenization(
                paymentInstrument: OffSessionPaymentInstrument(
                    paymentMethodConfigId: configId,
                    paymentMethodType: Self.paymentMethodType,
                    sessionInfo: IPay88SessionInfo(refNo: UUID().uuidString, locale: "en-US")
                )
            )
        )
        guard let token = tokenData.token else { throw handled(primerError: .invalidValue(key: "paymentMethodTokenData.token")) }
        // Tokenization does not stop on a close, which must still create no payment.
        guard !isCancelled else { throw PrimerError.cancelled(paymentMethodType: Self.paymentMethodType) }

        let paymentResponse = try await createPaymentService.createPayment(paymentRequest: Request.Body.Payment.Create(token: token))
        resumePaymentId = paymentResponse.id
        let checkoutData = PrimerCheckoutData(payment: PrimerCheckoutDataPayment(from: paymentResponse))
        return try await PaymentFailure.attaching(checkoutData) {
            try await payment(for: paymentResponse, merchantId: merchantId, checkoutData: checkoutData)
        }
    }

    func showPaymentPage(for payment: IPay88Payment) async throws -> String {
        guard let presenter else {
            throw handled(primerError: .missingSDK(paymentMethodType: Self.paymentMethodType, sdkName: "PrimerIPay88MYSDK"))
        }
        // A cancel while the payment was being created must not open the page over a closed checkout.
        guard !isCancelled else { throw PrimerError.cancelled(paymentMethodType: Self.paymentMethodType) }
        // Polls while the page is up, as the page's success callback is not the payment's outcome.
        let polling = pollingModuleFactory(payment.statusUrl)
        pollingModule = polling
        defer {
            pollingModule = nil
            Task { @MainActor in presenter.dismiss() }
        }
        await presenter.present(payment.request) { [presenter] result in
            presenter.dismiss()
            switch result {
            case .completed:
                break
            case let .failed(description):
                polling.fail(withError: handled(primerError: .failedToCreatePayment(paymentMethodType: Self.paymentMethodType, description: description)))
            case .cancelled:
                polling.cancel(withError: .cancelled(paymentMethodType: Self.paymentMethodType))
            }
        }
        return try await polling.start()
    }

    func cancelPolling(paymentMethodType: String) {
        isCancelled = true
        pollingModule?.cancel(withError: .cancelled(paymentMethodType: paymentMethodType))
        Task { @MainActor [presenter] in presenter?.dismiss() }
    }

    func resetCancellation() {
        isCancelled = false
    }

    func resumePayment(resumeToken: String) async throws -> PaymentResult {
        // A poll sent before the checkout closed does not resume the payment.
        guard !isCancelled else { throw PrimerError.cancelled(paymentMethodType: Self.paymentMethodType) }
        guard let resumePaymentId else { throw handled(primerError: .invalidValue(key: "resumePaymentId")) }
        let paymentResponse = try await createPaymentService.resumePaymentWithPaymentId(
            resumePaymentId,
            paymentResumeRequest: Request.Body.Payment.Resume(token: resumeToken)
        )
        return PaymentResult(
            paymentId: paymentResponse.id ?? "",
            status: PaymentStatus(from: paymentResponse.status),
            amount: paymentResponse.amount,
            currencyCode: paymentResponse.currencyCode,
            paymentMethodType: Self.paymentMethodType
        )
    }

    private func payment(
        for paymentResponse: Response.Body.Payment,
        merchantId: String,
        checkoutData: PrimerCheckoutData
    ) async throws -> CreatedPayment<IPay88Payment> {
        // Without a required action the backend has finished the payment, so there is no page to show, as in Drop-in.
        guard let requiredAction = paymentResponse.requiredAction else {
            return .completed(PaymentResult(
                paymentId: paymentResponse.id ?? "",
                status: PaymentStatus(from: paymentResponse.status),
                amount: paymentResponse.amount,
                currencyCode: paymentResponse.currencyCode,
                paymentMethodType: Self.paymentMethodType
            ))
        }
        // The create request answers after a close too, and its token must not replace the next checkout's.
        guard !Task.isCancelled else { throw PrimerError.cancelled(paymentMethodType: Self.paymentMethodType) }
        try await apiConfigurationModule.storeRequiredActionClientToken(requiredAction.clientToken)

        let session = PrimerAPIConfiguration.current?.clientSession
        guard let token = PrimerAPIConfigurationModule.decodedJWTToken,
              token.intent == Self.redirectionIntent,
              let callback = token.backendCallbackUrl?
              .addingPercentEncoding(withAllowedCharacters: .urlPasswordAllowed)?
              .replacingOccurrences(of: "=", with: "%3D"),
              let callbackUrl = URL(string: callback),
              let statusUrl = token.statusUrl.flatMap(URL.init(string:)),
              let primerTransactionId = token.primerTransactionId,
              let iPay88PaymentMethodId = token.iPay88PaymentMethodId,
              let currency = token.supportedCurrencyCode,
              currency.uppercased() == session?.order?.currencyCode?.code.uppercased(),
              let country = token.supportedCountry,
              country.uppercased() == session?.order?.countryCode?.rawValue.uppercased()
        else { throw handled(primerError: .invalidClientToken()) }

        let actionType = token.iPay88ActionType ?? ""
        if actionType == Self.recurringActionType, session?.customer?.id == nil {
            throw handled(primerError: .invalidClientSessionValue(name: "customer.id"))
        }
        guard let amount = session?.order?.merchantAmount ?? session?.order?.totalOrderAmount else {
            throw handled(primerError: .invalidClientSessionValue(name: "amount"))
        }
        guard let customer = session?.customer,
              let firstName = customer.firstName,
              let lastName = customer.lastName,
              let email = customer.emailAddress
        else { throw handled(primerError: .invalidClientSessionValue(name: "customer")) }

        let request = IPay88PaymentRequest(
            merchantCode: merchantId,
            paymentId: iPay88PaymentMethodId,
            refNo: primerTransactionId,
            amount: amountFormatter.string(from: NSNumber(value: Double(amount) / 100)) ?? "",
            currency: currency,
            prodDesc: session?.order?.lineItems?.compactMap(\.description).joined(separator: ", ") ?? "",
            userName: "\(firstName) \(lastName)",
            userEmail: email,
            remark: customer.id,
            country: country,
            backendPostURL: callbackUrl.absoluteString,
            actionType: actionType
        )
        return .requiresAction(IPay88Payment(request: request, statusUrl: statusUrl, checkoutData: checkoutData))
    }
}
