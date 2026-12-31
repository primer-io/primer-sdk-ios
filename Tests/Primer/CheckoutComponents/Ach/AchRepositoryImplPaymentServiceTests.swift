//
//  AchRepositoryImplPaymentServiceTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
@MainActor
final class AchRepositoryImplPaymentServiceTests: XCTestCase {

    private var mockPaymentService: MockCreateResumePaymentService!
    private var mockTokenizationService: MockTokenizationService!
    private var mockApiConfigurationModule: MockPrimerAPIConfigurationModule!
    private var sut: AchRepositoryImpl!

    override func setUp() {
        super.setUp()
        mockPaymentService = MockCreateResumePaymentService()
        mockTokenizationService = MockTokenizationService()
        mockApiConfigurationModule = MockPrimerAPIConfigurationModule()
        setUpACHSession()
    }

    override func tearDown() {
        sut = nil
        mockPaymentService = nil
        mockTokenizationService = nil
        mockApiConfigurationModule = nil
        SDKSessionHelper.tearDown()
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeSUT(
        urlScheme: String = "testapp://payment",
        stripeOptions: PrimerStripeOptions? = PrimerStripeOptions(
            publishableKey: "pk_test_123",
            mandateData: .fullMandate(text: AchTestData.Constants.mandateText)
        )
    ) -> AchRepositoryImpl {
        let settings = PrimerSettings(
            paymentMethodOptions: PrimerPaymentMethodOptions(
                urlScheme: urlScheme,
                stripeOptions: stripeOptions
            )
        )
        DependencyContainer.register(settings as PrimerSettingsProtocol)
        return AchRepositoryImpl(
            tokenizationService: mockTokenizationService,
            settings: settings,
            createPaymentServiceFactory: { [weak self] _ in
                self?.mockPaymentService ?? MockCreateResumePaymentService()
            },
            apiConfigurationModule: mockApiConfigurationModule
        )
    }

    private func setUpACHSession(
        customer: ClientSession.Customer? = nil,
        paymentMethods: [PrimerPaymentMethod]? = nil
    ) {
        let achPaymentMethod = PrimerPaymentMethod(
            id: "stripe-ach-test",
            implementationType: .nativeSdk,
            type: PrimerPaymentMethodType.stripeAch.rawValue,
            name: "Stripe ACH",
            processorConfigId: "ach-processor",
            surcharge: nil,
            options: nil,
            displayMetadata: nil
        )
        let methods = paymentMethods ?? [achPaymentMethod]
        SDKSessionHelper.setUp(withPaymentMethods: methods, customer: customer)
    }

    private func makePaymentResponse(
        id: String = AchTestData.Constants.paymentId,
        amount: Int = 1000,
        requiredAction: Response.Body.Payment.RequiredAction? = nil,
        status: Response.Body.Payment.Status = .success,
        checkoutOutcome: Response.Body.Payment.CheckoutOutcome? = nil
    ) -> Response.Body.Payment {
        Response.Body.Payment(
            id: id,
            paymentId: id,
            amount: amount,
            currencyCode: "USD",
            customer: nil,
            customerId: nil,
            dateStr: nil,
            order: nil,
            orderId: nil,
            requiredAction: requiredAction,
            status: status,
            paymentFailureReason: nil,
            checkoutOutcome: checkoutOutcome
        )
    }

    // MARK: - createPayment — Happy Path

    func test_createPayment_validToken_returnsPaymentResult() async throws {
        // Given
        sut = makeSUT()
        let expectedResponse = makePaymentResponse(amount: 2500)
        mockPaymentService.onCreatePayment = { _ in expectedResponse }

        // When
        let result = try await sut.createPayment(tokenData: AchTestData.mockTokenData)

        // Then
        XCTAssertEqual(result.paymentId, AchTestData.Constants.paymentId)
        XCTAssertEqual(result.status, .success)
        XCTAssertEqual(result.amount, 2500)
        XCTAssertEqual(result.paymentMethodType, PrimerPaymentMethodType.stripeAch.rawValue)
        XCTAssertEqual(result.token, AchTestData.mockTokenData.token)
    }

    func test_createPayment_serviceReturnsNilId_usesGeneratedId() async throws {
        // Given
        sut = makeSUT()
        let response = Response.Body.Payment(
            id: nil,
            paymentId: nil,
            amount: 500,
            currencyCode: "USD",
            customer: nil,
            customerId: nil,
            dateStr: nil,
            order: nil,
            orderId: nil,
            requiredAction: nil,
            status: .success,
            paymentFailureReason: nil
        )
        mockPaymentService.onCreatePayment = { _ in response }

        // When
        let result = try await sut.createPayment(tokenData: AchTestData.mockTokenData)

        // Then
        XCTAssertFalse(result.paymentId.isEmpty)
        XCTAssertEqual(result.status, .success)
    }

    func test_createPayment_serviceThrows_propagatesError() async {
        // Given
        sut = makeSUT()
        mockPaymentService.onCreatePayment = nil

        // When/Then
        do {
            _ = try await sut.createPayment(tokenData: AchTestData.mockTokenData)
            XCTFail("Expected error to be thrown")
        } catch {
            XCTAssertTrue(error is PrimerError)
        }
    }

    func test_createPayment_capturesCorrectToken() async throws {
        // Given
        sut = makeSUT()
        var capturedRequest: Request.Body.Payment.Create?
        mockPaymentService.onCreatePayment = { request in
            capturedRequest = request
            return self.makePaymentResponse()
        }

        // When
        _ = try await sut.createPayment(tokenData: AchTestData.mockTokenData)

        // Then
        XCTAssertEqual(capturedRequest?.paymentMethodToken, AchTestData.mockTokenData.token)
    }

    // MARK: - completePayment — Happy Path

    func test_completePayment_success_returnsPaymentResult() async throws {
        // Given
        sut = makeSUT()
        let stripeData = AchTestData.defaultStripeData

        // When
        let result = try await sut.completePayment(stripeData: stripeData)

        // Then
        XCTAssertEqual(result.paymentId, AchTestData.Constants.paymentId)
        XCTAssertEqual(result.status, .success)
        XCTAssertNil(result.token)
        XCTAssertNil(result.amount)
        XCTAssertEqual(result.paymentMethodType, PrimerPaymentMethodType.stripeAch.rawValue)
    }

    func test_completePayment_usesCorrectPaymentMethodType() async throws {
        // Given
        sut = makeSUT()
        let stripeData = AchStripeData(
            stripeClientSecret: "secret_456",
            sdkCompleteUrl: AchTestData.Constants.sdkCompleteUrl,
            paymentId: "pay_custom",
            decodedJWTToken: AchTestData.mockDecodedJWTToken,
            paymentStatus: .success
        )

        // When
        let result = try await sut.completePayment(stripeData: stripeData)

        // Then
        XCTAssertEqual(result.paymentId, "pay_custom")
        XCTAssertEqual(result.paymentMethodType, PrimerPaymentMethodType.stripeAch.rawValue)
    }

    func test_completePayment_reportsTheStatusOfTheCreatedPayment() async throws {
        // Given - the complete call returns no payment, so the created payment's status is the result
        sut = makeSUT()
        let stripeData = AchStripeData(
            stripeClientSecret: AchTestData.Constants.stripeClientSecret,
            sdkCompleteUrl: AchTestData.Constants.sdkCompleteUrl,
            paymentId: AchTestData.Constants.paymentId,
            decodedJWTToken: AchTestData.mockDecodedJWTToken,
            paymentStatus: .pending
        )

        // When
        let result = try await sut.completePayment(stripeData: stripeData)

        // Then
        XCTAssertEqual(result.status, .pending)
    }

    // MARK: - startPaymentAndGetStripeData — Payment Service Integration

    func test_startPaymentAndGetStripeData_noPaymentMethod_throwsInvalidValueError() async {
        // Given
        sut = makeSUT()
        setUpACHSession(paymentMethods: [])

        // When/Then
        do {
            _ = try await sut.startPaymentAndGetStripeData()
            XCTFail("Expected error to be thrown")
        } catch let error as PrimerError {
            if case .invalidValue = error {
                // Expected — no ACH payment method configured
            } else {
                XCTFail("Expected invalidValue error, got: \(error)")
            }
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    // MARK: - startPaymentAndGetStripeData — Finished At Creation

    func test_startPaymentAndGetStripeData_declinedUnderCheckoutComplete_completesWithFailedStatus() async throws {
        // Given - the workflow completes the checkout for a payment declined at creation, so there is no required action
        sut = makeSUT()
        mockTokenizationService.onTokenize = { _ in .success(AchTestData.mockTokenData) }
        let paymentResponse = makePaymentResponse(status: .failed, checkoutOutcome: .complete)
        mockPaymentService.onCreatePayment = { _ in paymentResponse }

        // When
        let start = try await sut.startPaymentAndGetStripeData()

        // Then - finished as Drop-in does, without the bank collector or the mandate
        guard case let .completed(result) = start else { return XCTFail("Expected a finished payment, got \(start)") }
        XCTAssertEqual(result.paymentId, AchTestData.Constants.paymentId)
        XCTAssertEqual(result.status, .failed)
        XCTAssertEqual(result.paymentMethodType, PrimerPaymentMethodType.stripeAch.rawValue)
        XCTAssertNil(result.token)
        XCTAssertNil(result.amount)
    }

    // MARK: - startPaymentAndGetStripeData — Failure After Creation

    func test_startPaymentAndGetStripeData_failureAfterCreation_carriesTheCreatedPayment() async {
        // Given - the required action token has no Stripe client secret, so the step after creation fails
        sut = makeSUT()
        mockTokenizationService.onTokenize = { _ in .success(AchTestData.mockTokenData) }
        mockApiConfigurationModule.mockedNetworkDelay = 0
        var createPaymentCalls = 0
        let paymentResponse = makePaymentResponse(
            requiredAction: .init(clientToken: MockAppState.mockClientToken, name: .checkout, description: nil),
            status: .pending
        )
        mockPaymentService.onCreatePayment = { _ in
            createPaymentCalls += 1
            return paymentResponse
        }

        // When/Then
        do {
            _ = try await sut.startPaymentAndGetStripeData()
            XCTFail("Expected error to be thrown")
        } catch {
            XCTAssertEqual(createPaymentCalls, 1)
            guard let failure = error as? PaymentFailure else { return XCTFail("Expected a PaymentFailure, got \(error)") }
            XCTAssertEqual(failure.checkoutData?.payment?.id, AchTestData.Constants.paymentId)
            guard case let .invalidValue(key, _, _, _) = failure.error else { return XCTFail("Expected invalidValue, got \(failure.error)") }
            XCTAssertEqual(key, "decodedJWTToken.stripeClientSecret")
        }
    }

    // MARK: - startPaymentAndGetStripeData — Missing Payment ID

    func test_startPaymentAndGetStripeData_nilPaymentId_throwsError() async throws {
        // Given
        sut = makeSUT()
        let requiredActionToken = MockAppState.stripeACHToken
        let paymentResponse = Response.Body.Payment(
            id: nil,
            paymentId: nil,
            amount: 1000,
            currencyCode: "USD",
            customer: nil,
            customerId: nil,
            dateStr: nil,
            order: nil,
            orderId: nil,
            requiredAction: Response.Body.Payment.RequiredAction(
                clientToken: requiredActionToken,
                name: .checkout,
                description: nil
            ),
            status: .pending,
            paymentFailureReason: nil
        )
        mockPaymentService.onCreatePayment = { _ in paymentResponse }
        mockApiConfigurationModule.mockedNetworkDelay = 0

        // When/Then — throws at tokenization service setup or nil paymentId
        do {
            _ = try await sut.startPaymentAndGetStripeData()
            XCTFail("Expected error to be thrown")
        } catch {
            XCTAssertNotNil(error)
        }
    }

    // MARK: - completePayment — Returns Correct Fields

    func test_completePayment_returnsNilTokenAndAmount() async throws {
        // Given
        sut = makeSUT()
        let stripeData = AchTestData.defaultStripeData

        // When
        let result = try await sut.completePayment(stripeData: stripeData)

        // Then
        XCTAssertNil(result.token)
        XCTAssertNil(result.amount)
        XCTAssertEqual(result.status, .success)
    }

    // MARK: - createPayment — Uses Factory

    func test_createPayment_usesInjectedFactory() async throws {
        // Given
        var factoryCalled = false
        let settings = PrimerSettings(
            paymentMethodOptions: PrimerPaymentMethodOptions(
                urlScheme: "testapp://payment",
                stripeOptions: PrimerStripeOptions(
                    publishableKey: "pk_test_123",
                    mandateData: .fullMandate(text: AchTestData.Constants.mandateText)
                )
            )
        )
        DependencyContainer.register(settings as PrimerSettingsProtocol)

        let mockService = MockCreateResumePaymentService()
        mockService.onCreatePayment = { _ in self.makePaymentResponse() }

        sut = AchRepositoryImpl(
            settings: settings,
            createPaymentServiceFactory: { _ in
                factoryCalled = true
                return mockService
            },
            apiConfigurationModule: mockApiConfigurationModule
        )

        // When
        _ = try await sut.createPayment(tokenData: AchTestData.mockTokenData)

        // Then
        XCTAssertTrue(factoryCalled)
    }
}
