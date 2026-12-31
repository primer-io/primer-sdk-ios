//
//  WebRedirectCloseTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// A closed checkout stops a web-redirect or Affirm payment at its next step, so it never opens the page or polls.
@available(iOS 15.0, *)
@MainActor
final class WebRedirectCloseTests: XCTestCase {

    private let paymentMethodType = "ADYEN_SOFORT"
    private let repository = MockWebRedirectRepository()
    private let actions = MockClientSessionActionsModule()
    private var integrationType: PrimerSDKIntegrationType?

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        integrationType = PrimerInternal.shared.sdkIntegrationType
        PrimerInternal.shared.sdkIntegrationType = .checkoutComponents
        let settings = PrimerSettings(paymentMethodOptions: PrimerPaymentMethodOptions(urlScheme: "testapp://payment"))
        DependencyContainer.register(settings as PrimerSettingsProtocol)
    }

    override func tearDown() async throws {
        PrimerInternal.shared.sdkIntegrationType = integrationType
        PrimerAPIConfigurationModule.apiClient = nil
        SDKSessionHelper.tearDown()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_closeBeforeThePaymentIsCreated_neverOpensThePage() async throws {
        let checkoutScope = try await makeCheckoutScope()
        let scope = makeWebRedirectScope(checkoutScope)
        // The checkout closes while the method is being selected, before the payment exists.
        actions.onSelectPaymentMethod = { await scope.checkoutDidClose() }

        scope.start()

        try await assertTheRunStopped(checkoutScope)
        XCTAssertEqual(repository.tokenizeCallCount, 0)
        XCTAssertEqual(repository.openWebAuthCallCount, 0)
    }

    func test_closeWhileThePageIsOpen_neverPolls() async throws {
        let checkoutScope = try await makeCheckoutScope()
        let scope = makeWebRedirectScope(checkoutScope)
        repository.onOpenWebAuthentication = { await scope.checkoutDidClose() }

        scope.start()

        try await assertTheRunStopped(checkoutScope)
        XCTAssertEqual(repository.pollCallCount, 0)
        XCTAssertEqual(repository.resumePaymentCallCount, 0)
    }

    func test_closeWhileAPollIsInFlight_doesNotResumeWhenItCompletes() async throws {
        let checkoutScope = try await makeCheckoutScope()
        let scope = makeWebRedirectScope(checkoutScope)
        // The checkout closes while a poll request that then answers COMPLETE is in flight.
        repository.onPollForCompletion = { await scope.checkoutDidClose() }

        scope.start()

        try await assertTheRunStopped(checkoutScope)
        XCTAssertEqual(repository.pollCallCount, 1)
        XCTAssertEqual(repository.resumePaymentCallCount, 0)
    }

    func test_closeButton_beforeThePaymentIsCreated_neverOpensThePage() async throws {
        let checkoutScope = try await makeCheckoutScope()
        let scope = makeWebRedirectScope(checkoutScope)
        actions.onSelectPaymentMethod = { await scope.cancel() }

        scope.start()
        // why: asserting that the page never opens, so give the run time to reach it
        try await Task.sleep(nanoseconds: 200_000_000)

        XCTAssertEqual(repository.tokenizeCallCount, 0)
        XCTAssertEqual(repository.openWebAuthCallCount, 0)
    }

    func test_affirm_closeBeforeThePaymentIsCreated_neverOpensThePage() async throws {
        // Affirm sends the billing address to the client session before it pays.
        SDKSessionHelper.setUp()
        let apiClient = MockPrimerAPIClient()
        apiClient.mockedNetworkDelay = 0
        apiClient.fetchConfigurationWithActionsResult = (PrimerAPIConfiguration.current, nil)
        PrimerAPIConfigurationModule.apiClient = apiClient
        let checkoutScope = try await makeCheckoutScope()
        let scope = DefaultBillingAddressRedirectScope(
            paymentMethodType: PrimerPaymentMethodType.adyenAffirm.rawValue,
            checkoutScope: checkoutScope,
            processWebRedirectInteractor: ProcessWebRedirectPaymentInteractorImpl(repository: repository) { [actions] in actions },
            repository: repository
        )
        actions.onSelectPaymentMethod = { await scope.checkoutDidClose() }
        scope.updateCountryCode("US")
        scope.updateAddressLine1("123 Main St")
        scope.updatePostalCode("94105")
        scope.updateCity("San Francisco")
        scope.updateState("CA")

        scope.submit()

        try await assertTheRunStopped(checkoutScope)
        XCTAssertEqual(repository.tokenizeCallCount, 0)
        XCTAssertEqual(repository.openWebAuthCallCount, 0)
    }

    func test_tokenize_closedWhileTokenizing_createsNoPayment() async {
        let paymentMethod = PrimerPaymentMethod(
            id: "sofort-config-id",
            implementationType: .webRedirect,
            type: paymentMethodType,
            name: "Sofort",
            processorConfigId: "processor-1",
            surcharge: nil,
            options: nil,
            displayMetadata: nil
        )
        SDKSessionHelper.setUp(withPaymentMethods: [paymentMethod])
        let tokenization = MockTokenizationService()
        tokenization.onTokenize = { _ in
            // The checkout closes while the shopper's details are tokenized.
            withUnsafeCurrentTask { $0?.cancel() }
            return .success(FormRedirectTestData.tokenizationResponse.tokenData)
        }
        let paymentService = MockCreateResumePaymentService()
        var createdPayment = false
        paymentService.onCreatePayment = { _ in
            createdPayment = true
            return nil
        }
        let sut = WebRedirectRepositoryImpl(
            tokenizationService: tokenization,
            webAuthService: MockWebAuthenticationService(),
            createPaymentServiceFactory: { _ in paymentService }
        )

        let run = Task { [paymentMethodType] in
            try await sut.tokenize(paymentMethodType: paymentMethodType, sessionInfo: WebRedirectSessionInfo(locale: "en"))
        }

        guard case let .failure(error) = await run.result else { return XCTFail("Expected the cancelled run to throw") }
        guard case .cancelled = PaymentFailure(unwrapping: error).error else { return XCTFail("Expected cancelled, got \(error)") }
        XCTAssertFalse(createdPayment)
    }

    // MARK: - Helpers

    private func makeCheckoutScope() async throws -> DefaultCheckoutScope {
        let checkoutScope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator()
        )
        // Without a container the scope's own setup ends in `.failure`; wait so it cannot overwrite the navigation read later.
        _ = try await awaitValue(checkoutScope.navigationStateStream, matching: {
            if case .failure = $0 { true } else { false }
        })
        return checkoutScope
    }

    private func makeWebRedirectScope(_ checkoutScope: DefaultCheckoutScope) -> DefaultWebRedirectScope {
        DefaultWebRedirectScope(
            paymentMethodType: paymentMethodType,
            checkoutScope: checkoutScope,
            processWebRedirectInteractor: ProcessWebRedirectPaymentInteractorImpl(repository: repository) { [actions] in actions },
            repository: repository
        )
    }

    /// A stopped run leaves the method, so the checkout is back on the list instead of reporting a payment.
    private func assertTheRunStopped(_ checkoutScope: DefaultCheckoutScope) async throws {
        let deadline = Date().addingTimeInterval(10)
        while checkoutScope.navigationState != .paymentMethodSelection, Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(checkoutScope.navigationState, .paymentMethodSelection)
    }
}
