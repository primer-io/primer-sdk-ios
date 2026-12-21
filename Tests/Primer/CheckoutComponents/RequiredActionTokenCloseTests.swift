//
//  RequiredActionTokenCloseTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@testable import PrimerSDK
import XCTest

/// A closed checkout's create-payment answers after the close, and the required-action token it returns must not
/// become the global client token a checkout started since reads.
@available(iOS 15.0, *)
final class RequiredActionTokenCloseTests: XCTestCase {

    private let ipay88Type = "IPAY88_CARD"
    private let sofortType = "ADYEN_SOFORT"
    private let klarnaType = PrimerPaymentMethodType.adyenKlarna.rawValue
    private let klarnaSession = AdyenKlarnaSessionInfo(locale: "en", paymentMethodType: "Pay now")
    private var tokenization: MockTokenizationService!
    private var payments: SuspendedPaymentService!
    private var tokens: StoreRecordingConfigurationModule!

    override func setUp() async throws {
        try await super.setUp()
        PollingModule.apiClient = nil
        tokenization = MockTokenizationService()
        tokenization.onTokenize = { _ in .success(IPay88TestData.tokenData) }
        payments = SuspendedPaymentService()
        tokens = StoreRecordingConfigurationModule()
    }

    override func tearDown() async throws {
        SDKSessionHelper.tearDown()
        tokens = nil
        payments = nil
        tokenization = nil
        try await super.tearDown()
    }

    // MARK: - Web redirect

    func test_webRedirect_closeWhileThePaymentIsCreated_storesNoToken() async throws {
        let sut = makeWebRedirect()
        let run = Task { try await sut.tokenize(paymentMethodType: sofortType, sessionInfo: WebRedirectSessionInfo(locale: "en")) }

        try await closeWhilePaymentIsCreated(run)

        try await assertCancelled(run)
        XCTAssertEqual(tokens.storedTokens, [])
    }

    func test_webRedirect_withoutAClose_storesTheToken() async throws {
        let sut = makeWebRedirect()
        let run = Task { try await sut.tokenize(paymentMethodType: sofortType, sessionInfo: WebRedirectSessionInfo(locale: "en")) }

        try await waitForPayment()
        payments.release()
        _ = await run.result

        XCTAssertEqual(tokens.storedTokens, [MockAppState.mockClientTokenWithRedirect])
    }

    // MARK: - Form redirect

    func test_formRedirect_closeWhileThePaymentIsCreated_storesNoToken() async throws {
        let sut = makeFormRedirect()
        let run = Task { try await sut.createPayment(token: "token", paymentMethodType: "ADYEN_BLIK") }

        try await closeWhilePaymentIsCreated(run)

        try await assertCancelled(run)
        XCTAssertEqual(tokens.storedTokens, [])
    }

    func test_formRedirect_withoutAClose_storesTheToken() async throws {
        let sut = makeFormRedirect()
        let run = Task { try await sut.createPayment(token: "token", paymentMethodType: "ADYEN_BLIK") }

        try await waitForPayment()
        payments.release()
        _ = await run.result

        XCTAssertEqual(tokens.storedTokens, [MockAppState.mockClientTokenWithRedirect])
    }

    // MARK: - iPay88

    func test_iPay88_closeWhileThePaymentIsCreated_storesNoToken() async throws {
        IPay88TestData.setUpSession()
        payments.response = IPay88TestData.paymentResponse()
        let sut = makeIPay88()
        let run = Task { try await sut.createPayment() }

        try await closeWhilePaymentIsCreated(run)

        try await assertCancelled(run)
        XCTAssertEqual(tokens.storedTokens, [])
    }

    func test_iPay88_withoutAClose_storesTheToken() async throws {
        IPay88TestData.setUpSession()
        payments.response = IPay88TestData.paymentResponse()
        let sut = makeIPay88()
        let run = Task { try await sut.createPayment() }

        try await waitForPayment()
        payments.release()
        _ = await run.result

        XCTAssertEqual(tokens.storedTokens, [IPay88TestData.requiredActionToken()])
    }

    // MARK: - Adyen Klarna

    func test_adyenKlarna_closeWhileTheDetailsAreTokenized_createsNoPayment() async throws {
        let sut = makeAdyenKlarna()
        payments.release()
        // The checkout closes while the Klarna details are tokenized.
        tokenization.onTokenize = { _ in
            withUnsafeCurrentTask { $0?.cancel() }
            return .success(IPay88TestData.tokenData)
        }
        let run = Task { [klarnaType, klarnaSession] in try await sut.tokenize(paymentMethodType: klarnaType, sessionInfo: klarnaSession) }

        try await assertCancelled(run)
        XCTAssertEqual(payments.createCount, 0, "A payment was created for a closed checkout")
    }

    func test_adyenKlarna_closeWhileThePaymentIsCreated_storesNoToken() async throws {
        let sut = makeAdyenKlarna()
        let run = Task { [klarnaType, klarnaSession] in try await sut.tokenize(paymentMethodType: klarnaType, sessionInfo: klarnaSession) }

        try await closeWhilePaymentIsCreated(run)

        try await assertCancelled(run)
        XCTAssertEqual(tokens.storedTokens, [])
    }

