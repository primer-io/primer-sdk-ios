//
//  IPay88RepositoryImplTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
final class IPay88RepositoryImplTests: XCTestCase {

    private var tokenizationService: MockTokenizationService!
    private var paymentService: MockCreateResumePaymentService!
    private var pollable: StubPollable!
    private var presenter: MockIPay88Presenter!
    private var sut: IPay88RepositoryImpl!

    override func setUp() async throws {
        try await super.setUp()
        PollingModule.apiClient = nil
        tokenizationService = MockTokenizationService()
        tokenizationService.onTokenize = { _ in .success(IPay88TestData.tokenData) }
        paymentService = MockCreateResumePaymentService()
        paymentService.onCreatePayment = { _ in IPay88TestData.paymentResponse() }
        pollable = StubPollable()
        presenter = await MockIPay88Presenter()
        sut = makeSut(presenter: presenter)
        IPay88TestData.setUpSession()
    }

    override func tearDown() async throws {
        SDKSessionHelper.tearDown()
        sut = nil
        presenter = nil
        pollable = nil
        paymentService = nil
        tokenizationService = nil
        try await super.tearDown()
    }

    // MARK: - createPayment

    func test_createPayment_buildsTheRequestTheLegacyFlowSends() async throws {
        let payment = try await sut.createPayment()

        XCTAssertEqual(payment.request, IPay88PaymentRequest(
            merchantCode: IPay88TestData.merchantId,
            paymentId: "2",
            refNo: "primer-transaction-1",
            amount: "1,234.56",
            currency: "MYR",
            prodDesc: "Running shoes",
            userName: "Ali Tan",
            userEmail: "ali@example.com",
            remark: "customer-1",
            country: "MY",
            backendPostURL: "https%3A%2F%2Flocalhost%2Fcallback%3Fid%3Da%3Db",
            actionType: ""
        ))
        XCTAssertEqual(payment.request.lang, "UTF-8")
        XCTAssertEqual(payment.request.userContact, "")
        XCTAssertEqual(payment.statusUrl, URL(string: IPay88TestData.statusUrl))
        XCTAssertEqual(payment.checkoutData?.payment?.id, "pay_ipay88")
    }

    func test_createPayment_withoutMerchantId_failsBeforeTokenizing() async throws {
        var tokenized = false
        tokenizationService.onTokenize = { _ in
            tokenized = true
            return .success(IPay88TestData.tokenData)
        }
        SDKSessionHelper.setUp(withPaymentMethods: [IPay88TestData.paymentMethod(options: nil)], order: IPay88TestData.order())

        let error = await primerError { _ = try await self.sut.createPayment() }

        guard case let .invalidValue(key, _, _, _) = error else { return XCTFail("Expected invalidValue, got \(String(describing: error))") }
        XCTAssertEqual(key, "configuration.merchantId")
        XCTAssertFalse(tokenized)
    }

    func test_createPayment_currencyNotInTheSession_failsWithTheCreatedPayment() async throws {
        paymentService.onCreatePayment = { _ in
            IPay88TestData.paymentResponse(clientToken: IPay88TestData.requiredActionToken(["supportedCurrencyCode": "SGD"]))
        }

        let failure = await paymentFailure { _ = try await self.sut.createPayment() }

        guard case .invalidClientToken = failure?.error else { return XCTFail("Expected invalidClientToken, got \(String(describing: failure))") }
        XCTAssertEqual(failure?.checkoutData?.payment?.id, "pay_ipay88")
    }

    func test_createPayment_recurringWithoutCustomerId_failsWithTheCreatedPayment() async throws {
        IPay88TestData.setUpSession(customer: IPay88TestData.customer(id: nil))
        paymentService.onCreatePayment = { _ in
            IPay88TestData.paymentResponse(clientToken: IPay88TestData.requiredActionToken(["iPay88ActionType": "BT"]))
        }

        let failure = await paymentFailure { _ = try await self.sut.createPayment() }

        guard case let .invalidClientSessionValue(name, _, _, _) = failure?.error else {
            return XCTFail("Expected invalidClientSessionValue, got \(String(describing: failure))")
        }
        XCTAssertEqual(name, "customer.id")
        XCTAssertEqual(failure?.checkoutData?.payment?.id, "pay_ipay88")
    }

    func test_createPayment_otherIntent_fails() async throws {
        paymentService.onCreatePayment = { _ in
            IPay88TestData.paymentResponse(clientToken: IPay88TestData.requiredActionToken(["intent": "CHECKOUT"]))
        }

        let failure = await paymentFailure { _ = try await self.sut.createPayment() }

        guard case .invalidClientToken = failure?.error else { return XCTFail("Expected invalidClientToken, got \(String(describing: failure))") }
    }

    // MARK: - showPaymentPage

    func test_showPaymentPage_completed_returnsTheResumeTokenAndClosesThePage() async throws {
        await setPageResult(.completed)

        let resumeToken = try await sut.showPaymentPage(for: MockIPay88Repository.payment)

        XCTAssertEqual(resumeToken, StubPollable.resumeToken)
        let presented = await presenter.presentedRequests
        XCTAssertEqual(presented, [MockIPay88Repository.payment.request])
        try await waitForDismiss()
    }

