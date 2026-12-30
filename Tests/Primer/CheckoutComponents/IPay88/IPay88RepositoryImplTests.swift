//
//  IPay88RepositoryImplTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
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
        let payment = try await requiredActionPayment()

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

    func test_createPayment_afterACancel_failsBeforeTokenizing() async throws {
        var tokenized = false
        tokenizationService.onTokenize = { _ in
            tokenized = true
            return .success(IPay88TestData.tokenData)
        }
        sut.cancelPolling(paymentMethodType: IPay88TestData.type)

        let error = await primerError { _ = try await self.sut.createPayment() }

        guard case .cancelled = error else { return XCTFail("Expected cancelled, got \(String(describing: error))") }
        XCTAssertFalse(tokenized)
    }

    func test_createPayment_closedWhileTokenizing_createsNoPayment() async throws {
        var created = false
        paymentService.onCreatePayment = { _ in
            created = true
            return IPay88TestData.paymentResponse()
        }
        tokenizationService.onTokenize = { [unowned self] _ in
            sut.cancelPolling(paymentMethodType: IPay88TestData.type)
            return .success(IPay88TestData.tokenData)
        }

        let error = await primerError { _ = try await self.sut.createPayment() }

        guard case .cancelled = error else { return XCTFail("Expected cancelled, got \(String(describing: error))") }
        XCTAssertFalse(created, "A payment was created for a closed checkout")
    }

    func test_resetCancellation_afterACancel_opensThePageAgain() async throws {
        sut.cancelPolling(paymentMethodType: IPay88TestData.type)
        await setPageResult(.completed)

        sut.resetCancellation()
        let payment = try await requiredActionPayment()
        let resumeToken = try await sut.showPaymentPage(for: payment)

        XCTAssertEqual(resumeToken, StubPollable.resumeToken)
    }

    @MainActor
    func test_closeBeforeThePaymentIsCreated_neverOpensThePage() async throws {
        var tokenized = false
        tokenizationService.onTokenize = { _ in
            tokenized = true
            return .success(IPay88TestData.tokenData)
        }
        let actions = MockClientSessionActionsModule()
        let (scope, checkoutScope) = await makeScope(actions)
        // The checkout closes while the method is being selected, before the payment exists.
        actions.onSelectPaymentMethod = { await scope.checkoutDidClose() }

        scope.start()
        await waitUntil { checkoutScope.navigationState == .paymentMethodSelection }

        XCTAssertEqual(checkoutScope.navigationState, .paymentMethodSelection)
        XCTAssertFalse(tokenized)
        XCTAssertTrue(presenter.presentedRequests.isEmpty)
    }

    @MainActor
    func test_newAttemptAfterAClose_opensThePage() async throws {
        let (scope, _) = await makeScope(MockClientSessionActionsModule())
        scope.checkoutDidClose()

        scope.submit()
        await waitUntil { !self.presenter.presentedRequests.isEmpty }

        XCTAssertEqual(presenter.presentedRequests.count, 1)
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

    func test_resumePayment_afterACancel_doesNotResume() async throws {
        var resumed = false
        paymentService.onResumePayment = { _, _ in
            resumed = true
            return IPay88TestData.paymentResponse(clientToken: nil)
        }
        _ = try await sut.createPayment()
        sut.cancelPolling(paymentMethodType: IPay88TestData.type)

        let error = await primerError { _ = try await self.sut.resumePayment(resumeToken: StubPollable.resumeToken) }

        guard case .cancelled = error else { return XCTFail("Expected cancelled, got \(String(describing: error))") }
        XCTAssertFalse(resumed)
    }

    @MainActor
    func test_closeWhileAPollIsInFlight_doesNotResumeWhenItCompletes() async throws {
        var resumed = false
        paymentService.onResumePayment = { _, _ in
            resumed = true
            return IPay88TestData.paymentResponse(clientToken: nil)
        }
        pollable.holds = true
        let (scope, checkoutScope) = await makeScope(MockClientSessionActionsModule())
        scope.start()
        await waitUntil { self.pollable.heldRequest != nil }

        scope.checkoutDidClose()
        // The request sent before the close answers COMPLETE.
        pollable.heldRequest?(.success(PollingResponse(status: .complete, id: StubPollable.resumeToken, source: "src")))
        await waitUntil { checkoutScope.navigationState == .paymentMethodSelection }

        XCTAssertEqual(checkoutScope.navigationState, .paymentMethodSelection)
        XCTAssertFalse(resumed)
    }

    // MARK: - A payment the backend finished

    func test_createPayment_withoutARequiredAction_returnsTheCompletedPayment() async throws {
        paymentService.onCreatePayment = { _ in IPay88TestData.paymentResponse(clientToken: nil, status: .success) }

        guard case let .completed(result) = try await sut.createPayment() else { return XCTFail("Expected a completed payment") }

        XCTAssertEqual(result.paymentId, "pay_ipay88")
        XCTAssertEqual(result.paymentMethodType, IPay88TestData.type)
        guard case .success = result.status else { return XCTFail("Expected success, got \(result.status)") }
    }

    // "Checkout complete" can finish the payment at creation, so there is no page to show and nothing to retry.
    @MainActor
    func test_execute_paymentWithoutARequiredAction_completesWithoutThePage() async throws {
        paymentService.onCreatePayment = { _ in IPay88TestData.paymentResponse(clientToken: nil, status: .success) }
        let interactor = ProcessIPay88PaymentInteractorImpl(repository: sut) { MockClientSessionActionsModule() }

        let result = try await interactor.execute(paymentMethodType: IPay88TestData.type)

        XCTAssertEqual(result.paymentId, "pay_ipay88")
        guard case .success = result.status else { return XCTFail("Expected success, got \(result.status)") }
        XCTAssertTrue(presenter.presentedRequests.isEmpty)
    }

    @MainActor
    func test_submit_paymentWithoutARequiredAction_reportsSuccess() async throws {
        var created = 0
        paymentService.onCreatePayment = { _ in
            created += 1
            return IPay88TestData.paymentResponse(clientToken: nil, status: .success)
        }
        let (scope, checkoutScope) = await makeScope(MockClientSessionActionsModule())

        scope.submit()
        await waitUntil { if case .success = checkoutScope.currentState { true } else { false } }

        guard case .success = checkoutScope.currentState else { return XCTFail("Expected success, got \(checkoutScope.currentState)") }
        XCTAssertEqual(created, 1)
        XCTAssertTrue(presenter.presentedRequests.isEmpty)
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

    /// The web-redirect scope the iPay88 method builds, paying through `sut`.
    @MainActor
    private func makeScope(_ actions: MockClientSessionActionsModule) async -> (DefaultWebRedirectScope, DefaultCheckoutScope) {
        await ContainerTestHelpers.resetSharedContainer()
        let checkoutScope = DefaultCheckoutScope(clientToken: TestData.Tokens.valid, settings: PrimerSettings(), navigator: CheckoutNavigator())
        // Without a container the scope's own setup ends in `.failure`; wait so it cannot overwrite the navigation read later.
        await waitUntil { if case .failure = checkoutScope.navigationState { true } else { false } }
        let scope = DefaultWebRedirectScope(
            paymentMethodType: IPay88TestData.type,
            checkoutScope: checkoutScope,
            processWebRedirectInteractor: ProcessIPay88PaymentInteractorImpl(repository: sut) { actions },
            repository: sut
        )
        return (scope, checkoutScope)
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(10)
        while !condition(), Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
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

    private func requiredActionPayment() async throws -> IPay88Payment {
        guard case let .requiresAction(payment) = try await sut.createPayment() else { throw TestError.unknown }
        return payment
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
    /// Keeps each request in flight until the test answers it through `heldRequest`.
    var holds = false
    private(set) var heldRequest: APICompletion<PollingResponse>?

    func poll(clientToken: DecodedJWTToken?, url: String, retryConfig: RetryConfig?, completion: @escaping APICompletion<PollingResponse>) {
        guard !holds else { return heldRequest = completion }
        completion(.success(PollingResponse(status: completes ? .complete : .pending, id: Self.resumeToken, source: "src")))
    }
}
