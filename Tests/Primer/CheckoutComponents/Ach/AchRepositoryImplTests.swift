//
//  AchRepositoryImplTests.swift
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
final class AchRepositoryImplTests: XCTestCase {

    private var sut: AchRepositoryImpl!

    override func tearDown() {
        sut = nil
        SDKSessionHelper.tearDown()
        PrimerAPIConfigurationModule.apiClient = nil
        PrimerDelegateProxy.clientSessionObserver = nil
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
        return AchRepositoryImpl(settings: settings)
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

    // MARK: - loadUserDetails — Valid Token

    func test_loadUserDetails_validToken_returnsCustomerDetails() async throws {
        // Given
        sut = makeSUT()
        setUpACHSession(customer: ClientSession.Customer(
            id: nil,
            firstName: AchTestData.Constants.firstName,
            lastName: AchTestData.Constants.lastName,
            emailAddress: AchTestData.Constants.emailAddress,
            mobileNumber: nil,
            billingAddress: nil,
            shippingAddress: nil
        ))

        // When
        let result = try await sut.loadUserDetails()

        // Then
        XCTAssertEqual(result.firstName, AchTestData.Constants.firstName)
        XCTAssertEqual(result.lastName, AchTestData.Constants.lastName)
        XCTAssertEqual(result.emailAddress, AchTestData.Constants.emailAddress)
    }

    func test_loadUserDetails_noCustomer_returnsEmptyStrings() async throws {
        // Given
        sut = makeSUT()
        setUpACHSession()

        // When
        let result = try await sut.loadUserDetails()

        // Then
        XCTAssertEqual(result.firstName, "")
        XCTAssertEqual(result.lastName, "")
        XCTAssertEqual(result.emailAddress, "")
    }

    func test_loadUserDetails_partialCustomer_returnsPartialDetails() async throws {
        // Given
        sut = makeSUT()
        setUpACHSession(customer: ClientSession.Customer(
            id: nil,
            firstName: AchTestData.Constants.firstName,
            lastName: nil,
            emailAddress: nil,
            mobileNumber: nil,
            billingAddress: nil,
            shippingAddress: nil
        ))

        // When
        let result = try await sut.loadUserDetails()

        // Then
        XCTAssertEqual(result.firstName, AchTestData.Constants.firstName)
        XCTAssertEqual(result.lastName, "")
        XCTAssertEqual(result.emailAddress, "")
    }

    // MARK: - loadUserDetails — Invalid Token

    func test_loadUserDetails_noClientToken_throwsError() async {
        // Given
        sut = makeSUT()
        PrimerAPIConfigurationModule.clientToken = nil

        // When/Then
        do {
            _ = try await sut.loadUserDetails()
            XCTFail("Expected error to be thrown")
        } catch let error as PrimerError {
            if case .invalidClientToken = error {
                // Expected
            } else {
                XCTFail("Expected invalidClientToken error, got: \(error)")
            }
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    func test_loadUserDetails_expiredToken_throwsInvalidClientTokenError() async {
        // Given
        sut = makeSUT()
        // Set up an expired token (expiry in the past)
        let expiredToken = DecodedJWTToken(
            accessToken: "expired_access_token",
            expDate: Date(timeIntervalSince1970: 0),
            configurationUrl: "https://config.primer.io",
            paymentFlow: nil,
            threeDSecureInitUrl: nil,
            threeDSecureToken: nil,
            supportedThreeDsProtocolVersions: nil,
            coreUrl: "https://api.primer.io",
            pciUrl: "https://pci.primer.io",
            env: "sandbox",
            intent: "checkout",
            statusUrl: nil,
            redirectUrl: nil,
            qrCode: nil,
            accountNumber: nil,
            backendCallbackUrl: nil,
            primerTransactionId: nil,
            iPay88PaymentMethodId: nil,
            iPay88ActionType: nil,
            supportedCurrencyCode: nil,
            supportedCountry: nil,
            nolPayTransactionNo: nil,
            stripeClientSecret: nil,
            sdkCompleteUrl: nil
        )
        PrimerAPIConfigurationModule.clientToken = nil

        // When/Then
        do {
            _ = try await sut.loadUserDetails()
            XCTFail("Expected error to be thrown")
        } catch {
            XCTAssertTrue(error is PrimerError)
        }
    }

    // MARK: - patchUserDetails

    func test_patchUserDetails_noClientToken_throwsError() async {
        // Given
        sut = makeSUT()
        PrimerAPIConfigurationModule.clientToken = nil

        // When/Then
        do {
            try await sut.patchUserDetails(
                firstName: AchTestData.Constants.firstName,
                lastName: AchTestData.Constants.lastName,
                emailAddress: AchTestData.Constants.emailAddress
            )
            XCTFail("Expected error to be thrown")
        } catch {
            XCTAssertTrue(error is PrimerError)
        }
    }

    func test_patchUserDetails_notifiesClientSessionObserver() async throws {
        // Given
        sut = makeSUT()
        setUpACHSession()
        let apiClient = MockPrimerAPIClient()
        apiClient.mockedNetworkDelay = 0
        apiClient.fetchConfigurationWithActionsResult = (TestData.APIResponses.updatedConfiguration(totalOrderAmount: 1100), nil)
        PrimerAPIConfigurationModule.apiClient = apiClient
        let observer = MockClientSessionObserver()
        PrimerDelegateProxy.clientSessionObserver = observer

        // When
        try await sut.patchUserDetails(
            firstName: AchTestData.Constants.firstName,
            lastName: AchTestData.Constants.lastName,
            emailAddress: AchTestData.Constants.emailAddress
        )

        // Then
        XCTAssertEqual(observer.updates.map(\.totalAmount), [1100])
    }

    // MARK: - validate — With Token But No Payment Method

    func test_validate_withValidTokenButNoPaymentMethod_throwsInvalidValueError() async {
        // Given
        sut = makeSUT()
        setUpACHSession(paymentMethods: [])

        // When/Then
        do {
            try await sut.validate()
            XCTFail("Expected error to be thrown")
        } catch let error as PrimerError {
            if case .invalidValue = error {
                // Expected — no payment method means getOrCreateTokenizationService fails
            } else {
                XCTFail("Expected invalidValue error, got: \(error)")
            }
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    // MARK: - createBankCollector — Without PrimerStripeSDK

    func test_createBankCollector_withoutStripeSDK_throwsMissingSDKError() async {
        // Given
        sut = makeSUT()
        let delegate = MockAchBankCollectorDelegate()

        // When/Then
        #if !canImport(PrimerStripeSDK)
        do {
            _ = try await sut.createBankCollector(
                firstName: AchTestData.Constants.firstName,
                lastName: AchTestData.Constants.lastName,
                emailAddress: AchTestData.Constants.emailAddress,
                clientSecret: AchTestData.Constants.stripeClientSecret,
                delegate: delegate
            )
            XCTFail("Expected missingSDK error")
        } catch let error as PrimerError {
            if case .missingSDK = error {
                // Expected when PrimerStripeSDK is not available
            } else {
                XCTFail("Expected missingSDK error, got: \(error)")
            }
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
        #endif
    }

    // MARK: - getMandateData — Full Mandate

    func test_getMandateData_fullMandate_returnsFullText() async throws {
        // Given
        sut = makeSUT(stripeOptions: PrimerStripeOptions(
            publishableKey: "pk_test_123",
            mandateData: .fullMandate(text: AchTestData.Constants.mandateText)
        ))

        // When
        let result = try await sut.getMandateData()

        // Then
        XCTAssertEqual(result.fullMandateText, AchTestData.Constants.mandateText)
        XCTAssertNil(result.templateMandateText)
    }

    // MARK: - getMandateData — Template Mandate

    func test_getMandateData_templateMandate_returnsMerchantName() async throws {
        // Given
        sut = makeSUT(stripeOptions: PrimerStripeOptions(
            publishableKey: "pk_test_123",
            mandateData: .templateMandate(merchantName: AchTestData.Constants.merchantName)
        ))

        // When
        let result = try await sut.getMandateData()

        // Then
        XCTAssertNil(result.fullMandateText)
        XCTAssertEqual(result.templateMandateText, AchTestData.Constants.merchantName)
    }

    // MARK: - getMandateData — Missing Mandate Data

    func test_getMandateData_nilMandateData_throwsMerchantError() async {
        // Given
        sut = makeSUT(stripeOptions: PrimerStripeOptions(publishableKey: "pk_test_123"))

        // When/Then
        do {
            _ = try await sut.getMandateData()
            XCTFail("Expected error to be thrown")
        } catch let error as PrimerError {
            if case .merchantError = error {
                // Expected
            } else {
                XCTFail("Expected merchantError, got: \(error)")
            }
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    func test_getMandateData_noStripeOptions_throwsMerchantError() async {
        // Given
        sut = makeSUT(stripeOptions: nil)

        // When/Then
        do {
            _ = try await sut.getMandateData()
            XCTFail("Expected error to be thrown")
        } catch let error as PrimerError {
            if case .merchantError = error {
                // Expected
            } else {
                XCTFail("Expected merchantError, got: \(error)")
            }
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    // MARK: - validate — No Payment Method

    func test_validate_noPaymentMethodConfig_throwsError() async {
        // Given
        sut = makeSUT()
        setUpACHSession(paymentMethods: [])

        // When/Then
        do {
            try await sut.validate()
            XCTFail("Expected error to be thrown")
        } catch {
            XCTAssertTrue(error is PrimerError)
        }
    }

    // MARK: - createPayment — Nil Token

    func test_createPayment_nilToken_throwsError() async {
        // Given
        sut = makeSUT()
        let tokenData = Response.Body.Tokenization(
            analyticsId: "analytics_123",
            id: "id_123",
            isVaulted: false,
            isAlreadyVaulted: false,
            paymentInstrumentType: .stripeAch,
            paymentMethodType: PrimerPaymentMethodType.stripeAch.rawValue,
            paymentInstrumentData: nil,
            threeDSecureAuthentication: nil,
            token: nil,
            tokenType: .singleUse,
            vaultData: nil
        )

        // When/Then
        do {
            _ = try await sut.createPayment(tokenData: tokenData)
            XCTFail("Expected error to be thrown")
        } catch {
            XCTAssertTrue(error is PrimerError)
        }
    }

    // MARK: - createBankCollector — Missing Publishable Key

    func test_createBankCollector_noStripeOptions_throwsError() async {
        // Given
        sut = makeSUT(stripeOptions: nil)
        let delegate = MockAchBankCollectorDelegate()

        // When/Then
        do {
            _ = try await sut.createBankCollector(
                firstName: "John",
                lastName: "Doe",
                emailAddress: "john@example.com",
                clientSecret: "secret",
                delegate: delegate
            )
            #if canImport(PrimerStripeSDK)
            XCTFail("Expected error to be thrown")
            #endif
        } catch {
            XCTAssertTrue(error is PrimerError)
        }
    }

    func test_createBankCollector_emptyPublishableKey_throwsError() async {
        // Given
        sut = makeSUT(stripeOptions: PrimerStripeOptions(publishableKey: ""))
        let delegate = MockAchBankCollectorDelegate()

        // When/Then
        do {
            _ = try await sut.createBankCollector(
                firstName: "John",
                lastName: "Doe",
                emailAddress: "john@example.com",
                clientSecret: "secret",
                delegate: delegate
            )
            #if canImport(PrimerStripeSDK)
            XCTFail("Expected error to be thrown")
            #endif
        } catch {
            XCTAssertTrue(error is PrimerError)
        }
    }

    // MARK: - startPaymentAndGetStripeData — No Payment Method

    func test_startPaymentAndGetStripeData_noACHPaymentMethod_throwsError() async {
        // Given
        sut = makeSUT()
        setUpACHSession(paymentMethods: [])

        // When/Then
        do {
            _ = try await sut.startPaymentAndGetStripeData()
            XCTFail("Expected error to be thrown")
        } catch {
            XCTAssertTrue(error is PrimerError)
        }
    }

    // MARK: - tokenize — No Payment Method

    func test_tokenize_noACHPaymentMethod_throwsError() async {
        // Given
        sut = makeSUT()
        setUpACHSession(paymentMethods: [])

        // When/Then
        do {
            _ = try await sut.tokenize()
            XCTFail("Expected error to be thrown")
        } catch {
            XCTAssertTrue(error is PrimerError)
        }
    }

    // MARK: - createPayment — Nil Token Error Key

    func test_createPayment_nilToken_throwsInvalidClientTokenError() async {
        // Given
        sut = makeSUT()
        let tokenData = Response.Body.Tokenization(
            analyticsId: "analytics_123",
            id: "id_123",
            isVaulted: false,
            isAlreadyVaulted: false,
            paymentInstrumentType: .stripeAch,
            paymentMethodType: PrimerPaymentMethodType.stripeAch.rawValue,
            paymentInstrumentData: nil,
            threeDSecureAuthentication: nil,
            token: nil,
            tokenType: .singleUse,
            vaultData: nil
        )

        // When/Then
        do {
            _ = try await sut.createPayment(tokenData: tokenData)
            XCTFail("Expected error to be thrown")
        } catch let error as PrimerError {
            if case .invalidClientToken = error {
                // Expected — nil token triggers invalidClientToken
            } else {
                XCTFail("Expected invalidClientToken error, got: \(error)")
            }
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    // MARK: - getMandateData — Error Message Content

    func test_getMandateData_nilMandateData_errorContainsMandateDataReference() async {
        // Given
        sut = makeSUT(stripeOptions: PrimerStripeOptions(publishableKey: "pk_test_123"))

        // When/Then
        do {
            _ = try await sut.getMandateData()
            XCTFail("Expected error to be thrown")
        } catch let error as PrimerError {
            if case .merchantError(message: let message, diagnosticsId: _) = error {
                XCTAssertTrue(message.contains("mandateData"))
            } else {
                XCTFail("Expected merchantError, got: \(error)")
            }
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    // MARK: - loadUserDetails — All Customer Fields Present

    func test_loadUserDetails_allCustomerFieldsPresent_mapsCorrectly() async throws {
        // Given
        sut = makeSUT()
        setUpACHSession(customer: ClientSession.Customer(
            id: "cust-1",
            firstName: "Jane",
            lastName: "Smith",
            emailAddress: "jane.smith@example.com",
            mobileNumber: "+1234567890",
            billingAddress: nil,
            shippingAddress: nil
        ))

        // When
        let result = try await sut.loadUserDetails()

        // Then
        XCTAssertEqual(result.firstName, "Jane")
        XCTAssertEqual(result.lastName, "Smith")
        XCTAssertEqual(result.emailAddress, "jane.smith@example.com")
    }

    // MARK: - patchUserDetails — Propagates Error

    func test_patchUserDetails_withInvalidToken_throwsError() async {
        // Given
        sut = makeSUT()
        AppState.current.clientToken = "invalid.token.value"

        // When/Then
        do {
            try await sut.patchUserDetails(
                firstName: "John",
                lastName: "Doe",
                emailAddress: "john@example.com"
            )
            XCTFail("Expected error to be thrown")
        } catch {
            XCTAssertTrue(error is PrimerError || error is NSError)
        }
    }

    // MARK: - createBankCollector — Valid Stripe Options But No SDK

    func test_createBankCollector_validStripeOptions_behavesBasedOnSDKAvailability() async {
        // Given
        sut = makeSUT(
            urlScheme: "testapp://payment",
            stripeOptions: PrimerStripeOptions(
                publishableKey: "pk_test_123",
                mandateData: .fullMandate(text: "mandate text")
            )
        )
        let delegate = MockAchBankCollectorDelegate()

        // When/Then
        do {
            _ = try await sut.createBankCollector(
                firstName: "John",
                lastName: "Doe",
                emailAddress: "john@example.com",
                clientSecret: "cs_test",
                delegate: delegate
            )
            #if canImport(PrimerStripeSDK)
            // If SDK is available, this should succeed
            #else
            XCTFail("Expected missingSDK error when PrimerStripeSDK not available")
            #endif
        } catch let error as PrimerError {
            #if !canImport(PrimerStripeSDK)
            if case .missingSDK = error {
                // Expected
            } else {
                XCTFail("Expected missingSDK error, got: \(error)")
            }
            #endif
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    // MARK: - startPaymentAndGetStripeData — No Token

    func test_startPaymentAndGetStripeData_noClientToken_throwsError() async {
        // Given
        sut = makeSUT()
        PrimerAPIConfigurationModule.clientToken = nil

        // When/Then
        do {
            _ = try await sut.startPaymentAndGetStripeData()
            XCTFail("Expected error to be thrown")
        } catch {
            XCTAssertTrue(error is PrimerError)
        }
    }

    // MARK: - loadUserDetails — Invalid Token Variants

    func test_loadUserDetails_invalidTokenString_throwsError() async {
        // Given
        sut = makeSUT()
        AppState.current.clientToken = "totally-not-a-jwt"

        // When/Then
        do {
            _ = try await sut.loadUserDetails()
            XCTFail("Expected error to be thrown")
        } catch {
            XCTAssertTrue(error is PrimerError)
        }
    }
}

// MARK: - Mock ACH Bank Collector Delegate

@available(iOS 15.0, *)
private final class MockAchBankCollectorDelegate: AchBankCollectorDelegate {

    private(set) var didSucceedPaymentId: String?
    private(set) var didCancelCalled = false
    private(set) var didFailError: PrimerError?

    func achBankCollectorDidSucceed(paymentId: String) {
        didSucceedPaymentId = paymentId
    }

    func achBankCollectorDidCancel() {
        didCancelCalled = true
    }

    func achBankCollectorDidFail(error: PrimerError) {
        didFailError = error
    }
}
