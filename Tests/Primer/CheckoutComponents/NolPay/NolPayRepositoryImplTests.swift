//
//  NolPayRepositoryImplTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
final class NolPayRepositoryImplTests: XCTestCase {

    private let phoneNumber = NolPayPhoneNumber(countryCode: "+971", nationalNumber: "501234567")
    private var client: MockNolPayClient!
    private var apiClient: RedirectRecordingAPIClient!
    private var tokenizationService: MockTokenizationService!
    private var paymentService: MockCreateResumePaymentService!
    private var clientSessionActions: MockClientSessionActionsModule!
    private let configModule = StoreRecordingConfigurationModule()
    private var sut: NolPayRepositoryImpl!

    override func setUp() {
        super.setUp()
        PollingModule.apiClient = nil
        SDKSessionHelper.setUp(withPaymentMethods: [Mocks.PaymentMethods.nolPaymentMethod])
        client = MockNolPayClient()
        apiClient = RedirectRecordingAPIClient()
        apiClient.mockedNetworkDelay = 0
        tokenizationService = MockTokenizationService()
        tokenizationService.onTokenize = { _ in .success(Self.tokenData) }
        paymentService = MockCreateResumePaymentService()
        paymentService.onCreatePayment = { _ in Self.paymentResponse(clientToken: Self.nolActionToken()) }
        clientSessionActions = MockClientSessionActionsModule()
        sut = makeSut(client: client)
    }

    override func tearDown() {
        sut = nil
        clientSessionActions = nil
        paymentService = nil
        tokenizationService = nil
        apiClient = nil
        client = nil
        SDKSessionHelper.tearDown()
        super.tearDown()
    }

    func test_isNFCAvailable_followsTheClient_andIsFalseWithoutIt() {
        client.isNFCAvailable = false
        XCTAssertFalse(sut.isNFCAvailable)
        client.isNFCAvailable = true
        XCTAssertTrue(sut.isNFCAvailable)
        XCTAssertFalse(makeSut(client: nil).isNFCAvailable)
    }

    func test_validatePhoneNumber_returnsTheSplitNumber_orNilWhenInvalid() async throws {
        apiClient.getPhoneMetadataHandler = { number in
            number == "+971501234567"
                ? .init(isValid: true, countryCode: "+971", nationalNumber: "501234567")
                : .init(isValid: false, countryCode: nil, nationalNumber: nil)
        }

        let valid = try await sut.validatePhoneNumber("+971501234567")
        let invalid = try await sut.validatePhoneNumber("123")

        XCTAssertEqual(valid, phoneNumber)
        XCTAssertNil(invalid)
    }

    func test_linkedCardsAndLinking_sendTheNationalNumberAndCountryCode() async throws {
        let cards = try await sut.linkedCards(for: phoneNumber)
        let linkToken = try await sut.startLinking(for: phoneNumber)
        try await sut.linkCard(otp: "123456", linkToken: linkToken)

        XCTAssertEqual(cards, client.cards)
        XCTAssertEqual(client.calls, [
            "linkedCards(+971 501234567)",
            "scanCard",
            "linkToken(0011223344)",
            "sendLinkOTP(+971 501234567 link-token)",
            "linkCard(123456 link-token)"
        ])
    }

    func test_withoutTheModule_sdkStepsFailWithMissingSDK() async {
        sut = makeSut(client: nil)

        let error = await primerError { _ = try await self.sut.linkedCards(for: self.phoneNumber) }

        guard case let .missingSDK(type, sdkName, _) = error else { return XCTFail("Expected missingSDK, got \(String(describing: error))") }
        XCTAssertEqual(type, "NOL_PAY")
        XCTAssertEqual(sdkName, "PrimerNolPaySDK")
    }

    func test_createPayment_tokenizesTheCardAndPhone_andReadsTheNolAction() async throws {
        var instrument: OffSessionPaymentInstrument?
        tokenizationService.onTokenize = { body in
            instrument = body.paymentInstrument as? OffSessionPaymentInstrument
            return .success(Self.tokenData)
        }

        let payment = try await sut.createPayment(cardNumber: "0011223344", phoneNumber: phoneNumber)

        XCTAssertEqual(clientSessionActions.lastSelectPaymentMethodCall?.type, "NOL_PAY")
        XCTAssertEqual(instrument?.paymentMethodConfigId, Mocks.Static.Strings.nolPaymentMethodId)
        XCTAssertEqual(instrument?.paymentMethodType, "NOL_PAY")
        let sessionInfo = try XCTUnwrap(instrument?.sessionInfo as? NolPaySessionInfo)
        XCTAssertEqual(sessionInfo.platform, "IOS")
        XCTAssertEqual(sessionInfo.mobileCountryCode, "+971")
        XCTAssertEqual(sessionInfo.mobileNumber, "501234567")
        XCTAssertEqual(sessionInfo.nolPayCardNumber, "0011223344")
        XCTAssertEqual(sessionInfo.phoneVendor, "Apple")
        XCTAssertEqual(payment.paymentId, "pay_nol")
        XCTAssertEqual(payment.transactionNo, "txn-1")
        XCTAssertEqual(payment.redirectUrl.absoluteString, "https://localhost/nol/redirect")
        XCTAssertEqual(payment.statusUrl.absoluteString, "https://localhost/nol/status")
        XCTAssertEqual(payment.checkoutData.payment?.id, "pay_nol")
    }