    func test_showPaymentPage_iPay88Error_failsAndClosesThePage() async throws {
        pollable.completes = false
        await setPageResult(.failed("Invalid merchant"))

        let error = await primerError { _ = try await self.sut.showPaymentPage(for: MockIPay88Repository.payment) }

        guard case let .failedToCreatePayment(type, description, _) = error else {
            return XCTFail("Expected failedToCreatePayment, got \(String(describing: error))")
        }
        XCTAssertEqual(type, IPay88TestData.type)
        XCTAssertEqual(description, "Invalid merchant")
        try await waitForDismiss()
    }

    func test_showPaymentPage_shopperCancels_throwsCancelled() async throws {
        pollable.completes = false
        await setPageResult(.cancelled)

        let error = await primerError { _ = try await self.sut.showPaymentPage(for: MockIPay88Repository.payment) }

        guard case .cancelled = error else { return XCTFail("Expected cancelled, got \(String(describing: error))") }
        try await waitForDismiss()
    }

    func test_cancelPolling_whileThePageIsUp_cancelsAndClosesThePage() async throws {
        pollable.completes = false
        let payment = Task { try await self.sut.showPaymentPage(for: MockIPay88Repository.payment) }
        try await withTimeout(2) {
            while await self.presenter.presentedRequests.isEmpty { await Task.yield() }
        }

        sut.cancelPolling(paymentMethodType: IPay88TestData.type)

        let error = await primerError { _ = try await payment.value }
        guard case .cancelled = error else { return XCTFail("Expected cancelled, got \(String(describing: error))") }
        try await waitForDismiss()
    }

    func test_cancelPolling_beforeThePageOpens_keepsItClosed() async throws {
        sut.cancelPolling(paymentMethodType: IPay88TestData.type)

        let error = await primerError { _ = try await self.sut.showPaymentPage(for: MockIPay88Repository.payment) }

        guard case .cancelled = error else { return XCTFail("Expected cancelled, got \(String(describing: error))") }
        let presented = await presenter.presentedRequests
        XCTAssertTrue(presented.isEmpty)
    }

    func test_createPayment_afterACancel_opensThePageAgain() async throws {
        sut.cancelPolling(paymentMethodType: IPay88TestData.type)
        await setPageResult(.completed)

        let payment = try await sut.createPayment()
        let resumeToken = try await sut.showPaymentPage(for: payment)

        XCTAssertEqual(resumeToken, StubPollable.resumeToken)
    }

    func test_showPaymentPage_withoutTheModule_failsWithMissingSDK() async throws {
        sut = makeSut(presenter: nil)

        let error = await primerError { _ = try await self.sut.showPaymentPage(for: MockIPay88Repository.payment) }

        guard case let .missingSDK(_, sdkName, _) = error else { return XCTFail("Expected missingSDK, got \(String(describing: error))") }
        XCTAssertEqual(sdkName, "PrimerIPay88MYSDK")
    }

    // MARK: - resumePayment

    func test_resumePayment_resumesTheCreatedPayment() async throws {
        var resumedId: String?
        paymentService.onResumePayment = { id, _ in
            resumedId = id
            return IPay88TestData.paymentResponse(clientToken: nil)
        }
        _ = try await sut.createPayment()

        let result = try await sut.resumePayment(resumeToken: "resume-token")

        XCTAssertEqual(resumedId, "pay_ipay88")
        XCTAssertEqual(result.paymentId, "pay_ipay88")
        XCTAssertEqual(result.paymentMethodType, IPay88TestData.type)
    }

    // MARK: - Helpers

    private func makeSut(presenter: IPay88Presenting?) -> IPay88RepositoryImpl {
        let configModule = MockPrimerAPIConfigurationModule()
        configModule.mockedNetworkDelay = 0
        return IPay88RepositoryImpl(
            presenter: presenter,
            tokenizationService: tokenizationService,
            createPaymentService: paymentService,
            apiConfigurationModule: configModule,
            pollingModuleFactory: { [pollable] url in
                PollingModule(url: url, pollable: pollable!, token: PrimerAPIConfigurationModule.decodedJWTToken)
            }
        )
    }

    @MainActor
    private func setPageResult(_ result: IPay88PageResult) {
        presenter.resultOnPresent = result
    }

    private func waitForDismiss() async throws {
        try await withTimeout(2) {
            while await self.presenter.dismissCount == 0 { await Task.yield() }
        }
    }

    private func primerError(_ body: () async throws -> Void) async -> PrimerError? {
        do {
            try await body()
            return nil
        } catch {
            return PaymentFailure(unwrapping: error).error
        }
    }

    private func paymentFailure(_ body: () async throws -> Void) async -> PaymentFailure? {
        do {
            try await body()
            return nil
        } catch {
            return error as? PaymentFailure
        }
    }
}

private final class StubPollable: Pollable {
    static let resumeToken = "resume-token"
    var completes = true

    func poll(clientToken: DecodedJWTToken?, url: String, retryConfig: RetryConfig?, completion: @escaping APICompletion<PollingResponse>) {
        completion(.success(PollingResponse(status: completes ? .complete : .pending, id: Self.resumeToken, source: "src")))
    }
}
