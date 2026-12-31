//
//  QRCodeRepositoryStopTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@_spi(PrimerInternal) @testable import PrimerSDK
import XCTest

/// A QR code run that the close or Back stopped leaves the checkout that follows alone.
@available(iOS 15.0, *)
@MainActor
final class QRCodeRepositoryStopTests: XCTestCase {

    private let paymentMethodType = QRCodeTestData.Constants.paymentMethodType

    override func setUp() async throws {
        try await super.setUp()
        PollingModule.apiClient = nil
        PrimerAPIConfigurationModule.clientToken = MockAppState.mockClientToken
    }

    override func tearDown() async throws {
        PrimerAPIConfigurationModule.clientToken = nil
        SDKSessionHelper.tearDown()
        try await super.tearDown()
    }

    // MARK: - Tokenization

    // The tokenization request cannot be cancelled either, so a run stopped while it is out must not go on to pay.
    func test_startPayment_stoppedWhileTheMethodIsTokenized_createsNoPayment() async {
        let paymentService = HeldPaymentService(gate: nil)
        let sut = makeRepository(configuration: RecordingConfigurationModule(), paymentService: paymentService) {
            withUnsafeCurrentTask { $0?.cancel() }
        }

        let result = await Task { try await sut.startPayment(paymentMethodType: paymentMethodType) }.result

        XCTAssertEqual(paymentService.createCount, 0)
        guard case let .failure(error as PrimerError) = result, case .cancelled = error else {
            return XCTFail("Expected the run to end cancelled, got \(result)")
        }
    }

    // MARK: - The required-action token

    // The payment request cannot be cancelled, so a run stopped while it is out still gets its answer.
    func test_startPayment_stoppedWhileThePaymentIsCreated_storesNoClientToken() async throws {
        let created = NetworkSelectionGate()
        let configuration = RecordingConfigurationModule()
        let sut = makeRepository(configuration: configuration, paymentService: HeldPaymentService(gate: created))
        let run = Task { try await sut.startPayment(paymentMethodType: paymentMethodType) }
        try await waitForHeldSelections(1, on: created)

        run.cancel()
        created.release()
        let result = await run.result

        XCTAssertEqual(configuration.storedTokens, [])
        guard case let .failure(error as PrimerError) = result, case .cancelled = error else {
            return XCTFail("Expected the run to end cancelled, got \(result)")
        }
    }

    func test_startPayment_notStopped_storesTheRequiredActionClientToken() async throws {
        let created = NetworkSelectionGate()
        let configuration = RecordingConfigurationModule()
        let sut = makeRepository(configuration: configuration, paymentService: HeldPaymentService(gate: created))
        let run = Task { try await sut.startPayment(paymentMethodType: paymentMethodType) }
        try await waitForHeldSelections(1, on: created)

        created.release()
        _ = await run.result

        XCTAssertEqual(configuration.storedTokens, [MockAppState.mockClientTokenWithQRCode])
    }

    // MARK: - Overlapping polls

    // Back stops the first run, and the same repository polls again before the first one has noticed.
    func test_aPoll_thatEndsAfterTheNextOneStarted_leavesTheNextOneCancellable() async throws {
        let (first, second) = (HeldPollable(), HeldPollable())
        var pollables = [first, second]
        var modules: [PollingModule] = []
        let sut = QRCodeRepositoryImpl(pollingModuleFactory: { url in
            let module = PollingModule(url: url, pollable: pollables.removeFirst(), token: PrimerAPIConfigurationModule.decodedJWTToken)
            modules.append(module)
            return module
        })
        let statusUrl = QRCodeTestData.Constants.statusUrl
        let firstRun = Task { try await sut.pollForCompletion(statusUrl: statusUrl) }
        await first.waitUntilPolling()
        let secondRun = Task { try await sut.pollForCompletion(statusUrl: statusUrl) }
        await second.waitUntilPolling()

        first.answer(.complete)
        _ = try await firstRun.value
        sut.cancelPolling(paymentMethodType: paymentMethodType)

        XCTAssertNotNil(modules[1].cancellationError, "The second poll cannot be cancelled once the first ended")
        second.answer(.complete)
        _ = try await secondRun.value
    }

    // MARK: - Helpers

    private func makeRepository(
        configuration: PrimerAPIConfigurationModuleProtocol,
        paymentService: CreateResumePaymentServiceProtocol,
        onTokenize: @escaping () -> Void = {}
    ) -> QRCodeRepositoryImpl {
        SDKSessionHelper.setUp(withPaymentMethods: [
            PrimerPaymentMethod(
                id: "qr-config-id",
                implementationType: .nativeSdk,
                type: paymentMethodType,
                name: "PayNow",
                processorConfigId: "processor-1",
                surcharge: nil,
                options: nil,
                displayMetadata: nil
            )
        ])
        let tokenization = MockTokenizationService()
        tokenization.onTokenize = { _ in
            onTokenize()
            return .success(Self.tokenData)
        }
        return QRCodeRepositoryImpl(
            tokenizationService: tokenization,
            createPaymentServiceFactory: { _ in paymentService },
            apiConfigurationModule: configuration
        )
    }

    private static let tokenData = Response.Body.Tokenization(
        analyticsId: "analytics_123",
        id: "id_123",
        isVaulted: false,
        isAlreadyVaulted: false,
        paymentInstrumentType: .offSession,
        paymentMethodType: QRCodeTestData.Constants.paymentMethodType,
        paymentInstrumentData: nil,
        threeDSecureAuthentication: nil,
        token: "mock_token",
        tokenType: .singleUse,
        vaultData: nil
    )
}

/// Keeps the payment request out until the test lets it answer.
@available(iOS 15.0, *)
private final class HeldPaymentService: CreateResumePaymentServiceProtocol {
    private let gate: NetworkSelectionGate?
    private(set) var createCount = 0

    init(gate: NetworkSelectionGate?) {
        self.gate = gate
    }

    func createPayment(paymentRequest _: Request.Body.Payment.Create) async throws -> Response.Body.Payment {
        createCount += 1
        await gate?.wait()
        return Response.Body.Payment(
            id: "pay_qr_held",
            paymentId: "pay_qr_held",
            amount: 1000,
            currencyCode: "THB",
            customer: nil,
            customerId: nil,
            dateStr: nil,
            order: nil,
            orderId: nil,
            requiredAction: Response.Body.Payment.RequiredAction(
                clientToken: MockAppState.mockClientTokenWithQRCode,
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

/// Keeps a poll out until the test answers it.
@available(iOS 15.0, *)
private final class HeldPollable: Pollable {
    private let started = AsyncStream<Void>.makeStream()
    private var completion: APICompletion<PollingResponse>?

    func poll(clientToken _: DecodedJWTToken?, url _: String, retryConfig _: RetryConfig?, completion: @escaping APICompletion<PollingResponse>) {
        self.completion = completion
        started.continuation.yield()
    }

    func waitUntilPolling() async {
        for await _ in started.stream { return }
    }

    func answer(_ status: PollingStatus) {
        completion?(.success(PollingResponse(status: status, id: "resume-token", source: "src")))
    }
}