    func test_createPayment_withoutTheNolAction_failsWithTheCreatedPayment() async {
        paymentService.onCreatePayment = { _ in Self.paymentResponse(clientToken: Self.nolActionToken(["intent": "CHECKOUT"])) }

        do {
            _ = try await sut.createPayment(cardNumber: "0011223344", phoneNumber: phoneNumber)
            XCTFail("Expected a failure")
        } catch {
            let failure = PaymentFailure(unwrapping: error)
            guard case .invalidClientToken = failure.error else { return XCTFail("Expected invalidClientToken, got \(failure.error)") }
            XCTAssertEqual(failure.checkoutData?.payment?.id, "pay_nol")
        }
    }

    func test_requestPayment_tapsWithTheTransactionNumber() async throws {
        let payment = try await sut.createPayment(cardNumber: "0011223344", phoneNumber: phoneNumber)

        try await sut.requestPayment(payment, cardNumber: "0011223344")

        XCTAssertEqual(client.calls, ["requestPayment(0011223344 txn-1)"])
    }

    func test_completePayment_callsTheRedirectThenPollsAndResumesThePayment() async throws {
        var resumed: (id: String, token: String)?
        paymentService.onResumePayment = { id, body in
            resumed = (id, body.resumeToken)
            return Self.paymentResponse(clientToken: nil, status: .success)
        }
        let payment = try await sut.createPayment(cardNumber: "0011223344", phoneNumber: phoneNumber)

        let result = try await sut.completePayment(payment)

        XCTAssertEqual(apiClient.calledUrls.map(\.absoluteString), ["https://localhost/nol/redirect"])
        XCTAssertEqual(resumed?.id, "pay_nol")
        XCTAssertEqual(resumed?.token, StubPollable.resumeToken)
        XCTAssertEqual(result.paymentId, "pay_nol")
        XCTAssertEqual(result.status, .success)
        XCTAssertEqual(result.paymentMethodType, "NOL_PAY")
    }

    func test_createPayment_whenTheCheckoutClosesDuringTokenization_createsNoPayment() async {
        var created = false
        paymentService.onCreatePayment = { _ in
            created = true
            return Self.paymentResponse(clientToken: Self.nolActionToken())
        }
        tokenizationService.onTokenize = { _ in
            closeCheckout()
            return .success(Self.tokenData)
        }

        let error = await paying { _ = try await self.sut.createPayment(cardNumber: "0011223344", phoneNumber: self.phoneNumber) }

        XCTAssertFalse(created)
        guard case .cancelled = error else { return XCTFail("Expected cancelled, got \(String(describing: error))") }
    }

    func test_createPayment_whenTheCheckoutClosesWhileItIsCreated_storesNoTokenForTheNextCheckout() async throws {
        paymentService.onCreatePayment = { _ in
            closeCheckout()
            return Self.paymentResponse(clientToken: Self.nolActionToken())
        }

        let error = await paying { _ = try await self.sut.createPayment(cardNumber: "0011223344", phoneNumber: self.phoneNumber) }

        XCTAssertTrue(configModule.storedTokens.isEmpty)
        guard case .cancelled = error else { return XCTFail("Expected cancelled, got \(String(describing: error))") }
    }

    func test_tapAndPolling_afterTheCheckoutCloses_doNotStart() async throws {
        var resumed = false
        paymentService.onResumePayment = { _, _ in
            resumed = true
            return Self.paymentResponse(clientToken: nil, status: .success)
        }
        let payment = try await sut.createPayment(cardNumber: "0011223344", phoneNumber: phoneNumber)

        let tapError = await paying {
            closeCheckout()
            try await self.sut.requestPayment(payment, cardNumber: "0011223344")
        }
        let completeError = await paying {
            closeCheckout()
            _ = try await self.sut.completePayment(payment)
        }

        XCTAssertTrue(client.calls.isEmpty)
        XCTAssertFalse(resumed)
        guard case .cancelled = tapError, case .cancelled = completeError else {
            return XCTFail("Expected cancelled, got \(String(describing: tapError)) and \(String(describing: completeError))")
        }
    }

