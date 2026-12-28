//
//  BackendDrivenCheckoutFlowTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable @_spi(PrimerInternal) import PrimerBDCCore
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerSDK
@_spi(PrimerInternal) import PrimerStepResolver
import XCTest

@MainActor
final class BackendDrivenCheckoutFlowTests: XCTestCase {
    private let payment = PaymentInfo(id: "pay_1", orderId: "ord_1", status: "SUCCESS")
    private var provider: MockBDCInstructionProvider!
    private var analyticsService: Analytics.Service!
    private var exchangedIds: [String] = []

    override func setUp() async throws {
        try await super.setUp()
        SDKSessionHelper.setUp()
        provider = MockBDCInstructionProvider([.end(outcome: .complete, payment: payment)])
        provider.setupCompleteToken = "tok_setup"
        analyticsService = Analytics.Service.shared
        Analytics.Service.shared = Analytics.Service(
            sdkLogsUrl: URL(string: "http://localhost/")!,
            batchSize: 1000,
            storage: MockAnalyticsStorage(),
            apiClient: MockPrimerAPIAnalyticsClient()
        )
    }

    override func tearDown() async throws {
        Analytics.Service.shared = analyticsService
        DependencyContainer.register(PrimerSettings() as PrimerSettingsProtocol)
        SDKSessionHelper.tearDown()
        try await super.tearDown()
    }

    func testASetupFlowPaysWithItsTokenUnderManualHandling() async throws {
        DependencyContainer.register(PrimerSettings(paymentHandling: .manual) as PrimerSettingsProtocol)
        let sut = try makeSUT()

        let outcome = await sut.run(host: host())

        guard case let .paid(paid) = outcome else { return XCTFail("Expected a payment, got \(outcome)") }
        XCTAssertEqual(paid, payment)
        XCTAssertEqual(provider.paidWithTokenIds, ["tok_setup"])
    }

    // Nobody closes a setup screen that never shows, so the flow would wait for it for good.
    func testAFlowCancelledWhileItsEngineLoadsEndsWithoutTheSetupScreen() async throws {
        let sut = try makeSUT()
        var showedSetup = false
        let running = Task { await sut.run(host: host(presentUI: { showedSetup = true; return true })) }

        running.cancel()

        let outcome = await running.value
        guard case let .failed(error) = outcome, case .cancelled = error as? PrimerError else {
            return XCTFail("Expected the cancellation, got \(outcome)")
        }
        XCTAssertFalse(showedSetup)
        XCTAssertEqual(provider.setupFlowFetches, 0)
    }

    func testASavedTokenIsExchangedBeforeTheMerchantIsAskedAndPaysWithoutSetup() async throws {
        let sut = try makeSUT(tokenizationService: .exchanging(["vault_1": "tok_once"]))
        var exchangesWhenAsked: Int?

        let outcome = await sut.run(vaultedPaymentMethodId: "vault_1", host: host(willCreatePayment: { [self] in
            exchangesWhenAsked = exchangedIds.count
        }))

        guard case .paid = outcome else { return XCTFail("Expected a payment, got \(outcome)") }
        XCTAssertEqual(exchangedIds, ["vault_1"])
        XCTAssertEqual(exchangesWhenAsked, 1)
        XCTAssertEqual(provider.paidWithTokenIds, ["tok_once"])
        XCTAssertEqual(provider.setupFlowFetches, 0)
    }

    func testAFailedExchangeFailsTheFlowWithoutAskingTheMerchantOrPaying() async throws {
        let sut = try makeSUT(tokenizationService: .exchanging([:]))
        var merchantWasAsked = false

        let outcome = await sut.run(vaultedPaymentMethodId: "vault_1", host: host(willCreatePayment: { merchantWasAsked = true }))

        guard case .failed = outcome else { return XCTFail("Expected a failure, got \(outcome)") }
        XCTAssertFalse(merchantWasAsked)
        XCTAssertEqual(provider.paidWithTokenIds, [])
    }