    func test_adyenKlarna_withoutAClose_storesTheToken() async throws {
        let sut = makeAdyenKlarna()
        let run = Task { [klarnaType, klarnaSession] in try await sut.tokenize(paymentMethodType: klarnaType, sessionInfo: klarnaSession) }

        try await waitForPayment()
        payments.release()
        _ = await run.result

        XCTAssertEqual(tokens.storedTokens, [MockAppState.mockClientTokenWithRedirect])
    }

    // MARK: - Helpers

    private func makeAdyenKlarna() -> AdyenKlarnaRepositoryImpl {
        SDKSessionHelper.setUp(withPaymentMethods: [PrimerPaymentMethod(
            id: "adyen-klarna-config-id",
            implementationType: .nativeSdk,
            type: klarnaType,
            name: "Adyen Klarna",
            processorConfigId: "processor-1",
            surcharge: nil,
            options: nil,
            displayMetadata: nil
        )])
        payments.response = payment(MockAppState.mockClientTokenWithRedirect)
        return AdyenKlarnaRepositoryImpl(
            tokenizationService: tokenization,
            webAuthService: MockWebAuthenticationService(),
            createPaymentServiceFactory: { [payments] _ in payments! },
            apiConfigurationModule: tokens
        )
    }

    private func makeWebRedirect() -> WebRedirectRepositoryImpl {
        SDKSessionHelper.setUp(withPaymentMethods: [PrimerPaymentMethod(
            id: "sofort-config-id",
            implementationType: .webRedirect,
            type: sofortType,
            name: "Sofort",
            processorConfigId: "processor-1",
            surcharge: nil,
            options: nil,
            displayMetadata: nil
        )])
        payments.response = payment(MockAppState.mockClientTokenWithRedirect)
        return WebRedirectRepositoryImpl(
            paymentMethodType: sofortType,
            tokenizationService: tokenization,
            webAuthService: MockWebAuthenticationService(),
            createPaymentServiceFactory: { [payments] _ in payments! },
            apiConfigurationModule: tokens
        )
    }

    private func makeFormRedirect() -> FormRedirectRepositoryImpl {
        payments.response = payment(MockAppState.mockClientTokenWithRedirect)
        return FormRedirectRepositoryImpl(
            tokenizationService: tokenization,
            paymentServiceFactory: { [payments] _ in payments! },
            apiConfigurationModule: tokens
        )
    }

    private func makeIPay88() -> IPay88RepositoryImpl {
        IPay88RepositoryImpl(presenter: nil, tokenizationService: tokenization, createPaymentService: payments, apiConfigurationModule: tokens)
    }

    private func payment(_ clientToken: String) -> Response.Body.Payment {
        Response.Body.Payment(
            id: "pay_late",
            paymentId: "pay_late",
            amount: 100,
            currencyCode: "EUR",
            customer: nil,
            customerId: nil,
            dateStr: nil,
            order: nil,
            orderId: nil,
            requiredAction: Response.Body.Payment.RequiredAction(clientToken: clientToken, name: .checkout, description: nil),
            status: .pending,
            paymentFailureReason: nil
        )
    }

    /// Cancels the run while its create-payment request is out, then lets the request answer.
    private func closeWhilePaymentIsCreated<T>(_ run: Task<T, Error>) async throws {
        try await waitForPayment()
        run.cancel()
        payments.release()
        _ = await run.result
    }

    private func waitForPayment() async throws {
        try await withTimeout(2) { [payments] in
            while payments?.isCreating != true { await Task.yield() }
        }
    }

    private func assertCancelled<T>(_ run: Task<T, Error>, line: UInt = #line) async throws {
        guard case let .failure(error) = await run.result, case .cancelled = PaymentFailure(unwrapping: error).error else {
            return XCTFail("Expected the closed run to end as cancelled", line: line)
        }
    }
}

/// Keeps a create-payment request out until the test lets it answer.
@available(iOS 15.0, *)
private final class SuspendedPaymentService: CreateResumePaymentServiceProtocol, @unchecked Sendable {
    var response: Response.Body.Payment?
    private let lock = NSLock()
    private var pending: CheckedContinuation<Void, Never>?
    private var released = false

    var isCreating: Bool { lock.withLock { pending != nil } }
    private(set) var createCount = 0

    func createPayment(paymentRequest _: Request.Body.Payment.Create) async throws -> Response.Body.Payment {
        lock.withLock { createCount += 1 }
        await withCheckedContinuation { continuation in
            lock.withLock {
                if released { continuation.resume() } else { pending = continuation }
            }
        }
        guard let response else { throw PrimerError.unknown() }
        return response
    }

    func release() {
        lock.withLock {
            released = true
            pending?.resume()
            pending = nil
        }
    }

    func completePayment(clientToken _: DecodedJWTToken, completeUrl _: URL, body _: Request.Body.Payment.Complete) async throws {}

    func resumePaymentWithPaymentId(_: String, paymentResumeRequest _: Request.Body.Payment.Resume) async throws -> Response.Body.Payment {
        throw PrimerError.unknown()
    }
}

/// Records the client tokens a payment stores as the session's own.
@available(iOS 15.0, *)
private final class StoreRecordingConfigurationModule: PrimerAPIConfigurationModuleProtocol {
    static var apiClient: PrimerAPIClientProtocol?
    static var clientToken: JWTToken?
    static var decodedJWTToken: DecodedJWTToken?
    static var apiConfiguration: PrimerAPIConfiguration?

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
    }
}
