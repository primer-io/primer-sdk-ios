//
//  NetworkRequestFactoryTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@_spi(PrimerInternal) @testable import PrimerSDK
import XCTest

final class NetworkRequestFactoryTests: XCTestCase {

    var networkRequestFactory: NetworkRequestFactory!

    func defaultHeaders(
        apiVersion: String = "2.4",
        isPost: Bool = false,
        jwt: String? = nil
    ) -> [String: String] {
        var headers = [
            "X-Api-Version": apiVersion,
            "Primer-SDK-Version": VersionUtils.releaseVersionNumber,
            "Primer-SDK-Client": "IOS_NATIVE"
        ]
        if isPost {
            headers["Content-Type"] = "application/json"
        }
        if let jwt {
            headers["Primer-Client-Token"] = jwt
        }
        return headers
    }

    override func setUpWithError() throws {
        SDKSessionHelper.setUp()
        PrimerInternal.shared.checkoutSessionId = nil
        resetIntegration()
        networkRequestFactory = DefaultNetworkRequestFactory()
    }

    override func tearDownWithError() throws {
        networkRequestFactory = nil
        resetIntegration()
        SDKSessionHelper.tearDown()
    }

    private func resetIntegration() {
        PrimerInternal.shared.sdkIntegrationType = nil
        PrimerInternal.shared.sdkIntegrationProduct = nil
    }

    private func integrationHeader() throws -> String? {
        let endpoint = PrimerAPI.fetchVaultedPaymentMethods(clientToken: Mocks.decodedJWTToken)
        return try networkRequestFactory.request(for: endpoint, identifier: nil)
            .value(forHTTPHeaderField: "Primer-SDK-Integration-Type")
    }

    func testIntegrationTypeHeader_sendsTheProduct() throws {
        let expected: [PrimerSDKIntegrationType: String] = [
            .dropIn: "DROP_IN",
            .headless: "HEADLESS",
            .checkoutComponents: "CHECKOUT_COMPONENTS"
        ]
        for (product, value) in expected {
            PrimerInternal.shared.sdkIntegrationProduct = product
            XCTAssertEqual(try integrationHeader(), value)
        }
    }

    func testIntegrationTypeHeader_checkoutComponentsRoutedAsHeadless_sendsCheckoutComponents() throws {
        PrimerInternal.shared.sdkIntegrationProduct = .checkoutComponents
        PrimerInternal.shared.sdkIntegrationType = .headless
        XCTAssertEqual(try integrationHeader(), "CHECKOUT_COMPONENTS")
    }

    func testIntegrationTypeHeader_noIntegration_isLeftOut() throws {
        XCTAssertNil(try integrationHeader())
    }

    func testRequestCreation_createPayment() throws {

        let body = Request.Body.Payment.Create(token: "MY_TOKEN")
        let endpoint = PrimerAPI.createPayment(clientToken: Mocks.decodedJWTToken, paymentRequest: body)
        let request = try networkRequestFactory.request(for: endpoint, identifier: nil)

        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "pci_url/payments")
        XCTAssertEqual(request.httpBody, body.asJSONData)
        XCTAssertEqual(request.allHTTPHeaderFields, defaultHeaders(isPost: true, jwt: "bla"))
    }

    func testRequestCreation_configuration() throws {
        let body = Request.URLParameters.Configuration(skipPaymentMethodTypes: nil, requestDisplayMetadata: true)
        let endpoint = PrimerAPI.fetchConfiguration(clientToken: Mocks.decodedJWTToken, requestParameters: body)
        let request = try networkRequestFactory.request(for: endpoint, identifier: nil)

        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.absoluteString, (Mocks.decodedJWTToken.configurationUrl ?? "") + "?withDisplayMetadata=true")
        XCTAssertEqual(request.allHTTPHeaderFields, defaultHeaders(apiVersion: "2.4", jwt: "bla"))
    }

    func testRequestCreation_paymentInstruments() throws {
        let endpoint = PrimerAPI.fetchVaultedPaymentMethods(clientToken: Mocks.decodedJWTToken)
        let request = try networkRequestFactory.request(for: endpoint, identifier: nil)

        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.absoluteString, "pci_url/payment-instruments")
        XCTAssertEqual(request.allHTTPHeaderFields, defaultHeaders(jwt: "bla"))
    }

    func testRequestCreation_listCardNetworks() throws {
        let endpoint = PrimerAPI.listCardNetworks(clientToken: Mocks.decodedJWTToken, bin: "1234")
        let request = try networkRequestFactory.request(for: endpoint, identifier: nil)

        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.absoluteString, "bindata_url/v1/bin-data/1234")
        XCTAssertEqual(request.allHTTPHeaderFields, defaultHeaders(jwt: "bla"))
    }

    func testRequestCreation_resumePayment() throws {
        let endpoint = PrimerAPI.resumePayment(
            clientToken: Mocks.decodedJWTToken,
            paymentId: "payment_id",
            paymentResumeRequest: Request.Body.Payment.Resume(token: "token")
        )
        let request = try networkRequestFactory.request(for: endpoint, identifier: nil)

        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "pci_url/payments/payment_id/resume")
        XCTAssertEqual(request.allHTTPHeaderFields, defaultHeaders(isPost: true, jwt: "bla"))

    }

    func testRequestCreation_failedBaseUrlNil() throws {
        SDKSessionHelper.tearDown()

        let endpoint = PrimerAPI.listCardNetworks(clientToken: Mocks.decodedJWTToken, bin: "1234")

        XCTAssertThrowsError(try networkRequestFactory.request(for: endpoint, identifier: nil)) { error in
            guard let error = error as? InternalError else {
                XCTFail()
                return
            }
            switch error {
            case let .invalidUrl(url, _):
                XCTAssertTrue(url?.hasPrefix("Unknown Host") ?? false)
            default:
                XCTFail()
            }
        }
    }

    // Check if the X-Request-ID header is added correctly when identifier is provided
    func testRequestCreation_withIdentifier_shouldAddRequestIDHeader() throws {
        let identifier = "12345-request-id"
        let body = Request.Body.Payment.Create(token: "MY_TOKEN")
        let endpoint = PrimerAPI.createPayment(clientToken: Mocks.decodedJWTToken, paymentRequest: body)
        let request = try networkRequestFactory.request(for: endpoint, identifier: identifier)

        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "pci_url/payments")
        XCTAssertEqual(request.allHTTPHeaderFields?["X-Request-ID"], identifier)
        XCTAssertEqual(request.allHTTPHeaderFields, defaultHeaders(isPost: true, jwt: "bla").merging(["X-Request-ID": identifier], uniquingKeysWith: { current, _ in current }))
    }

    // Check if the X-Request-ID header is not added when identifier is nil
    func testRequestCreation_withoutIdentifier_shouldNotAddRequestIDHeader() throws {
        let body = Request.Body.Payment.Create(token: "MY_TOKEN")
        let endpoint = PrimerAPI.createPayment(clientToken: Mocks.decodedJWTToken, paymentRequest: body)
        let request = try networkRequestFactory.request(for: endpoint, identifier: nil)

        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "pci_url/payments")
        XCTAssertNil(request.allHTTPHeaderFields?["X-Request-ID"])
        XCTAssertEqual(request.allHTTPHeaderFields, defaultHeaders(isPost: true, jwt: "bla"))
    }

}
