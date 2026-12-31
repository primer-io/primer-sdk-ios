//
//  BankSelectorRepositoryImplTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
final class BankSelectorRepositoryImplTests: XCTestCase {

    private let apiClient = CapturingBanksAPIClient()
    private let dotPay = PrimerPaymentMethod(
        id: "dotpay-config-id",
        implementationType: .nativeSdk,
        type: PrimerPaymentMethodType.adyenDotPay.rawValue,
        name: "Dot Pay",
        processorConfigId: Mocks.Static.Strings.processorConfigId,
        surcharge: nil,
        options: nil,
        displayMetadata: nil
    )

    override func tearDown() {
        SDKSessionHelper.tearDown()
        super.tearDown()
    }

    func test_fetchBanks_asksForDotPayIssuersWithTheMethodConfigId() async throws {
        SDKSessionHelper.setUp(withPaymentMethods: [dotPay])
        apiClient.response = BanksListSessionResponse(result: [
            AdyenBank(id: "66", name: "ING Bank Śląski", iconUrlStr: "https://example.com/66.png", disabled: false),
            AdyenBank(id: "73", name: "Bank PEKAO S.A.", iconUrlStr: nil, disabled: false)
        ])

        let banks = try await BankSelectorRepositoryImpl(apiClient: apiClient).fetchBanks(paymentMethodType: dotPay.type)

        XCTAssertEqual(apiClient.lastRequest?.paymentMethodConfigId, "dotpay-config-id")
        XCTAssertEqual(apiClient.lastRequest?.parameters.paymentMethod, "dotpay")
        XCTAssertEqual(banks, [
            BankSelectorBank(id: "66", name: "ING Bank Śląski", iconUrl: URL(string: "https://example.com/66.png")),
            BankSelectorBank(id: "73", name: "Bank PEKAO S.A.", iconUrl: nil)
        ])
    }

    func test_fetchBanks_withoutTheMethodInTheConfiguration_throwsBeforeTheRequest() async throws {
        SDKSessionHelper.setUp(withPaymentMethods: [Mocks.PaymentMethods.paymentCardPaymentMethod])

        do {
            _ = try await BankSelectorRepositoryImpl(apiClient: apiClient).fetchBanks(paymentMethodType: dotPay.type)
            XCTFail("Expected an error")
        } catch {
            XCTAssertNil(apiClient.lastRequest)
        }
    }
}

private final class CapturingBanksAPIClient: PrimerAPIClientBanksProtocol {

    var response = BanksListSessionResponse(result: [])
    private(set) var lastRequest: Request.Body.Adyen.BanksList?

    func listAdyenBanks(
        clientToken: DecodedJWTToken,
        request: Request.Body.Adyen.BanksList,
        completion: @escaping PrimerSDK.APICompletion<BanksListSessionResponse>
    ) {
        lastRequest = request
        completion(.success(response))
    }

    func listAdyenBanks(clientToken: DecodedJWTToken, request: Request.Body.Adyen.BanksList) async throws -> BanksListSessionResponse {
        lastRequest = request
        return response
    }
}
