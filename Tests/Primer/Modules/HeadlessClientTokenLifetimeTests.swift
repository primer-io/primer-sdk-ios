//
//  HeadlessClientTokenLifetimeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@_spi(PrimerInternal) @testable import PrimerSDK
import XCTest

final class HeadlessClientTokenLifetimeTests: XCTestCase {

    private var delegate: TokenDelegate!
    private var previousIntegrationType: PrimerSDKIntegrationType?

    override func setUp() {
        super.setUp()
        previousIntegrationType = PrimerInternal.shared.sdkIntegrationType
        PrimerInternal.shared.sdkIntegrationType = .headless
        delegate = TokenDelegate()
        PrimerHeadlessUniversalCheckout.current.delegate = delegate
        AppState.current.clientToken = MockAppState.mockClientToken
    }

    override func tearDown() {
        PrimerHeadlessUniversalCheckout.current.delegate = nil
        PrimerInternal.shared.sdkIntegrationType = previousIntegrationType
        PrimerAPIConfigurationModule.resetSession()
        delegate = nil
        super.tearDown()
    }

    @MainActor
    func test_completedPayment_clearsOnlyTheClientToken() async {
        AppState.current.apiConfiguration = Mocks.createMockAPIConfiguration(clientSession: nil, paymentMethods: [])

        await PrimerDelegateProxy.primerDidCompleteCheckoutWithData(PrimerCheckoutData(payment: nil))

        XCTAssertNil(AppState.current.clientToken)
        XCTAssertNotNil(AppState.current.apiConfiguration)
    }

    func test_completedPayment_onTheCallbackPath_clearsTheClientToken() {
        let completed = expectation(description: "Checkout completed")
        delegate.onComplete = { completed.fulfill() }

        PrimerDelegateProxy.primerDidCompleteCheckoutWithData(PrimerCheckoutData(payment: nil))

        wait(for: [completed], timeout: 2)
        XCTAssertNil(AppState.current.clientToken)
    }

    @MainActor
    func test_failedPayment_keepsTheClientTokenForARetry() async {
        _ = await PrimerDelegateProxy.primerDidFailWithError(PrimerError.unknown(), data: nil)

        XCTAssertEqual(AppState.current.clientToken, MockAppState.mockClientToken)
    }

    @MainActor
    func test_sessionStartedInTheCompletionCallback_keepsItsToken() async {
        let newToken = MockAppState.mockClientTokenWithRedirect
        delegate.onComplete = { AppState.current.clientToken = newToken }

        await PrimerDelegateProxy.primerDidCompleteCheckoutWithData(PrimerCheckoutData(payment: nil))

        XCTAssertEqual(AppState.current.clientToken, newToken)
    }

    func test_cleanUp_clearsTheClientToken() {
        PrimerHeadlessUniversalCheckout.current.cleanUp()

        XCTAssertNil(AppState.current.clientToken)
    }
}

/// Checkout Components payments that are still running when their checkout closes and a newer one opens.
final class ClosedCheckoutPaymentTests: XCTestCase {

    private var ownDelegate: MockPrimerHeadlessUniversalCheckoutDelegate!
    private var newerDelegate: MockPrimerHeadlessUniversalCheckoutDelegate!
    private var tokenizationService: MockTokenizationService!
    private var createResumePaymentService: MockCreateResumePaymentService!
    private let paidResponse = Response.Body.Payment(
        id: "id",
        paymentId: "payment_id",
        amount: 123,
        currencyCode: "GBP",
        customerId: "customer_id",
        orderId: "order_id",
        status: .success
    )

    override func setUp() {
        super.setUp()
        SDKSessionHelper.setUp(withPaymentMethods: [Mocks.PaymentMethods.paymentCardPaymentMethod])
        DependencyContainer.register(PrimerSettings() as PrimerSettingsProtocol)
        ownDelegate = MockPrimerHeadlessUniversalCheckoutDelegate()
        ownDelegate.onWillCreatePaymentWithData = { _, decisionHandler in decisionHandler(.continuePaymentCreation()) }
        newerDelegate = MockPrimerHeadlessUniversalCheckoutDelegate()
        newerDelegate.onDidCompleteCheckoutWithData = { _ in XCTFail("The newer checkout got another checkout's success") }
        newerDelegate.onDidFail = { _ in XCTFail("The newer checkout got another checkout's failure") }
        tokenizationService = MockTokenizationService()
        tokenizationService.onTokenize = { _ in .success(Mocks.primerPaymentMethodTokenData) }
        tokenizationService.onExchangePaymentMethodToken = { _, _ in .success(Mocks.primerPaymentMethodTokenData) }
        createResumePaymentService = MockCreateResumePaymentService()
        PrimerInternal.shared.sdkIntegrationProduct = .checkoutComponents
        PrimerHeadlessUniversalCheckout.current.delegate = ownDelegate
    }

