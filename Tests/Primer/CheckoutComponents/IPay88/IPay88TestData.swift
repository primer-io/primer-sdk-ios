//
//  IPay88TestData.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@testable import PrimerSDK

enum IPay88TestData {

    static let type = "IPAY88_CARD"
    static let merchantId = "M12345"
    static let statusUrl = "https://localhost/ipay88/status"

    static func paymentMethod(id: String? = "ipay88-config-id", options: PaymentMethodOptions? = merchantOptions) -> PrimerPaymentMethod {
        PrimerPaymentMethod(
            id: id,
            implementationType: .iPay88Sdk,
            type: type,
            name: "iPay88",
            processorConfigId: "processor-1",
            surcharge: nil,
            options: options,
            displayMetadata: nil
        )
    }

    static var merchantOptions: MerchantOptions {
        MerchantOptions(merchantId: merchantId, merchantAccountId: "account-1", appId: nil)
    }

    static func order(amount: Int? = 123_456, lineItems: [ClientSession.Order.LineItem]? = [lineItem]) -> ClientSession.Order {
        ClientSession.Order(
            id: "order-1",
            merchantAmount: nil,
            totalOrderAmount: amount,
            totalTaxAmount: nil,
            countryCode: .my,
            currencyCode: Currency(code: "MYR", decimalDigits: 2),
            fees: nil,
            lineItems: lineItems
        )
    }

    static let lineItem = ClientSession.Order.LineItem(
        itemId: "item-1", quantity: 1, amount: 123_456, discountAmount: nil,
        name: "Shoes", description: "Running shoes", taxAmount: nil, taxCode: nil, productType: nil
    )

    static func customer(id: String? = "customer-1") -> ClientSession.Customer {
        ClientSession.Customer(id: id, firstName: "Ali", lastName: "Tan", emailAddress: "ali@example.com")
    }

    static func setUpSession(order: ClientSession.Order = order(), customer: ClientSession.Customer? = customer()) {
        SDKSessionHelper.setUp(withPaymentMethods: [paymentMethod()], order: order, customer: customer)
    }

    static func requiredActionToken(_ overrides: [String: Any] = [:]) -> String {
        let payload: [String: Any] = [
            "exp": 2_000_000_000,
            "accessToken": "00000000-0000-0000-0000-000000000000",
            "configurationUrl": "https://api.sandbox.primer.io/client-sdk/configuration",
            "coreUrl": "https://api.sandbox.primer.io",
            "pciUrl": "https://sdk.api.sandbox.primer.io",
            "env": "SANDBOX",
            "intent": "IPAY88_CARD_REDIRECTION",
            "statusUrl": statusUrl,
            "backendCallbackUrl": "https://localhost/callback?id=a=b",
            "primerTransactionId": "primer-transaction-1",
            "iPay88PaymentMethodId": "2",
            "iPay88ActionType": "",
            "supportedCurrencyCode": "MYR",
            "supportedCountry": "MY"
        ]
        return (try? JWTFactory().create(payload: payload.merging(overrides) { _, new in new })) ?? ""
    }

    static func paymentResponse(clientToken: String? = requiredActionToken(), status: Response.Body.Payment.Status = .pending) -> Response.Body.Payment {
        Response.Body.Payment(
            id: "pay_ipay88",
            paymentId: "pay_ipay88",
            amount: 123_456,
            currencyCode: "MYR",
            customer: nil,
            customerId: nil,
            dateStr: nil,
            order: nil,
            orderId: nil,
            requiredAction: clientToken.map { Response.Body.Payment.RequiredAction(clientToken: $0, name: .checkout, description: nil) },
            status: status,
            paymentFailureReason: nil
        )
    }

    static let tokenData = Response.Body.Tokenization(
        analyticsId: "analytics-1",
        id: "id-1",
        isVaulted: false,
        isAlreadyVaulted: false,
        paymentInstrumentType: .offSession,
        paymentMethodType: type,
        paymentInstrumentData: nil,
        threeDSecureAuthentication: nil,
        token: "payment-method-token",
        tokenType: .singleUse,
        vaultData: nil
    )
}
