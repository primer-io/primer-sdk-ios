//
//  AchRepositoryImplStopTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@testable import PrimerSDK
import XCTest

/// An ACH run that the close or Back stopped leaves the checkout that follows alone.
@available(iOS 15.0, *)
@MainActor
final class AchRepositoryImplStopTests: XCTestCase {

    override func setUp() async throws {
        try await super.setUp()
        SDKSessionHelper.setUp(withPaymentMethods: [Self.achPaymentMethod])
    }

    override func tearDown() async throws {
        SDKSessionHelper.tearDown()
        try await super.tearDown()
    }

    func test_startPaymentAndGetStripeData_stoppedWhileTokenizing_createsNoPayment() async {
        let paymentService = MockCreateResumePaymentService()
        var createPaymentCalls = 0
        paymentService.onCreatePayment = { _ in
            createPaymentCalls += 1
            return nil
        }
        let sut = makeRepository(configuration: RecordingConfigurationModule(), paymentService: paymentService) {
            withUnsafeCurrentTask { $0?.cancel() }
        }

        let result = await Task { try await sut.startPaymentAndGetStripeData() }.result

        XCTAssertEqual(createPaymentCalls, 0)
        guard case let .failure(error as PrimerError) = result, case let .cancelled(type, _) = error else {
            return XCTFail("Expected the run to end cancelled, got \(result)")
        }
        XCTAssertEqual(type, PrimerPaymentMethodType.stripeAch.rawValue)
    }

    // The payment request cannot be cancelled, so a run stopped while it is out still gets its answer.
    func test_startPaymentAndGetStripeData_stoppedWhileThePaymentIsCreated_storesNoClientToken() async throws {
        let created = NetworkSelectionGate()
        let configuration = RecordingConfigurationModule()
        let sut = makeRepository(configuration: configuration, paymentService: HeldPaymentService(gate: created))
        let run = Task { try await sut.startPaymentAndGetStripeData() }
        try await waitForHeldSelections(1, on: created)

        run.cancel()
        created.release()
        let result = await run.result

        XCTAssertEqual(configuration.storedTokens, [])
        guard case let .failure(error as PrimerError) = result, case .cancelled = error else {
            return XCTFail("Expected the run to end cancelled, got \(result)")
        }
    }

    func test_startPaymentAndGetStripeData_notStopped_storesTheRequiredActionClientToken() async throws {
        let created = NetworkSelectionGate()
        let configuration = RecordingConfigurationModule()
        let sut = makeRepository(configuration: configuration, paymentService: HeldPaymentService(gate: created))
        let run = Task { try await sut.startPaymentAndGetStripeData() }
        try await waitForHeldSelections(1, on: created)

        created.release()
        _ = await run.result

        XCTAssertEqual(configuration.storedTokens, [MockAppState.stripeACHToken])
    }

    // MARK: - Helpers

    private static let achPaymentMethod = PrimerPaymentMethod(
        id: "stripe-ach-test",
        implementationType: .nativeSdk,
        type: PrimerPaymentMethodType.stripeAch.rawValue,
        name: "Stripe ACH",
        processorConfigId: "ach-processor",
        surcharge: nil,
        options: nil,
        displayMetadata: nil
    )

    private func makeRepository(
        configuration: RecordingConfigurationModule,
        paymentService: CreateResumePaymentServiceProtocol,
        whileTokenizing: @escaping () -> Void = {}
    ) -> AchRepositoryImpl {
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
        let tokenization = MockTokenizationService()
        tokenization.onTokenize = { _ in
            whileTokenizing()
            return .success(AchTestData.mockTokenData)
        }
        return AchRepositoryImpl(
            tokenizationService: tokenization,
            settings: settings,
            createPaymentServiceFactory: { _ in paymentService },
            apiConfigurationModule: configuration
        )
    }
}

/// Keeps the payment request out until the test lets it answer.
@available(iOS 15.0, *)
private final class HeldPaymentService: CreateResumePaymentServiceProtocol {
    private let gate: NetworkSelectionGate

    init(gate: NetworkSelectionGate) {
        self.gate = gate
    }

    func createPayment(paymentRequest _: Request.Body.Payment.Create) async throws -> Response.Body.Payment {
        await gate.wait()
        return Response.Body.Payment(
            id: AchTestData.Constants.paymentId,
            paymentId: AchTestData.Constants.paymentId,
            amount: 1000,
            currencyCode: "USD",
            customer: nil,
            customerId: nil,
            dateStr: nil,
            order: nil,
            orderId: nil,
            requiredAction: Response.Body.Payment.RequiredAction(
                clientToken: MockAppState.stripeACHToken,
                name: .checkout,
                description: nil
            ),
            status: .pending,
            paymentFailureReason: nil
        )
    }

    func completePayment(clientToken _: DecodedJWTToken, completeUrl _: URL, body _: Request.Body.Payment.Complete) async throws {}

    func resumePaymentWithPaymentId(
        _: String,
        paymentResumeRequest _: Request.Body.Payment.Resume
    ) async throws -> Response.Body.Payment {
        throw PrimerError.unknown()
    }
}

/// Records the client tokens a payment stores as the session's own.
@available(iOS 15.0, *)
private final class RecordingConfigurationModule: PrimerAPIConfigurationModuleProtocol {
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
