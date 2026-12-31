//
//  NolPaySDKClientTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

#if canImport(PrimerNolPaySDK)
    import PrimerFoundation
    @_spi(PrimerInternal) @testable import PrimerNetworking
    import PrimerNolPaySDK
    @testable import PrimerSDK
    import XCTest

    @available(iOS 15.0, *)
    final class NolPaySDKClientTests: XCTestCase {

        private var sdk: MockPrimerNolPay!
        private var apiClient: SecretRecordingAPIClient!
        private var made: [(appId: String, appSecretHandler: (String, String) async throws -> String)] = []
        private var sut: NolPaySDKClient!

        override func setUp() {
            super.setUp()
            SDKSessionHelper.setUp(withPaymentMethods: [Mocks.PaymentMethods.nolPaymentMethod])
            sdk = MockPrimerNolPay(appId: "", isDebug: false, isSandbox: true) { _, _ in "" }
            apiClient = SecretRecordingAPIClient()
            apiClient.mockedNetworkDelay = 0
            apiClient.fetchNolSdkSecretResult = { .success(.init(sdkSecret: "secret")) }
            made = []
            sut = NolPaySDKClient(apiClient: apiClient) { [unowned self] appId, _, handler in
                made.append((appId, handler))
                return sdk
            }
        }

        override func tearDown() {
            sut = nil
            apiClient = nil
            sdk = nil
            SDKSessionHelper.tearDown()
            super.tearDown()
        }

        func test_makeClient_withTheModule_isTheSDKClient() {
            XCTAssertTrue(NolPayPaymentMethod.isSDKLinked)
            XCTAssertTrue(NolPayPaymentMethod.makeClient() is NolPaySDKClient)
        }

        func test_firstCall_makesOneSDKWithTheConfiguredAppId_andMapsTheSecretRequestLikeLegacy() async throws {
            sdk.getAvailableCardsResult = .success([PrimerNolPayCard(cardNumber: "0011223344", expiredTime: "12/30")])

            let cards = try await sut.linkedCards(mobileNumber: "501234567", countryCode: "+971")
            _ = try await sut.linkedCards(mobileNumber: "501234567", countryCode: "+971")
            let secret = try await made[0].appSecretHandler("sdk-1", "device-1")

            XCTAssertEqual(cards, ["0011223344"])
            XCTAssertEqual(made.count, 1)
            XCTAssertEqual(made[0].appId, "test")
            XCTAssertEqual(secret, "secret")
            XCTAssertEqual(apiClient.secretRequests.map(\.nolSdkId), ["device-1"])
            XCTAssertEqual(apiClient.secretRequests.map(\.nolAppId), ["sdk-1"])
            XCTAssertEqual(apiClient.secretRequests.map(\.phoneVendor), ["Apple"])
        }

        func test_unconfirmedLinkingCode_failsWithANolError() async {
            sdk.sendLinkOTPResult = .success(false)

            do {
                try await sut.sendLinkOTP(mobileNumber: "501234567", countryCode: "+971", linkToken: "link-token")
                XCTFail("Expected a failure")
            } catch let PrimerError.nolError(code, _, _) {
                XCTAssertEqual(code, "unknown")
            } catch {
                XCTFail("Expected nolError, got \(error)")
            }
        }

        func test_sdkError_keepsItsCode() async {
            sdk.requestPaymentResult = .failure(PrimerNolPayError(description: "tap failed", errorCode: "E42"))

            do {
                try await sut.requestPayment(cardNumber: "0011223344", transactionNo: "txn-1")
                XCTFail("Expected a failure")
            } catch let PrimerError.nolError(code, message, _) {
                XCTAssertEqual(code, "E42")
                XCTAssertEqual(message, "tap failed")
            } catch {
                XCTFail("Expected nolError, got \(error)")
            }
        }
    }

    private final class SecretRecordingAPIClient: MockPrimerAPIClient {
        private(set) var secretRequests: [Request.Body.NolPay.NolPaySecretDataRequest] = []

        override func fetchNolSdkSecret(
            clientToken: DecodedJWTToken,
            paymentRequestBody: Request.Body.NolPay.NolPaySecretDataRequest
        ) async throws -> Response.Body.NolPay.NolPaySecretDataResponse {
            secretRequests.append(paymentRequestBody)
            return try await super.fetchNolSdkSecret(clientToken: clientToken, paymentRequestBody: paymentRequestBody)
        }
    }
#endif