    override func tearDown() {
        PrimerHeadlessUniversalCheckout.current.delegate = nil
        PrimerInternal.shared.sdkIntegrationProduct = nil
        PollingModule.apiClient = nil
        SDKSessionHelper.tearDown()
        ownDelegate = nil
        newerDelegate = nil
        tokenizationService = nil
        createResumePaymentService = nil
        super.tearDown()
    }

    func test_cardPayment_whenANewerCheckoutLoads_completesToItsOwnCheckoutAndKeepsTheNewToken() throws {
        try assertSuccessWhileANewerCheckoutLoads(payCard)
    }

    func test_savedCardPayment_whenANewerCheckoutLoads_completesToItsOwnCheckoutAndKeepsTheNewToken() throws {
        try assertSuccessWhileANewerCheckoutLoads(paySavedCard)
    }

    func test_savedCardPayment_whenANewerCheckoutLoads_failsToItsOwnCheckout() {
        // Given
        createResumePaymentService.onCreatePayment = { _ in
            PrimerInternal.shared.sdkIntegrationType = .checkoutComponents
            return nil
        }
        let expectFailure = expectation(description: "The closed checkout got its failure")
        ownDelegate.onDidFail = { _ in expectFailure.fulfill() }

        // When
        paySavedCard()

        // Then
        waitForExpectations(timeout: 5)
    }

    func test_cardPayment_whenANewerCheckoutPays_completesOnlyToItsOwnCheckout() throws {
        // Given
        createResumePaymentService.onCreatePayment = { [newerDelegate, paidResponse] _ in
            PrimerHeadlessUniversalCheckout.current.delegate = newerDelegate
            return paidResponse
        }
        let expectCompletion = expectation(description: "The closed checkout got its success")
        ownDelegate.onDidCompleteCheckoutWithData = { _ in expectCompletion.fulfill() }

        // When
        try payCard()

        // Then
        waitForExpectations(timeout: 5)
    }

    func test_cardPayment_whenANewerCheckoutPays_failsOnlyToItsOwnCheckout() throws {
        // Given
        createResumePaymentService.onCreatePayment = { [newerDelegate] _ in
            PrimerHeadlessUniversalCheckout.current.delegate = newerDelegate
            return nil
        }
        let expectFailure = expectation(description: "The closed checkout got its failure")
        ownDelegate.onDidFail = { _ in expectFailure.fulfill() }

        // When
        try payCard()

        // Then
        waitForExpectations(timeout: 5)
    }

    func test_cardPayment_withARequiredAction_clearsTheActionToken() throws {
        // Given
        let apiClient = MockPrimerAPIClient()
        apiClient.pollingResults = [(PollingResponse(status: .complete, id: "4321", source: "src"), nil)]
        PollingModule.apiClient = apiClient
        let actionToken = MockAppState.mockClientTokenWithProcessor3DS
        createResumePaymentService.onCreatePayment = { _ in
            Response.Body.Payment(
                id: "id",
                paymentId: "payment_id",
                amount: 123,
                currencyCode: "GBP",
                customerId: "customer_id",
                orderId: "order_id",
                requiredAction: .init(clientToken: actionToken, name: .checkout, description: "description"),
                status: .success
            )
        }
        createResumePaymentService.onResumePayment = { [paidResponse] _, _ in
            XCTAssertEqual(AppState.current.clientToken, actionToken)
            return paidResponse
        }
        let expectCompletion = expectation(description: "The payment completed")
        ownDelegate.onDidCompleteCheckoutWithData = { _ in expectCompletion.fulfill() }

        // When
        try payCard()

        // Then
        waitForExpectations(timeout: 15)
        XCTAssertNil(AppState.current.clientToken)
    }

    // MARK: - A newer checkout that loads during tokenization

    func test_cardPayment_whenANewerCheckoutLoadsDuringTokenization_createsNoPayment() throws {
        try assertNoPaymentWithANewerCheckoutsToken(payCard)
    }

    func test_savedCardPayment_whenANewerCheckoutLoadsDuringTokenization_createsNoPayment() throws {
        try assertNoPaymentWithANewerCheckoutsToken(paySavedCard)
    }

    func test_cardPayment_withAnUnchangedClientToken_completes() throws {
        try assertThePaymentCompletes(payCard)
    }

    func test_savedCardPayment_withAnUnchangedClientToken_completes() throws {
        try assertThePaymentCompletes(paySavedCard)
    }