    // MARK: - Helpers

    /// Runs `body` as the checkout's paying task, which `closeCheckout()` cancels as a closing checkout does.
    private func paying(_ body: @escaping () async throws -> Void) async -> PrimerError? {
        let task = Task { try await body() }
        return await primerError { try await task.value }
    }

    private static let tokenData = Response.Body.Tokenization(
        analyticsId: "analytics-1",
        id: "id-1",
        isVaulted: false,
        isAlreadyVaulted: false,
        paymentInstrumentType: .offSession,
        paymentMethodType: "NOL_PAY",
        paymentInstrumentData: nil,
        threeDSecureAuthentication: nil,
        token: "payment-method-token",
        tokenType: .singleUse,
        vaultData: nil
    )

    private static func nolActionToken(_ overrides: [String: Any] = [:]) -> String {
        let payload: [String: Any] = [
            "exp": 2_000_000_000,
            "accessToken": "00000000-0000-0000-0000-000000000000",
            "configurationUrl": "https://api.sandbox.primer.io/client-sdk/configuration",
            "coreUrl": "https://api.sandbox.primer.io",
            "pciUrl": "https://sdk.api.sandbox.primer.io",
            "env": "SANDBOX",
            "intent": "NOL_PAY_REDIRECTION",
            "nolPayTransactionNo": "txn-1",
            "redirectUrl": "https://localhost/nol/redirect",
            "statusUrl": "https://localhost/nol/status"
        ]
        return (try? JWTFactory().create(payload: payload.merging(overrides) { _, new in new })) ?? ""
    }

    private static func paymentResponse(clientToken: String?, status: Response.Body.Payment.Status = .pending) -> Response.Body.Payment {
        Response.Body.Payment(
            id: "pay_nol",
            paymentId: "pay_nol",
            amount: 1000,
            currencyCode: "AED",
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

    private func makeSut(client: NolPayClient?) -> NolPayRepositoryImpl {
        NolPayRepositoryImpl(
            client: client,
            apiClient: apiClient,
            tokenizationService: tokenizationService,
            createPaymentService: paymentService,
            apiConfigurationModule: configModule,
            clientSessionActionsFactory: { [clientSessionActions] in clientSessionActions! },
            pollingModuleFactory: { url in
                PollingModule(url: url, pollable: StubPollable(), token: PrimerAPIConfigurationModule.decodedJWTToken)
            }
        )
    }

    private func primerError(_ body: () async throws -> Void) async -> PrimerError? {
        do {
            try await body()
            return nil
        } catch {
            return PaymentFailure(unwrapping: error).error
        }
    }
}

/// Stores the token as the session does, without the delay of the shared mock, and records each store.
@available(iOS 15.0, *)
private final class StoreRecordingConfigurationModule: PrimerAPIConfigurationModuleProtocol {
    static var apiClient: PrimerAPIClientProtocol?
    static var clientToken: JWTToken? { PrimerAPIConfigurationModule.clientToken }
    static var decodedJWTToken: DecodedJWTToken? { PrimerAPIConfigurationModule.decodedJWTToken }
    static var apiConfiguration: PrimerAPIConfiguration? { PrimerAPIConfigurationModule.apiConfiguration }

    private(set) var storedTokens: [String] = []

    static func resetSession() {}

    func setupSession(
        forClientToken _: String,
        requestDisplayMetadata _: Bool,
        requestClientTokenValidation _: Bool,
        requestVaultedPaymentMethods _: Bool
    ) async throws {}

    func updateSession(withActions _: ClientSessionUpdateRequest) async throws {}

    func refreshSession() async throws {}

    func storeRequiredActionClientToken(_ newClientToken: String) async throws {
        storedTokens.append(newClientToken)
        PrimerAPIConfigurationModule.clientToken = newClientToken
    }
}

/// What `DefaultNolPayScope.checkoutDidClose()` does to the task that pays.
private func closeCheckout() {
    withUnsafeCurrentTask { $0?.cancel() }
}

private final class RedirectRecordingAPIClient: MockPrimerAPIClient {
    private(set) var calledUrls: [URL] = []

    override func genericAPICall(clientToken: DecodedJWTToken, url: URL) async throws -> Bool {
        calledUrls.append(url)
        return true
    }
}

private final class StubPollable: Pollable {
    static let resumeToken = "resume-token"

    func poll(clientToken: DecodedJWTToken?, url: String, retryConfig: RetryConfig?, completion: @escaping APICompletion<PollingResponse>) {
        completion(.success(PollingResponse(status: .complete, id: Self.resumeToken, source: "src")))
    }
}