    func testAnExchangeWithoutATokenFailsTheFlowWithoutPaying() async throws {
        let sut = try makeSUT(tokenizationService: .exchanging(["vault_1": nil]))

        let outcome = await sut.run(vaultedPaymentMethodId: "vault_1", host: host())

        guard case .failed = outcome else { return XCTFail("Expected a failure, got \(outcome)") }
        XCTAssertEqual(provider.paidWithTokenIds, [])
    }

    func testTheMerchantIsAskedAfterSetupAndBeforePaying() async throws {
        let sut = try makeSUT()
        var setupFetchesWhenAsked: Int?
        var paymentsWhenAsked: Int?

        _ = await sut.run(host: host(willCreatePayment: { [provider] in
            setupFetchesWhenAsked = provider?.setupFlowFetches
            paymentsWhenAsked = provider?.paidWithTokenIds.count
        }))

        XCTAssertEqual(setupFetchesWhenAsked, 1)
        XCTAssertEqual(paymentsWhenAsked, 0)
        XCTAssertEqual(provider.paidWithTokenIds, ["tok_setup"])
    }

    func testAMerchantAbortAfterSetupFailsWithoutPaying() async throws {
        let sut = try makeSUT()

        let outcome = await sut.run(host: host(willCreatePayment: {
            throw PrimerError.merchantError(message: "no")
        }))

        guard case let .failed(error) = outcome, case PrimerError.merchantError = error else {
            return XCTFail("Expected a merchant error, got \(outcome)")
        }
        XCTAssertEqual(provider.paidWithTokenIds, [])
    }

    func testARenderDuringPayAfterSetupMountsTheSchemaAgain() async throws {
        let sut = try makeSUT()
        var mounted: SchemaViewModelStandIn?
        var mountCount = 0
        var renderDuringPay: TerminalOutcome?

        _ = await sut.run(host: BackendDrivenCheckoutFlow.Host(
            willCreatePayment: {
                renderDuringPay = try await PrimerStepResolverRegistry.shared.resolve("ui.render", data: .object([:])).outcome
            },
            presentUI: {
                mountCount += 1
                let viewModel = SchemaViewModelStandIn()
                mounted = viewModel
                PrimerStepResolverRegistry.shared.register(weak: viewModel, for: "ui.render")
                return true
            },
            dismissUI: { mounted = nil }
        ))

        XCTAssertEqual(renderDuringPay, .success)
        XCTAssertEqual(mountCount, 2)
    }

    func testTheSchemaIsHiddenWhenTheFlowFinishesBeforeSetupCompletes() async throws {
        let stepOrchestrator = MockBDCStepOrchestrator()
        stepOrchestrator.finishesFlowOnStart = true
        let sut = try makeSUT(stepOrchestrator: stepOrchestrator)
        var isSchemaShown = false
        var shownWhileWaitingForSetup: Bool?
        stepOrchestrator.onWaitToPoll = { shownWhileWaitingForSetup = shownWhileWaitingForSetup ?? isSchemaShown }

        _ = await sut.run(host: BackendDrivenCheckoutFlow.Host(
            willCreatePayment: {},
            presentUI: {
                isSchemaShown = true
                return true
            },
            dismissUI: { isSchemaShown = false }
        ))

        XCTAssertEqual(shownWhileWaitingForSetup, false)
    }

    // A finished setup screen keeps the shopper before the pay request, where a close must still end the flow.
    func testTheShopperIsHeldOnlyFromThePayRequest() async throws {
        let stepOrchestrator = MockBDCStepOrchestrator()
        stepOrchestrator.finishesFlowOnStart = true
        let sut = try makeSUT(stepOrchestrator: stepOrchestrator)
        var heldWhileTheMerchantDecides: Bool?

        _ = await sut.run(host: host(willCreatePayment: { heldWhileTheMerchantDecides = sut.holdsShopper }))

        XCTAssertEqual(heldWhileTheMerchantDecides, false)
        XCTAssertTrue(sut.holdsShopper)
    }

