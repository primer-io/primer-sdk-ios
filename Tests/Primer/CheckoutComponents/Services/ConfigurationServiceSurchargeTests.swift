//
//  ConfigurationServiceSurchargeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
final class ConfigurationServiceSurchargeTests: XCTestCase {

    private let networkFees: [[String: Any]] = [
        ["type": "VISA", "surcharge": 150],
        ["type": "CARTES_BANCAIRES", "surcharge": 50],
        ["type": "OTHER", "surcharge": 30]
    ]

    // The select action sends the bin-data network, so a co-badged card must show that network's fee.
    func test_surcharge_savedCard_readsTheBinDataNetworkFee() throws {
        // Given
        let sut = makeService(networks: networkFees)

        // Then
        XCTAssertEqual(sut.surcharge(for: try savedCard(#"{"network":"VISA","binData":{"network":"CARTES_BANCAIRES"}}"#)), 50)
        XCTAssertEqual(sut.surcharge(for: try savedCard(#"{"network":"CARTES_BANCAIRES","binData":{"network":"visa"}}"#)), 150)
    }

    func test_surcharge_savedCardWithoutAKnownNetwork_readsTheOtherFee() throws {
        // Given
        let sut = makeService(networks: networkFees)

        // Then
        XCTAssertEqual(sut.surcharge(for: try savedCard(#"{"network":"VISA"}"#)), 30)
        XCTAssertEqual(sut.surcharge(for: try savedCard(#"{"network":"VISA","binData":{"network":"UNKNOWN"}}"#)), 30)
    }

    func test_surcharge_savedPayPal_readsTheMethodFee() throws {
        // Given
        let sut = makeService(networks: networkFees, payPalFee: 200)

        // Then
        XCTAssertEqual(sut.surcharge(for: try savedPayPal()), 200)
    }

    // The card form drops the fee under a merchant amount too: that amount is what gets charged.
    func test_surcharge_withMerchantAmount_isNil() throws {
        // Given
        let sut = makeService(networks: networkFees, payPalFee: 200, merchantAmount: 1000)

        // Then
        XCTAssertNil(sut.surcharge(for: try savedCard(#"{"binData":{"network":"VISA"}}"#)))
        XCTAssertNil(sut.surcharge(for: try savedPayPal()))
    }

    func test_surcharge_withoutAFee_isNil() throws {
        // Given
        let sut = makeService(networks: [["type": "VISA", "surcharge": 0]], payPalFee: 0)

        // Then
        XCTAssertNil(sut.surcharge(for: try savedCard(#"{"binData":{"network":"VISA"}}"#)))
        XCTAssertNil(sut.surcharge(for: try savedCard(#"{"binData":{"network":"MASTERCARD"}}"#)))
        XCTAssertNil(sut.surcharge(for: try savedPayPal()))
    }

    // Paying with a saved backend-driven method skips the select action that applies the fee.
    func test_surcharge_savedBackendDrivenMethod_isNil() throws {
        // Given
        let sut = makeService(networks: networkFees, payPalFee: 200, payPalImplementation: .backendDriven)

        // Then
        XCTAssertNil(sut.surcharge(for: try savedPayPal()))
    }

    // MARK: - Helpers

    private func makeService(
        networks: [[String: Any]],
        payPalFee: Int? = nil,
        payPalImplementation: PrimerPaymentMethod.ImplementationType = .nativeSdk,
        merchantAmount: Int? = nil
    ) -> MockConfigurationService {
        let clientSession = ClientSession.APIResponse(
            clientSessionId: "session-id",
            paymentMethod: ClientSession.PaymentMethod(
                vaultOnSuccess: false,
                options: [["type": TestData.PaymentMethodTypes.card, "networks": networks]],
                orderedAllowedCardNetworks: nil,
                descriptor: nil
            ),
            order: ClientSession.Order(
                id: "order-id",
                merchantAmount: merchantAmount,
                totalOrderAmount: TestData.Amounts.standard,
                totalTaxAmount: nil,
                countryCode: nil,
                currencyCode: nil,
                fees: nil,
                lineItems: nil
            ),
            customer: nil,
            testId: nil
        )
        let payPal = PrimerPaymentMethod(
            id: TestData.PaymentMethodIds.paypalId,
            implementationType: payPalImplementation,
            type: TestData.PaymentMethodTypes.paypal,
            name: TestData.PaymentMethodNames.paypalName,
            processorConfigId: nil,
            surcharge: payPalFee,
            options: nil,
            displayMetadata: nil
        )
        return MockConfigurationService(apiConfiguration: PrimerAPIConfiguration(
            coreUrl: nil,
            pciUrl: nil,
            binDataUrl: nil,
            assetsUrl: nil,
            clientSession: clientSession,
            paymentMethods: [payPal],
            primerAccountId: nil,
            keys: nil,
            checkoutModules: nil
        ))
    }

    private func savedCard(_ instrumentJSON: String) throws -> PrimerHeadlessUniversalCheckout.VaultedPaymentMethod {
        try savedMethod(type: TestData.PaymentMethodTypes.card, instrumentType: .paymentCard, instrumentJSON: instrumentJSON)
    }

    private func savedPayPal() throws -> PrimerHeadlessUniversalCheckout.VaultedPaymentMethod {
        try savedMethod(
            type: TestData.PaymentMethodTypes.paypal,
            instrumentType: .payPalBillingAgreement,
            instrumentJSON: #"{"paypalBillingAgreementId":"B-1"}"#
        )
    }

    private func savedMethod(
        type: String,
        instrumentType: PaymentInstrumentType,
        instrumentJSON: String
    ) throws -> PrimerHeadlessUniversalCheckout.VaultedPaymentMethod {
        PrimerHeadlessUniversalCheckout.VaultedPaymentMethod(
            id: "saved-\(type)",
            paymentMethodType: type,
            paymentInstrumentType: instrumentType,
            paymentInstrumentData: try JSONDecoder().decode(
                Response.Body.Tokenization.PaymentInstrumentData.self,
                from: Data(instrumentJSON.utf8)
            ),
            analyticsId: "analytics-\(type)"
        )
    }
}