    func test_headlessCardPayment_whenTheClientTokenChangesDuringTokenization_stillCompletes() throws {
        PrimerInternal.shared.sdkIntegrationProduct = .headless
        replaceTheClientTokenDuringTokenization(with: MockAppState.mockClientTokenWithRedirect)

        try assertThePaymentCompletes(payCard)
    }

    func test_headlessSavedCardPayment_whenTheClientTokenChangesDuringTokenization_stillCompletes() throws {
        PrimerInternal.shared.sdkIntegrationProduct = .headless
        replaceTheClientTokenDuringTokenization(with: MockAppState.mockClientTokenWithRedirect)

        try assertThePaymentCompletes(paySavedCard)
    }

    // MARK: - Helpers

    private func replaceTheClientTokenDuringTokenization(with newToken: String) {
        tokenizationService.onTokenize = { _ in
            AppState.current.clientToken = newToken
            return .success(Mocks.primerPaymentMethodTokenData)
        }
        tokenizationService.onExchangePaymentMethodToken = { _, _ in
            AppState.current.clientToken = newToken
            return .success(Mocks.primerPaymentMethodTokenData)
        }
    }

    private func assertNoPaymentWithANewerCheckoutsToken(_ pay: () throws -> Void) throws {
        // Given
        let newToken = MockAppState.mockClientTokenWithRedirect
        replaceTheClientTokenDuringTokenization(with: newToken)
        createResumePaymentService.onCreatePayment = { [paidResponse] _ in
            XCTFail("The payment was created with the newer checkout's token")
            return paidResponse
        }
        var failure: Error?
        let expectFailure = expectation(description: "The closed checkout got its failure")
        ownDelegate.onDidFail = { error in
            failure = error
            expectFailure.fulfill()
        }

        // When
        try pay()

        // Then
        waitForExpectations(timeout: 5)
        guard case .invalidClientToken = failure as? PrimerError else { return XCTFail("Got \(String(describing: failure))") }
        XCTAssertEqual(AppState.current.clientToken, newToken)
    }

    private func assertThePaymentCompletes(_ pay: () throws -> Void) throws {
        // Given
        createResumePaymentService.onCreatePayment = { [paidResponse] _ in paidResponse }
        ownDelegate.onDidFail = { error in XCTFail("The payment failed: \(error)") }
        let expectCompletion = expectation(description: "The payment completed")
        ownDelegate.onDidCompleteCheckoutWithData = { _ in expectCompletion.fulfill() }

        // When
        try pay()

        // Then
        waitForExpectations(timeout: 5)
    }

    private func assertSuccessWhileANewerCheckoutLoads(_ pay: () throws -> Void) throws {
        // Given
        let newToken = MockAppState.mockClientTokenWithRedirect
        createResumePaymentService.onCreatePayment = { [paidResponse] _ in
            AppState.current.clientToken = newToken
            PrimerInternal.shared.sdkIntegrationType = .checkoutComponents
            return paidResponse
        }
        let expectCompletion = expectation(description: "The closed checkout got its success")
        ownDelegate.onDidCompleteCheckoutWithData = { _ in expectCompletion.fulfill() }

        // When
        try pay()

        // Then
        waitForExpectations(timeout: 5)
        XCTAssertEqual(AppState.current.clientToken, newToken)
    }

    private func payCard() throws {
        let manager = try RawDataManager(paymentMethodType: "PAYMENT_CARD")
        manager.selectsPaymentMethodBeforeTokenizing = false
        manager.tokenizationService = tokenizationService
        manager.createResumePaymentService = createResumePaymentService
        manager.rawData = PrimerCardData(
            cardNumber: "4111 1111 1111 1111",
            expiryDate: "03/2030",
            cvv: "123",
            cardholderName: "John Appleseed"
        )
        manager.submit()
    }

    private func paySavedCard() {
        let manager = PrimerHeadlessUniversalCheckout.VaultManager()
        manager.tokenizationService = tokenizationService
        manager.createResumePaymentService = createResumePaymentService
        manager.clientSessionActionsModule = MockClientSessionActionsModule()
        manager.vaultedPaymentMethods = [
            PrimerHeadlessUniversalCheckout.VaultedPaymentMethod(
                id: "saved-id",
                paymentMethodType: "PAYMENT_CARD",
                paymentInstrumentType: .paymentCard,
                paymentInstrumentData: Mocks.primerPaymentMethodInstrumentationData,
                analyticsId: "analytics-id"
            )
        ]
        manager.startPaymentFlow(vaultedPaymentMethodId: "saved-id")
    }
}

private final class TokenDelegate: PrimerHeadlessUniversalCheckoutDelegate {
    var onComplete: (() -> Void)?

    func primerHeadlessUniversalCheckoutDidCompleteCheckoutWithData(_ data: PrimerCheckoutData) {
        onComplete?()
    }
}