    func testTheSchemaStaysWhileTheFlowIsStillRunning() async throws {
        let stepOrchestrator = MockBDCStepOrchestrator()
        let sut = try makeSUT(stepOrchestrator: stepOrchestrator)
        var isSchemaShown = false
        var shownWhileWaitingForSetup: Bool?
        stepOrchestrator.onWaitToPoll = { shownWhileWaitingForSetup = shownWhileWaitingForSetup ?? isSchemaShown }

        _ = await sut.run(host: BackendDrivenCheckoutFlow.Host(
            willCreatePayment: {},
            presentUI: {
                isSchemaShown = true
                return true
            },
            dismissUI: { isSchemaShown = false }
        ))

        XCTAssertEqual(shownWhileWaitingForSetup, true)
    }

    func testASetupFlowReportsItsIdsAndTimingsWhenItEnds() async throws {
        let stepOrchestrator = MockBDCStepOrchestrator()
        stepOrchestrator.rendersOnStart = true
        let service = MockRemoteLoggingService()
        let sut = try makeSUT(stepOrchestrator: stepOrchestrator, remoteLog: BDCRemoteLog(service: service))

        _ = await sut.run(host: host())

        let end = await service.entries.last?.userInfo
        XCTAssertEqual(end?["setup_id"] as? String, "setup-1")
        XCTAssertEqual(end?["payment_id"] as? String, "pay_1")
        let duration = try XCTUnwrap(end?["duration_ms"] as? Int)
        let firstScreen = try XCTUnwrap(end?["time_to_first_screen_ms"] as? Int)
        XCTAssertGreaterThanOrEqual(firstScreen, 0)
        XCTAssertGreaterThanOrEqual(duration, firstScreen)
    }

    func testAFlowThatDrewNoScreenReportsNoTimeToFirstScreen() async throws {
        let service = MockRemoteLoggingService()
        let sut = try makeSUT(remoteLog: BDCRemoteLog(service: service))

        _ = await sut.run(host: host())

        let end = await service.entries.last?.userInfo
        XCTAssertNotNil(end?["duration_ms"])
        XCTAssertNil(end?["time_to_first_screen_ms"])
    }

    private func makeSUT(
        stepOrchestrator: MockBDCStepOrchestrator? = nil,
        tokenizationService: MockTokenizationService = MockTokenizationService(),
        remoteLog: BDCRemoteLog = BDCRemoteLog(service: MockRemoteLoggingService())
    ) throws -> BackendDrivenCheckoutFlow {
        let exchange = tokenizationService.onExchangePaymentMethodToken
        tokenizationService.onExchangePaymentMethodToken = { [weak self] id, data in
            self?.exchangedIds.append(id)
            return exchange?(id, data) ?? .failure(PrimerError.unknown())
        }
        let stepOrchestrator = stepOrchestrator ?? MockBDCStepOrchestrator()
        let config = try JSONDecoder().decode(PrimerPaymentMethod.self, from: Data("""
        {"id": "mock_bdc_id", "implementationType": "NATIVE_SDK", "type": "MOCK_BDC", "name": "Mock BDC", "setupStart": "ON_SELECT"}
        """.utf8))
        XCTAssertTrue(config.entry.requiresSetup)
        stepOrchestrator.pollsReturn = true
        return BackendDrivenCheckoutFlow(
            config: config,
            makeOrchestrator: { _ in BackendDrivenCheckoutOrchestrator(stepOrchestrator: stepOrchestrator) },
            makeInstructionProvider: { [provider] _ in provider! },
            tokenizationService: tokenizationService,
            remoteLog: remoteLog
        )
    }

    private func host(
        willCreatePayment: @escaping @MainActor () async throws -> Void = {},
        presentUI: @escaping @MainActor () async -> Bool = { true }
    ) -> BackendDrivenCheckoutFlow.Host {
        BackendDrivenCheckoutFlow.Host(willCreatePayment: willCreatePayment, presentUI: presentUI, dismissUI: {})
    }
}

private final class SchemaViewModelStandIn: StepResolver, @unchecked Sendable {
    func resolve(_ data: CodableValue) async throws -> StepResolutionResult {
        StepResolutionResult(outcome: .success)
    }
}
